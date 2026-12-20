#import "App.h"
#import "Render.h"
#import "Common.h"
#import "UI.h"
#import "BreachActors.h"
#import "BreachActorShadow.h"
#import "BreachTacticsBadge.h"
#import "BreachDepot.h"
#import "BreachFlyingInsect.h"
#import "../game/BreachTactics.h"
#import "../game/BreachTacticsShot.h"
#import "../game/BreachTacticsPan.h"
#import <QuartzCore/QuartzCore.h>
#import "../game/BreachTacticsGesture.h"
#import "BreachBoard.h"
#import "BreachArachnid.h"
#import "BreachRollingMonster.h"

static SKColor *Tint(uint32_t rgb) {
    return [SKColor colorWithRed:(rgb>>16)/255.f green:((rgb>>8)&255)/255.f blue:(rgb&255)/255.f alpha:1];
}
static SCNMaterial *Highlight(uint32_t color) {
    SCNMaterial *m=[SCNMaterial material];
    m.diffuse.contents=Tint(color);
    m.lightingModelName=SCNLightingModelConstant;
    m.readsFromDepthBuffer=YES;
    m.doubleSided=YES;
    return m;
}
// Keep the mesh fixed. The hold clock reveals successive pairs of triangles
// clockwise from the far edge of this ring on the X/Z plane.
enum { HoldSegments=64 };
static SCNNode *HoldArc(float halfWidth,uint32_t color,NSInteger order) {
    SCNVector3 vertices[2*HoldSegments];
    uint16_t indices[6*HoldSegments];
    for (int i=0;i<HoldSegments;i++) {
        const float angle=2*M_PI*i/HoldSegments;
        const simd_float3 direction={sinf(angle),0,-cosf(angle)};
        const int a=2*i, b=2*((i+1)%HoldSegments);
        vertices[a]=SCNVector3FromFloat3(direction*(1-halfWidth));
        vertices[a+1]=SCNVector3FromFloat3(direction*(1+halfWidth));
        const uint16_t pair[]={a,b,a+1,b,b+1,a+1};
        memcpy(&indices[6*i],pair,sizeof pair);
    }
    SCNGeometrySource *source=[SCNGeometrySource geometrySourceWithVertices:vertices count:2*HoldSegments];
    SCNGeometryElement *element=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:indices length:sizeof indices]
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:2*HoldSegments bytesPerIndex:sizeof(uint16_t)];
    SCNGeometry *geometry=[SCNGeometry geometryWithSources:@[source] elements:@[element]];
    SCNMaterial *material=Highlight(color);
    // A marine or a wall between the deck and camera must not hide touch feedback.
    material.readsFromDepthBuffer=NO;
    material.writesToDepthBuffer=NO;
    geometry.firstMaterial=material;
    SCNNode *node=[SCNNode nodeWithGeometry:geometry];
    node.castsShadow=NO;
    node.renderingOrder=order;
    return node;
}
// Draw the facing in HUD points so armor and scenery cannot cover it.
// Each band is centered on screen +X, then rotated toward a projected heading.
static SKShapeNode *FacingBand(CGFloat inner,CGFloat outer,CGFloat degrees,SKColor *color,CGFloat border) {
    CGFloat half=degrees*M_PI/360;
    CGMutablePathRef path=CGPathCreateMutable();
    CGPathAddArc(path,NULL,0,0,outer,-half,half,false);
    CGPathAddArc(path,NULL,0,0,inner,half,-half,true);
    CGPathCloseSubpath(path);
    SKShapeNode *band=[SKShapeNode shapeNodeWithPath:path];
    CGPathRelease(path);
    band.fillColor=color;
    band.strokeColor=Tint(0x07121b);
    band.lineWidth=border;
    band.lineJoin=kCGLineJoinRound;
    return band;
}

static SKNode *FacingSight(SKColor *color,BOOL dial) {
    SKNode *sight=[SKNode node];
    CGFloat width=dial ? 32 : 58;
    SKShapeNode *fan=FacingBand(dial?38:20,dial?68:35,width,[color colorWithAlphaComponent:.32],1);
    SKShapeNode *rim=FacingBand(dial?60:30,dial?74:38,width,color,2);
    SKShapeNode *index=FacingBand(dial?70:35,dial?79:42,12,Tint(0xfffbea),1.5);
    rim.zPosition=1;
    index.zPosition=2;
    [sight addChild:fan];
    [sight addChild:rim];
    [sight addChild:index];
    sight.hidden=YES;
    return sight;
}
static BOOL PointerInside(CGPoint at) { return at.x>=0 && at.x<=1 && at.y>=0 && at.y<=1; }
static BOOL ContainsQuad(CGPoint p,const CGPoint q[4]) {
    int pos=0,neg=0;
    for (int i=0;i<4;i++) {
        CGPoint a=q[i],b=q[(i+1)%4];
        CGFloat d=PointCross(PointSub(b,a),PointSub(p,a));
        pos+=d>.01; neg+=d<-.01;
    }
    return !(pos&&neg);
}

typedef NS_ENUM(int, TacticsOrder) { TacticsNoOrder, TacticsWalk, TacticsPulse };

@class BreachTacticsMode;
@interface BreachTacticsOverlay : SKScene <ScreenInput,UIScreenDelegate>
@property(nonatomic,weak) BreachTacticsMode *mode;
@property(nonatomic,strong) UIScreenView *toolbar;
- (void)show:(NSDictionary *)values;
- (void)advanceHold:(float)dt;
@end

@interface BreachTacticsMode : NSObject <LocalGameMode>
@property(nonatomic,readonly) SKScene<ScreenInput> *overlay;
- (void)boardClick:(CGPoint)p;
- (void)panBy:(CGPoint)delta;
- (void)endPanWithMomentum:(BOOL)momentum;
- (void)orbitBy:(CGFloat)radians zoomBy:(CGFloat)pinchLog about:(CGPoint)p;
- (BreachBoardHold)holdAt:(CGPoint)p;
- (BOOL)showHold:(BreachBoardHold)hold at:(CGPoint)p;
- (void)hideHold;
- (void)selectionFeedback;
- (void)dragFacingFrom:(CGPoint)start to:(CGPoint)p cell:(BreachTacticsCell)c unit:(int)unit finish:(BOOL)finish;
- (void)commitHeldShot:(BreachBoardHold)hold;
- (void)commitHeldMoveTo:(BreachTacticsCell)cell unit:(int)unit heading:(BreachTacticsFacing)heading;
- (void)command:(NSString *)action;
@end

@implementation BreachTacticsOverlay {
    CGPoint _pressAt, _dragAt;
    BOOL _dragBoard, _consumeClick;
    BreachBoardHold _hold;
}
- (void)show:(NSDictionary *)values {
    ScreenInsets insets={};
#if TARGET_OS_IOS || TARGET_OS_TV
    if (self.view) insets=self.view.safeAreaInsets;
#endif
    [self.toolbar removeFromParent];
    self.toolbar=[UIScreenView screenNamed:@"breach-tactics" size:self.size insets:insets values:values delegate:self];
    if (self.toolbar) [self addChild:self.toolbar];
}
- (void)pointerClick:(CGPoint)at {
    // Both platforms queue a click after a stationary pointer-up.
    if (_consumeClick) return;
    CGPoint p=PointMultiply(at,self.size);
    if (!self.toolbar) [self.mode boardClick:p];
    else if (![self.toolbar activateAt:p] && CGRectContainsPoint(self.toolbar.body,p))
        [self.mode boardClick:p];
}
- (BOOL)pointerDefersClickUntilRelease { return YES; }
- (void)pointerDown:(CGPoint)at {
    _pressAt=_dragAt=PointMultiply(at,self.size);
    _dragBoard=!self.toolbar || CGRectContainsPoint(self.toolbar.body,_pressAt);
    if (_dragBoard) [self.mode endPanWithMomentum:NO];
    _consumeClick=NO;
    _hold=_dragBoard ? [self.mode holdAt:_pressAt] : (BreachBoardHold){0};
    [self.toolbar beginAt:_pressAt];
}
- (void)advanceHold:(float)dt {
    if (_hold.phase!=BreachHoldWaiting && _hold.phase!=BreachHoldReady) return;
    const BOOL ready=BreachHoldAdvance(&_hold,dt);
    if (![self.mode showHold:_hold at:_pressAt]) { [self pointerCancel]; return; }
    if (ready) {
        _consumeClick=YES;
        [self.mode selectionFeedback];
    }
}
- (void)pointerDrag:(CGPoint)at {
    if (!_dragBoard) return;
    if (!PointerInside(at)) {
        [self pointerCancel];
        return;
    }
    CGPoint p=PointMultiply(at,self.size);
    BreachHoldDrag(&_hold,(float)PointDistance(p,_pressAt));
    if (_hold.phase==BreachHoldReady && _hold.target<0)
        [self.mode dragFacingFrom:_pressAt to:p cell:_hold.cell unit:_hold.unit finish:NO];
    else if (_hold.phase==BreachHoldPan) {
        [self.mode hideHold];
        [self.mode panBy:PointSub(p,_dragAt)];
    }
    _dragAt=p;
}
- (void)pointerUp:(CGPoint)at {
    CGPoint p=PointMultiply(at,self.size);
    BreachHoldDrag(&_hold,(float)PointDistance(p,_pressAt));
    if (BreachHoldCommits(_hold,PointerInside(at))) {
        if (_hold.target>=0) [self.mode commitHeldShot:_hold];
        else [self.mode dragFacingFrom:_pressAt to:p cell:_hold.cell unit:_hold.unit finish:YES];
    } else if (_hold.phase==BreachHoldPan) [self.mode endPanWithMomentum:PointerInside(at)];
    [self clearPointer];
}
- (void)clearPointer {
    _dragBoard=NO; _hold=(BreachBoardHold){0};
    [self.mode hideHold];
    [self.toolbar endPress];
}
- (void)pointerCancel {
    _consumeClick=YES;
    [self.mode endPanWithMomentum:NO];
    [self clearPointer];
}
- (void)transformBoardAt:(CGPoint)at orbit:(CGFloat)radians zoom:(CGFloat)pinchLog {
    [self pointerCancel];
    CGPoint p=PointMultiply(at,self.size);
    if (!self.toolbar || CGRectContainsPoint(self.toolbar.body,p))
        [self.mode orbitBy:radians zoomBy:pinchLog about:p];
}
- (void)pointerMagnify:(CGFloat)delta at:(CGPoint)at { [self transformBoardAt:at orbit:0 zoom:delta]; }
- (void)pointerRotate:(CGFloat)delta at:(CGPoint)at { [self transformBoardAt:at orbit:delta zoom:0]; }
- (void)screen:(UIScreenView *)screen performAction:(NSString *)action { [self.mode command:action]; }
@end

@implementation BreachTacticsMode {
    SceneKitRefresh *_refresh;
    BreachTacticsOverlay *_hud;
    BreachTactics _game;
    BreachTacticsMap _map;
    BreachBoardStorage _storage;
    BreachDepot *_depot;
    SCNNode *_board,*_grid,*_objective,*_holdRing,*_holdFill;
    SKNode *_currentSight,*_arrivalSight,*_facingDial,*_facingAccent;
    SKNode *_unitSight[BreachTacticsMaxUnits];
    SKNode *_sectors[BreachFacingCount];
    simd_float3 _dialCenter;
    BreachTacticsFacing _previewFacing;
#if TARGET_OS_IOS
    UISelectionFeedbackGenerator *_selectionFeedback;
    UIImpactFeedbackGenerator *_orderFeedback, *_stepFeedback, *_arrivalFeedback, *_fireFeedback;
    UINotificationFeedbackGenerator *_hurtFeedback;
    float _stepPhase;
#endif
    SKLabelNode *_goalHint;
    SCNGeometry *_markGeometry;
    NSMutableSet<NSNumber *> *_litMarks;
    NSMutableDictionary<NSNumber *,SCNNode *> *_marks;
    NSMutableArray<SCNNode *> *_apBadges;
    NSUInteger _visibleAPBadges;
    BreachActorShadow *_carriers[BreachTacticsMaxUnits];
    SCNNode *_tracer,*_impact;
    BreachBullet _bullet;
    int _bulletTarget, _bulletDamage;
    BreachEffectLight _pulseLight;
    float _impactTime;
    RefCamera _shownCamera;
    struct {
        BreachShotClock clock;
        RefCamera board, shoulder;
        int attacker, target;
    } _shot;
    SCNMaterial *_pathMark,*_selection,*_targetMark;
    BreachActorArt *_soldiers[BreachTacticsMaxUnits];
    BreachInsectArt *_beetle, *_dragonfly;
    BreachRollingArt *_roller;
    BreachSpiderArt *_titan;
    id<BreachActorView> _actors[BreachTacticsMaxUnits];
    simd_float3 _drawAt[BreachTacticsMaxUnits];
    float _yaw[BreachTacticsMaxUnits], _attackTime;
    BreachTacticsEnemyAction _enemyActions[BreachTacticsMaxUnits];
    int _enemyCount, _enemyIndex, _shownHP[BreachTacticsMaxUnits];
    int _selected,_target,_moving,_attacker,_cursor,_count;
    BreachTacticsCell _path[BreachTacticsMaxAP];
    TacticsOrder _order;
    BOOL _refreshHUD,_available,_pan,_hasArrivalFacing;
    simd_float3 _focus,_cameraRight,_cameraUp;
    simd_float2 _rawPan,_panVelocity;
    double _lastPanEvent;
    BOOL _draggingMap;
    float _metresPerPoint,_zoomDistanceScale,_orbitYaw,_arrivalYaw;
    CGSize _lastSize;
    ScreenInsets _lastInsets;
    NSString *_notice;
}
- (SKScene<ScreenInput> *)overlay { return _hud; }
- (BOOL)requiresPlayControls { return NO; }
#if TARGET_OS_IOS
- (InputTouchLayout)touchLayout { return InputTouchLayoutNone; }
#endif
- (void)selectionFeedback {
#if TARGET_OS_IOS
    [_selectionFeedback selectionChanged];
    [_selectionFeedback prepare];
    [_orderFeedback prepare];
#endif
}
- (void)orderFeedback {
#if TARGET_OS_IOS
    [_orderFeedback impactOccurred];
#endif
}
- (instancetype)initWithRefresh:(SceneKitRefresh *)refresh size:(CGSize)size {
    if (!(self=[super init])) return nil;
#if TARGET_OS_IOS
    _selectionFeedback=[UISelectionFeedbackGenerator new];
    _orderFeedback=[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    _stepFeedback=[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    _arrivalFeedback=[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy];
    _fireFeedback=[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleRigid];
    _hurtFeedback=[UINotificationFeedbackGenerator new];
#endif
    _refresh=refresh; _zoomDistanceScale=1;
    _target=_moving=_attacker=-1;
    _hud=[[BreachTacticsOverlay alloc] initWithSize:size];
    _hud.mode=self;
    _hud.scaleMode=SKSceneScaleModeResizeFill;
    _hud.backgroundColor=SKColor.clearColor;
    refresh.scene.background.contents=Tint(0x0b121a);
    NSError *error=nil;
    if (BreachDepotStudyRequested()) {
        _depot=[[BreachDepot alloc] initWithColdReturnMap:&_map storage:&_storage];
    } else {
        id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world")
            interface:@protocol(WorldLoaderV1) version:PluginInterfaceV1 error:&error];
        id<WorldAssetV1> world=[loader loadWorldAtURL:BreachDepotMapURL() unitsPerMeter:32 error:&error];
        if (BreachBoardMake(&_map,&_storage,world.collision))
            _depot=[[BreachDepot alloc] initWithWorld:world];
    }
    _available=_depot && BreachTacticsInit(&_game,&_map) && [self loadActors];
    if (!_available) {
        NSLog(@"SignalBreach: %@",error.localizedDescription ?: @"Could not load the tactics board or actors");
        _selected=-1;
        [self layout];
        return self;
    }
    refresh.worldScene.renderer=_depot;
    [self makeOverlay];
    [self reset];
    [self layout];
    return self;
}
- (BOOL)loadActors {
    _beetle=[[BreachInsectArt alloc] initWithURL:FSURL(@"models",@"Sentry",@"usdz") kind:BreachSentry];
    if (!_beetle) return NO;
    if (!_depot.sentriesOnly) {
        _dragonfly=[[BreachInsectArt alloc] initWithURL:FSURL(@"models",@"Skitter",@"usdz") kind:BreachScout];
        _roller=[[BreachRollingArt alloc] initWithURL:FSURL(@"models",@"Roller",@"usdz")];
        _titan=[[BreachSpiderArt alloc] initWithURL:FSURL(@"models",@"Titan",@"usdz")];
        if (!_dragonfly || !_roller || !_titan) return NO;
    }
    NSArray<NSString *> *escort=_depot.escortArmor ?: @[@"Mantis",@"Mantis",@"Bulwark",@"Relay",@"Riptide",@"Warden"];
    NSString *name=@"tactics-soldier";
    BreachActorArt *common=[[BreachActorArt alloc] initWithName:name];
    if (!common.ready) return NO;
    NSMutableDictionary<NSString *,BreachActorArt *> *art=[@{@"Mantis":common} mutableCopy];
    NSUInteger next=0;
    for (int i=0;i<_map.unitCount;i++) {
        if (_map.starts[i].enemy) continue;
        NSString *slot=@"corporal";
        if (i!=_map.corporal) {
            slot=next<escort.count ? escort[next++] : @"Mantis";
        }
        if (!art[slot]) {
            BreachActorArt *variant=[[BreachActorArt alloc] initWithName:name armor:slot motions:common];
            if (!variant.ready) return NO;
            art[slot]=variant;
        }
        _soldiers[i]=art[slot];
    }
    return YES;
}
- (void)makeOverlay {
    _board=[SCNNode node];
    _grid=[SCNNode node];
    [_board addChildNode:_grid];
    [_refresh.localWorld addChildNode:_board];
    _marks=[NSMutableDictionary dictionary];
    _litMarks=[NSMutableSet set];
    _apBadges=[NSMutableArray array];
    _pathMark=Highlight(0x68dbe5);
    _selection=Highlight(0xf6d977); _targetMark=Highlight(0xf78375);
    SCNTorus *mark=[SCNTorus torusWithRingRadius:.53 pipeRadius:.025];
    mark.ringSegmentCount=40; mark.pipeSegmentCount=5;
    _markGeometry=mark;
    // Keep team-colored arcs close to each unit. Reserve the full fan for selection.
    for (int i=0;i<_game.unitCount;i++) {
        SKColor *color=Tint(_game.units[i].enemy ? 0xf0807b : 0xc4dce4);
        SKNode *arc=FacingBand(23,28,38,color,1.5);
        arc.alpha=.78;
        arc.hidden=YES;
        _unitSight[i]=arc;
        [_hud addChild:arc];
    }
    _currentSight=FacingSight(Tint(0xffc044),NO);
    _arrivalSight=FacingSight(Tint(0x58f5e6),NO);
    [_hud addChild:_currentSight];
    [_hud addChild:_arrivalSight];
    _facingDial=[SKNode node];
    _facingDial.zPosition=5;
    for (int i=0;i<BreachFacingCount;i++) {
        SKNode *key=FacingBand(48,67,32,Tint(0x112936),2);
        SKNode *stripe=FacingBand(57,62,24,Tint(0x8fe6dc),0);
        stripe.zPosition=1;
        [key addChild:stripe];
        [_facingDial addChild:key];
        _sectors[i]=key;
    }
    _facingAccent=FacingSight(Tint(0xffc044),YES);
    _facingAccent.zPosition=2;
    [_facingDial addChild:_facingAccent];
    [_hud addChild:_facingDial];
    _holdRing=HoldArc(.085f,0x405463,10);
    _holdFill=HoldArc(.05f,0xb7fff1,11);
    [_holdRing addChildNode:_holdFill];
    [_board addChildNode:_holdRing];
    [self hideHold];

    SCNTorus *ring=[SCNTorus torusWithRingRadius:.40 pipeRadius:.065];
    ring.ringSegmentCount=32; ring.pipeSegmentCount=6;
    ring.firstMaterial=_selection;
    _objective=[SCNNode nodeWithGeometry:ring]; _objective.castsShadow=NO;
    [_board addChildNode:_objective];
    _goalHint=[SKLabelNode labelNodeWithFontNamed:@"Menlo-Bold"];
    _goalHint.fontColor=Tint(0xffd989);
    _goalHint.fontSize=13;
    _goalHint.zPosition=2;
    [_hud addChild:_goalHint];
}
- (void)clearOrder {
    _order=TacticsNoOrder; _target=-1; _count=0; _hasArrivalFacing=NO;
    _refreshHUD=YES;
}
- (simd_float3)followPointForUnit:(int)unit {
    return _drawAt[unit]+(simd_float3){0,0,-2.8f};
}
- (void)selectUnit:(int)unit {
    if (_selected!=unit) [self selectionFeedback];
    _selected=unit;
    [self endPanWithMomentum:NO];
    _pan=NO;
    [self clearOrder];
    // Selection changes the tracking target, not the current camera position.
}
- (id<BreachActorView>)robotAtIndex:(int)index {
    switch (_depot.sentriesOnly ? 0 : index % 4) {
        case 0: return [[BreachBeetle alloc] initWithArt:_beetle radius:.37];
        case 1: return [[BreachDragonfly alloc] initWithArt:_dragonfly radius:.37];
        case 2: return [[BreachRoller alloc] initWithArt:_roller radius:.48];
        default: return [[BreachTitan alloc] initWithArt:_titan radius:.48];
    }
}
- (void)reset {
    BreachTacticsInit(&_game,&_map);
    _game.shotSeed=arc4random();
    _moving=_attacker=-1; _cursor=_enemyCount=_enemyIndex=0; _attackTime=0;
    [_tracer removeFromParentNode]; _tracer=nil;
    [_impact removeFromParentNode]; _impact=nil; _impactTime=0;
    _shot.clock=(BreachShotClock){0};
    [self clearOrder];
    _selected=_map.corporal; _notice=nil;
    int robot=0;
    for (int i=0;i<_game.unitCount;i++) {
        [_carriers[i] removeFromParentNode];
        BreachTacticsUnit u=_game.units[i];
        _actors[i]=u.enemy ? [self robotAtIndex:robot++]
          : [[BreachActor alloc] initWithArt:_soldiers[i] height:1.82 color:0x9fe5dc soldier:YES];
        BreachActor *marine=u.enemy ? nil : (BreachActor *)_actors[i];
        if (marine) {
            marine.groundRing.geometry.firstMaterial=_selection;
            marine.groundRing.opacity=1;
        }
        _carriers[i]=[[BreachActorShadow alloc] initWithActor:_actors[i].node
                                                   excluding:marine.groundRing enemy:u.enemy];
        [_refresh.localWorld addChildNode:_carriers[i]];
        _drawAt[i]=BreachBoardCenter(&_map,u.cell,0);
        [_carriers[i] setDeckHeight:_drawAt[i].y];
        _yaw[i]=u.enemy?0:M_PI; _shownHP[i]=u.hp;
        [_actors[i] poseX:_drawAt[i].x z:_drawAt[i].z angle:_yaw[i] moving:NO attack:NO dt:0];
    }
    _focus=[self followPointForUnit:_selected];
    [self endPanWithMomentum:NO]; _pan=NO;
    [self highlight]; [self placeCamera];
}
- (void)mark:(BreachTacticsCell)c material:(SCNMaterial *)m {
    NSNumber *key=@((c.level*_map.height+c.z)*_map.width+c.x);
    SCNNode *node=_marks[key];
    if (!node) {
        node=[SCNNode nodeWithGeometry:[_markGeometry copy]];
        node.simdPosition=BreachBoardCenter(&_map,c,.026);
        node.castsShadow=NO;
        [_grid addChildNode:node]; _marks[key]=node;
    }
    node.geometry.firstMaterial=m; node.hidden=NO;
    [_litMarks addObject:key];
}
- (void)sizeAPBadges {
    const float diameter=clampf(_metresPerPoint*16,.14f,.54f);
    const simd_float3 scale={diameter,diameter,diameter};
    for (NSUInteger i=0;i<_visibleAPBadges;i++) _apBadges[i].simdScale=scale;
}
- (void)showAPBadgeAt:(BreachTacticsCell)cell remaining:(int)remaining {
    if (_visibleAPBadges==_apBadges.count) {
        SCNNode *badge=BreachTacticsCreateAPBadge();
        [_apBadges addObject:badge]; [_grid addChildNode:badge];
    }
    SCNNode *badge=_apBadges[_visibleAPBadges++];
    badge.simdPosition=BreachBoardCenter(&_map,cell,.19f);
    BreachTacticsSetAPBadgeValue(badge,remaining);
    badge.hidden=NO;
}
- (void)highlight {
    [_depot updateSector:_game.destinationIndex];
    [self updateObjective];
    for (NSNumber *key in _litMarks) _marks[key].hidden=YES;
    [_litMarks removeAllObjects];
    for (NSUInteger i=0;i<_visibleAPBadges;i++) _apBadges[i].hidden=YES;
    _visibleAPBadges=0;
    // The ring travels with the marine, even between tile centers.
    for (int i=0;i<_game.unitCount;i++) if (!_game.units[i].enemy) {
        BreachActor *marine=(BreachActor *)_actors[i];
        marine.groundRing.hidden=i!=_selected || !_game.units[i].hp || _game.status!=BreachTacticsPlaying;
    }
    if (!_available || _selected<0 || _game.status!=BreachTacticsPlaying || [self busy]) return;
    BreachTacticsCell at=_game.units[_selected].cell;
    int ap=_game.units[_selected].ap;
    for (int l=0;l<_map.levels;l++)
    for (int z=MAX(0,at.z-ap);z<MIN(_map.height,at.z+ap+1);z++)
    for (int x=MAX(0,at.x-ap);x<MIN(_map.width,at.x+ap+1);x++) {
        BreachTacticsCell cell={x,z,l};
        int remaining=BreachTacticsAPAfterMove(&_game,_selected,cell);
        if (remaining>=0) [self showAPBadgeAt:cell remaining:remaining];
    }
    if (_order==TacticsWalk) for (int i=0;i<_count;i++) [self mark:_path[i] material:_pathMark];
    if (_order==TacticsPulse && _target>=0) [self mark:_game.units[_target].cell material:_targetMark];
    [self sizeAPBadges];
}
- (BOOL)busy { return _moving>=0 || _enemyIndex<_enemyCount || _attackTime>0 || _tracer || _shot.clock.phase!=BreachShotIdle; }
- (void)layout {
    CGSize size=_hud.size;
    if (size.width<1 || size.height<1) return;
    _lastSize=size;
#if TARGET_OS_IOS || TARGET_OS_TV
    _lastInsets=_hud.view ? _hud.view.safeAreaInsets : (ScreenInsets){};
#endif
    _refreshHUD=YES;
    [self updateHUD];
    if (_available && _shot.clock.phase==BreachShotIdle) [self placeCamera];
}
- (RefCamera)cameraForSize:(CGSize)size metresPerPoint:(float *)scale {
    CGRect body=_hud.toolbar ? _hud.toolbar.body : CGRectMake(0,0,size.width,size.height-60);
    const simd_quatf orbit=simd_quaternion(_orbitYaw,(simd_float3){0,1,0});
    simd_float3 back=simd_normalize(simd_act(orbit,(simd_float3){.13,1,.62}));
    simd_float3 right=simd_normalize(simd_cross((simd_float3){0,1,0},back)), up=simd_cross(back,right);
    const float fov=38;
    const float focal=.5f*size.height/tanf(fov*M_PI/360);
    // Keep at least five cell widths across the portrait viewport at default zoom.
    // Aim through the HUD's board frame rather than the center of the glass.
    const float horizontalSpan=MAX(1, CGRectGetWidth(body));
    const float distance=MAX(20, focal*(5*BreachTacticsCellMeters)/horizontalSpan)*_zoomDistanceScale;
    const float metresPerPoint=distance/focal;
    if (scale) *scale=metresPerPoint;
    CGPoint offset=PointScale(PointSub(PointScale(PointFromSize(size),.5),RectCenter(body)),metresPerPoint);
    simd_float3 focus=_focus+right*(float)offset.x+up*(float)offset.y;
    return (RefCamera){.origin=focus+back*distance,.orientation=simd_quaternion(simd_matrix(right,up,back)),
                       .focus=focus,.fov=fov,.zNear=.10};
}
- (void)placeCamera {
    CGSize size=_hud.size;
    if (size.width<1 || size.height<1) return;
    RefCamera cam=[self cameraForSize:size metresPerPoint:&_metresPerPoint];
    _cameraRight=simd_act(cam.orientation,(simd_float3){1,0,0});
    _cameraUp=simd_act(cam.orientation,(simd_float3){0,1,0});
    _shownCamera=cam;
    [_refresh setCamera:cam];
    [self sizeAPBadges];
    [self updateObjective];
}
- (void)updateObjective {
    if (!_available) return;
    BOOL over=_game.status!=BreachTacticsPlaying || _shot.clock.phase!=BreachShotIdle;
    _objective.hidden=over;
    _goalHint.hidden=over;
    if (over) return;
    BreachTacticsCell target=BreachTacticsDestination(&_game);
    _objective.simdPosition=BreachBoardCenter(&_map,target,.071);
    CGRect body=_hud.toolbar.body;
    if (CGRectIsEmpty(body)) { _goalHint.hidden=YES; return; }
    CGPoint point;
    if (![_refresh projectPoint:BreachBoardCenter(&_map,target,.37) to:&point]) {
        _goalHint.hidden=YES;
        return;
    }
    CGRect safe=CGRectInset(body,54,23);
    BOOL visible=CGRectContainsPoint(safe,point);
    _goalHint.text=L10nFormat(visible?@"tactics.destination":@"tactics.destination.offscreen",_game.destinationIndex+1,
                             _map.destinationCount);
    _goalHint.position=CGPointMake(clampf(point.x,CGRectGetMinX(safe),CGRectGetMaxX(safe)),
                                   clampf(point.y+12,CGRectGetMinY(safe),CGRectGetMaxY(safe)));
}
- (simd_float2)panMinimum {
    return (simd_float2){_map.originX,_map.originZ};
}
- (simd_float2)panMaximum {
    return [self panMinimum]+BreachTacticsCellMeters*(simd_float2){_map.width-1,_map.height-1};
}
- (float)panStretch { return clampf(_metresPerPoint*105,1.2f,4.8f); }
- (void)panBy:(CGPoint)delta {
    if (!_available || [self busy]) return;
    const simd_float2 lo=[self panMinimum], hi=[self panMaximum];
    const float reach=[self panStretch];
    const double now=CACurrentMediaTime();
    if (!_draggingMap) {
        _rawPan=(simd_float2){BreachPanUnrubber(_focus.x,lo.x,hi.x,reach),BreachPanUnrubber(_focus.z,lo.y,hi.y,reach)};
        _panVelocity=0; _lastPanEvent=now-1./60.;
        _draggingMap=YES;
    }
    _pan=YES;
    simd_float3 flatUp=simd_normalize((simd_float3){_cameraUp.x,0,_cameraUp.z});
    simd_float3 shift=-(_cameraRight*delta.x+flatUp*delta.y)*_metresPerPoint;
    _rawPan+=(simd_float2){shift.x,shift.z};
    const simd_float2 next={BreachPanRubber(_rawPan.x,lo.x,hi.x,reach),BreachPanRubber(_rawPan.y,lo.y,hi.y,reach)};
    const simd_float2 before={_focus.x,_focus.z};
    const double interval=now-_lastPanEvent;
    simd_float2 velocity=(next-before)/clampf((float)interval,1.f/120,.08f);
    const float cap=_metresPerPoint*1600;
    const float speed=simd_length(velocity);
    if (speed>cap && speed>0) velocity*=cap/speed;
    _panVelocity=interval>.09 ? velocity : simd_mix(_panVelocity,velocity,(simd_float2){.6f,.6f});
    _lastPanEvent=now;
    _focus.x=next.x; _focus.z=next.y;
    [self placeCamera];
}
- (void)endPanWithMomentum:(BOOL)momentum {
    if (!momentum || !_draggingMap || CACurrentMediaTime()-_lastPanEvent>.09) _panVelocity=0;
    _draggingMap=NO;
}
- (void)advanceMapPan:(float)dt {
    if (_draggingMap || [self busy]) return;
    const simd_float2 lo=[self panMinimum], hi=[self panMaximum];
    const float reach=[self panStretch];
    const BreachPanAxis x=BreachPanAdvance((BreachPanAxis){_focus.x,_panVelocity.x},lo.x,hi.x,reach,dt);
    const BreachPanAxis z=BreachPanAdvance((BreachPanAxis){_focus.z,_panVelocity.y},lo.y,hi.y,reach,dt);
    _panVelocity=(simd_float2){x.velocity,z.velocity};
    if (x.position==_focus.x && z.position==_focus.z) return;
    _focus.x=x.position; _focus.z=z.position;
    [self placeCamera];
}
static BOOL DeckPointAt(RefCamera cam,CGSize size,CGPoint p,float plane,simd_float3 *out) {
    const float focal=.5f*size.height/tanf(cam.fov*M_PI/360);
    CGPoint offset=PointScale(PointSub(p,PointScale(PointFromSize(size),.5)),1/focal);
    const simd_float3 local={offset.x,offset.y,-1};
    const simd_float3 ray=simd_act(cam.orientation,local);
    if (ray.y>=-.001f || cam.origin.y<=plane) return NO;
    *out=cam.origin+ray*((plane-cam.origin.y)/ray.y);
    return YES;
}
- (void)orbitBy:(CGFloat)radians zoomBy:(CGFloat)pinchLog about:(CGPoint)p {
    CGSize size=_hud.size;
    if (!_available || _shot.clock.phase!=BreachShotIdle || size.width<1 || size.height<1) return;
    const float zoom=BreachZoomDistanceScale(_zoomDistanceScale,(float)pinchLog);
    const float yaw=BreachOrbitYaw(_orbitYaw,(float)radians);
    if (zoom==_zoomDistanceScale && yaw==_orbitYaw) return;
    const RefCamera before=[self cameraForSize:size metresPerPoint:NULL];
    const simd_float3 previousFocus=_focus;
    _zoomDistanceScale=zoom; _orbitYaw=yaw;
    const RefCamera after=[self cameraForSize:size metresPerPoint:NULL];
    simd_float3 oldAnchor,newAnchor;
    if (DeckPointAt(before,size,p,_focus.y,&oldAnchor) && DeckPointAt(after,size,p,_focus.y,&newAnchor)) {
        const simd_float3 offset=oldAnchor-newAnchor;
        _focus+=(simd_float3){offset.x,0,offset.z};
    }
    _pan=YES;
    // Taking over with two fingers must not snap back an already stretched edge.
    // The spring owns that return; the transform cannot extend the overscroll.
    const simd_float2 lo=[self panMinimum], hi=[self panMaximum];
    _focus.x=clampf(_focus.x,fminf(lo.x,previousFocus.x),fmaxf(hi.x,previousFocus.x));
    _focus.z=clampf(_focus.z,fminf(lo.y,previousFocus.z),fmaxf(hi.y,previousFocus.z));
    [self placeCamera];
}
- (void)updateHUD {
    if (!_refreshHUD) return;
    _refreshHUD=NO;
    BOOL busy=[self busy], over=!busy && _game.status!=BreachTacticsPlaying;
    NSString *status = !_available ? L10n(@"tactics.missing") : over && _game.status==BreachTacticsWon ? L10n(@"tactics.won") :
                        over && _game.status==BreachTacticsLost ? L10n(@"tactics.lost") :
        _notice ?: (_selected<0 ? L10n(@"tactics.select") :
        _selected==_map.corporal ?
        L10nFormat(@"tactics.corporal",_game.turn,_game.units[_selected].ap,_shownHP[_selected]) :
        L10nFormat(@"tactics.readout",_game.turn,_selected+1,_game.units[_selected].ap,_shownHP[_selected]));
    if (_enemyIndex<_enemyCount) status=L10n(@"tactics.hostile");
    int damage=_available && _target>=0 ? BreachTacticsAttackDamage(&_game,_selected,_target) : 0;
    int chance=damage ? BreachTacticsHitChance(_game.units[_selected].cell,_game.units[_target].cell) : 0;
    NSString *action=L10nFormat(@"tactics.pulse",BreachTacticsAttackCost,chance,damage);
    [_hud show:@{@"status":status,@"action":action,@"showOrder":@(!over&&_order==TacticsPulse),
                 @"playing":@(_available&&!over),@"finished":@(_available&&over),@"ready":@(!busy)}];
}
- (BOOL)cellAt:(CGPoint)p into:(BreachTacticsCell *)cell {
    float r=BreachTacticsCellMeters*.5f;
    const simd_float3 c[4]={{-r,0,-r},{r,0,-r},{r,0,r},{-r,0,r}};
    for (int level=_map.levels-1;level>=0;level--)
    for (int z=0;z<_map.height;z++) for (int x=0;x<_map.width;x++) {
        BreachTacticsCell a={x,z,level};
        if (BreachTacticsTileAt(&_map,a)==BreachTacticsVoid) continue;
        CGPoint q[4]; BOOL valid=YES;
        for (int k=0;k<4;k++) valid &= [_refresh projectPoint:BreachBoardCenter(&_map,a,0)+c[k] to:&q[k]];
        if (valid && ContainsQuad(p,q)) { *cell=a; return YES; }
    }
    return NO;
}
- (BOOL)pointedCellAt:(CGPoint)p into:(BreachTacticsCell *)cell {
    int tapped=-1;
    CGFloat distance=15;
    for (int i=0;i<_game.unitCount;i++) if (_game.units[i].hp>0) {
        CGPoint center;
        if (![_refresh projectPoint:_drawAt[i]+(simd_float3){0,_game.units[i].enemy?.42:1.08,0} to:&center]) continue;
        CGFloat d=PointDistance(center,p);
        if (d<distance) { tapped=i; distance=d; }
    }
    if (tapped<0) return [self cellAt:p into:cell];
    *cell=_game.units[tapped].cell;
    return YES;
}
- (void)boardClick:(CGPoint)p {
    if (!_available || [self busy] || _game.status!=BreachTacticsPlaying) return;
    _notice=nil;
    BreachTacticsCell cell;
    if ([self pointedCellAt:p into:&cell]) [self previewCell:cell];
}
- (BreachBoardHold)holdAt:(CGPoint)p {
    BreachTacticsCell cell;
    if (!_available || [self busy] || _selected<0 || _game.status!=BreachTacticsPlaying ||
        ![self pointedCellAt:p into:&cell]) return (BreachBoardHold){.phase=BreachHoldPan};
    return BreachHoldBegin(&_game,_selected,cell);
}
- (void)showSight:(SKNode *)sight at:(simd_float3)at forward:(simd_float3)forward {
    CGPoint origin,front;
    if (![_refresh projectPoint:at to:&origin] || ![_refresh projectPoint:at+forward to:&front] ||
        !CGRectContainsPoint(_hud.toolbar.body,origin)) return;
    sight.position=origin;
    sight.zRotation=atan2(front.y-origin.y,front.x-origin.x);
    // Keep the rim just outside the unit ring and legible at the widest zoom.
    [sight setScale:MAX(.75,PointDistance(origin,front)/42)];
    sight.hidden=NO;
}
- (void)updateFacing {
    _currentSight.hidden=_arrivalSight.hidden=YES;
    const BOOL boardVisible=_game.status==BreachTacticsPlaying && _shot.clock.phase==BreachShotIdle;
    for (int i=0;i<_game.unitCount;i++) {
        _unitSight[i].hidden=YES;
        if (!boardVisible || _shownHP[i]<=0) continue;
        simd_float3 forward=simd_act(_actors[i].node.simdOrientation,(simd_float3){0,0,1});
        [self showSight:(i==_selected ? _currentSight : _unitSight[i]) at:_drawAt[i] forward:forward];
    }
    if (!boardVisible || _selected<0 || !_game.units[_selected].hp || !_facingDial.hidden) return;
    if (_count<=0 || (_order!=TacticsWalk && _moving!=_selected)) return;
    simd_float3 dest=BreachBoardCenter(&_map,_path[_count-1],0);
    if (simd_distance(dest,_drawAt[_selected])<.9f) return;
    float yaw=_arrivalYaw;
    if (_moving!=_selected) {
        BreachTacticsFacing facing=BreachRouteFacing(_game.units[_selected].cell,_path,_count);
        yaw=facing==BreachFacingNone ? _yaw[_selected] : BreachFacingYaw(facing);
    }
    [self showSight:_arrivalSight at:dest forward:(simd_float3){sinf(yaw),0,cosf(yaw)}];
}
- (BOOL)showHold:(BreachBoardHold)hold at:(CGPoint)p {
    if ([self busy] || hold.unit!=_selected || _game.status!=BreachTacticsPlaying) return NO;
    // Unproject the finger and the far rim onto the same deck. The short
    // axis of the tilted ring must clear the finger even at minimum zoom.
    float plane=hold.cell.level*BreachTacticsLevelMeters+.081f;
    simd_float3 center,rim;
    if (!DeckPointAt(_shownCamera,_hud.size,p,plane,&center) ||
        !DeckPointAt(_shownCamera,_hud.size,PointAdd(p,CGPointMake(0,44)),plane,&rim)) return NO;
    float radius=fmaxf(.60f,simd_distance(center,rim));
    if (hold.phase==BreachHoldReady && hold.target<0) {
        _holdRing.hidden=YES;
        _dialCenter=center;
        // Keep all eight keys on screen even when the press is near a rail.
        CGRect safe=CGRectInset(_hud.toolbar.body,81,81);
        _facingDial.position=CGRectIsEmpty(safe) ? p :
            CGPointMake(clampf(p.x,CGRectGetMinX(safe),CGRectGetMaxX(safe)),
                        clampf(p.y,CGRectGetMinY(safe),CGRectGetMaxY(safe)));
        for (int i=0;i<BreachFacingCount;i++) {
            float yaw=BreachFacingYaw(i);
            CGPoint front;
            if (![_refresh projectPoint:center+(simd_float3){sinf(yaw),0,cosf(yaw)} to:&front]) return NO;
            _sectors[i].zRotation=atan2(front.y-p.y,front.x-p.x);
        }
        BreachTacticsFacing facing=_previewFacing==BreachFacingNone ? hold.arrival : _previewFacing;
        if (facing==BreachFacingNone) facing=BreachFacingForYaw(_yaw[hold.unit]);
        _facingAccent.zRotation=_sectors[facing].zRotation;
        _facingAccent.hidden=NO;
        _facingDial.hidden=NO;
        return YES;
    }
    _holdRing.simdPosition=center;
    _holdRing.simdScale=simd_make_float3(radius,radius,radius);
    _holdRing.simdEulerAngles=(simd_float3){0,atan2f(-_cameraRight.z,_cameraRight.x),0};
    if (_holdRing.hidden) _holdFill.geometry.firstMaterial.diffuse.contents=Tint(hold.target>=0?0xff8878:0xb7fff1);
    NSUInteger steps=(NSUInteger)(HoldSegments*BreachHoldProgress(hold));
    [_holdFill.geometry geometryElementAtIndex:0].primitiveRange=NSMakeRange(0,2*steps);
    _holdRing.hidden=NO;
    return YES;
}
- (void)hideHold {
    _holdRing.hidden=_facingDial.hidden=_facingAccent.hidden=YES;
    _previewFacing=BreachFacingNone;
}
- (void)commitHeldShot:(BreachBoardHold)hold {
    if ([self busy] || hold.unit!=_selected || !BreachTacticsCanAttack(&_game,_selected,hold.target)) return;
    [self clearOrder];
    _order=TacticsPulse; _target=hold.target;
    [self command:@"execute"];
}
- (void)dragFacingFrom:(CGPoint)start to:(CGPoint)p cell:(BreachTacticsCell)c unit:(int)unit finish:(BOOL)finish {
    const simd_float3 center=_dialCenter;
    CGPoint o,x,z;
    const BOOL projected=[_refresh projectPoint:center to:&o] &&
        [_refresh projectPoint:center+(simd_float3){1,0,0} to:&x] &&
        [_refresh projectPoint:center+(simd_float3){0,0,1} to:&z];
    BreachTacticsFacing heading=BreachFacingNone;
    if (projected) {
        CGPoint drag=PointSub(p,start), east=PointSub(x,o), south=PointSub(z,o);
        heading=BreachFacingFromDrag(drag.x,drag.y,east.x,east.y,south.x,south.y,_previewFacing);
    }
    if (finish) {
        [self commitHeldMoveTo:c unit:unit heading:heading];
    } else if (heading!=_previewFacing) {
        _previewFacing=heading;
        if (heading!=BreachFacingNone) [self selectionFeedback];
    }
}
- (void)commitHeldMoveTo:(BreachTacticsCell)c unit:(int)unit heading:(BreachTacticsFacing)heading {
    if (!_available || [self busy] || unit!=_selected || _game.status!=BreachTacticsPlaying) return;
    BreachTacticsCell path[BreachTacticsMaxAP];
    const int steps=BreachTacticsPath(&_game,unit,c,path);
    if (steps<=0) return;
    if (heading==BreachFacingNone) heading=BreachRouteFacing(_game.units[unit].cell,path,steps);
    if (!BreachTacticsMove(&_game,unit,c)) return;
    [self clearOrder]; _notice=nil;
    [self endPanWithMomentum:NO];
    memcpy(_path,path,(size_t)steps*sizeof(*path));
    _count=steps; _moving=unit; _cursor=0;
#if TARGET_OS_IOS
    _stepPhase=0;
    [_stepFeedback prepare];
    [_arrivalFeedback prepare];
#endif
    _hasArrivalFacing=heading!=BreachFacingNone;
    _arrivalYaw=_hasArrivalFacing ? BreachFacingYaw(heading) : _yaw[unit];
    [self orderFeedback];
    [self highlight]; [self updateHUD];
}
- (void)previewCell:(BreachTacticsCell)dest {
    int i=BreachTacticsUnitAt(&_game,dest);
    if (i>=0 && !_game.units[i].enemy) {
        [self selectUnit:i];
    } else if (i>=0 && _order==TacticsPulse && i==_target) {
        [self command:@"execute"]; return;
    } else if (i>=0 && BreachTacticsCanAttack(&_game,_selected,i)) {
        [self clearOrder]; _order=TacticsPulse; _target=i;
    } else {
        [self clearOrder];
        int steps=i<0 ? BreachTacticsPath(&_game,_selected,dest,_path) : -1;
        if (steps>0) { _count=steps; _order=TacticsWalk; }
        else _notice=L10n(i<0?@"tactics.unreachable":@"tactics.blocked");
    }
    [self highlight]; [self updateHUD];
}
// MARK: - Shot playback

- (simd_float3)aimPoint:(int)unit {
    if (_game.units[unit].enemy) {
        SCNNode *body=((BreachMonster *)_actors[unit]).body;
        if (body) return [_board simdConvertPosition:(simd_float3){0,0,0} fromNode:body];
    }
    return _drawAt[unit]+(simd_float3){0,_game.units[unit].enemy?.44f:1.16f,0};
}
- (void)fireFrom:(int)attacker to:(int)target damage:(int)damage {
    const BOOL enemy=_game.units[attacker].enemy;
    SCNNode *muzzle=enemy ? nil : ((BreachActor *)_actors[attacker]).muzzle;
    simd_float3 origin=muzzle ? [_board simdConvertPosition:(simd_float3){0,0,0} fromNode:muzzle] :
                               [self aimPoint:attacker];
    const float miss=damage ? 0 : (arc4random_uniform(2) ? .9f : -.9f);
    _bullet=BreachBulletLaunch(origin,[self aimPoint:target],miss);
    _bulletTarget=target;
    _bulletDamage=damage;

    const uint32_t color=enemy ? 0xff9a52 : 0x78e4ff;
    SCNCapsule *round=[SCNCapsule capsuleWithCapRadius:.055f height:.20f];
    round.radialSegmentCount=8;
    round.firstMaterial=Highlight(enemy ? 0xffedc4 : 0xe4faff);
    _tracer=[SCNNode nodeWithGeometry:round];
    _tracer.castsShadow=NO;
    _tracer.simdPosition=origin;
    _tracer.simdOrientation=simd_quaternion((simd_float3){0,1,0},simd_normalize(_bullet.travel));
    SCNCone *tail=[SCNCone coneWithTopRadius:.048f bottomRadius:0 height:.35f];
    tail.radialSegmentCount=8;
    tail.firstMaterial=Highlight(color);
    SCNNode *streak=[SCNNode nodeWithGeometry:tail];
    streak.castsShadow=NO;
    streak.simdPosition=(simd_float3){0,-.23f,0};
    [_tracer addChildNode:streak];
    [_board addChildNode:_tracer];
    _pulseLight=(BreachEffectLight){.position=origin,.color=BreachLightRGB(color),.radius=3.2f,.energy=1.5f};
}
- (void)showHitOn:(int)unit health:(int)health {
    if (health >= _shownHP[unit]) return;
    _shownHP[unit]=health;
#if TARGET_OS_IOS
    if (!_game.units[unit].enemy) [_hurtFeedback notificationOccurred:UINotificationFeedbackTypeError];
#endif
    id<BreachActorView> view=_actors[unit];
    if ([view isKindOfClass:BreachActor.class]) [(BreachActor *)view reactToHit:health==0];
    _refreshHUD=YES;
}
- (void)advanceBullet:(float)dt {
    if (!_tracer) return;
    simd_float3 position;
    const bool arrived=BreachBulletAdvance(&_bullet,dt,&position);
    _tracer.simdPosition=position;
    _pulseLight.position=position;
    if (!arrived) return;
    [_tracer removeFromParentNode]; _tracer=nil;
    if (!_bulletDamage) return;

    [self showHitOn:_bulletTarget health:MAX(0,_shownHP[_bulletTarget]-_bulletDamage)];
    // Put the spark on the near side of the body so it remains visible.
    _pulseLight.position=position-simd_normalize(_bullet.travel)*.22f;
    [_impact removeFromParentNode];
    SCNSphere *spark=[SCNSphere sphereWithRadius:.14f];
    spark.segmentCount=10;
    spark.firstMaterial=Highlight(_game.units[_bulletTarget].enemy ? 0xe4faff : 0xffedc4);
    _impact=[SCNNode nodeWithGeometry:spark];
    _impact.castsShadow=NO;
    _impact.simdPosition=_pulseLight.position;
    [_board addChildNode:_impact];
    _impactTime=.20f;
}
// The depot holds only scenery, so units and HUD markers never obstruct a
// camera candidate. Try both shoulders and a shorter arm in cramped rooms.
- (BOOL)cameraClearFrom:(simd_float3)a to:(simd_float3)b {
    if (simd_length_squared(a-b)<.0001f) return YES;
    return [_depot.node hitTestWithSegmentFromPoint:SCNVector3Make(a.x,a.y,a.z)
        toPoint:SCNVector3Make(b.x,b.y,b.z) options:@{SCNHitTestBackFaceCullingKey:@NO}].count==0;
}
- (RefCamera)shotViewFrom:(int)attacker to:(int)target board:(RefCamera)board {
    const simd_float3 shooter=_drawAt[attacker], victim=_drawAt[target];
    const simd_float3 up={0,1,0}, span=victim-shooter;
    const simd_float3 horizontal={span.x,0,span.z};
    if (simd_length_squared(horizontal)<.01f) return board;
    const simd_float3 forward=simd_normalize(horizontal);
    const simd_float3 right=simd_cross(forward,up);
    const simd_float3 shoulder=shooter+up*1.52f, hit=[self aimPoint:target];
    const float reach[]={1.75f,1.10f,.70f};
    for (NSUInteger i=0;i<sizeof reach/sizeof *reach;++i) {
        for (int side=1;side>=-1;side-=2) {
            simd_float3 eye=shoulder-forward*reach[i]+right*(side*.46f)+up*(.43f+i*.12f);
            if (![self cameraClearFrom:shoulder to:eye] || ![self cameraClearFrom:eye to:hit]) continue;
            // Blend screen directions rather than world distances so both
            // the nearby marine and a distant target stay in the portrait frame.
            simd_float3 aim=simd_normalize(simd_normalize(shoulder-eye)*.35f+simd_normalize(hit-eye)*.65f);
            simd_float3 sideAxis=simd_normalize(simd_cross(aim,up));
            simd_float3 vertical=simd_cross(sideAxis,aim);
            return (RefCamera){.origin=eye,.orientation=simd_quaternion(simd_matrix(sideAxis,vertical,-aim)),
                               .focus=hit,.fov=62,.zNear=.06f};
        }
    }
    return board;
}
- (void)beginShotOn:(int)target {
    BreachActor *marine=(BreachActor *)_actors[_selected];
    _shot.clock=(BreachShotClock){.phase=BreachShotApproach,.hold=MAX(.58f,(float)marine.shotDuration+.23f)};
    _shot.attacker=_selected; _shot.target=target;
#if TARGET_OS_IOS
    [_fireFeedback prepare];
#endif
    _shot.board=_shownCamera;
    _shot.shoulder=[self shotViewFrom:_shot.attacker to:target board:_shot.board];
    const simd_float3 d=_drawAt[target]-_drawAt[_shot.attacker];
    _yaw[_shot.attacker]=atan2f(d.x,d.z);
}
- (void)advanceShot:(float)dt {
    BreachShotFrame frame=BreachShotAdvance(&_shot.clock,dt);
    const RefCamera a=_shot.board, b=_shot.shoulder;
    const float t=frame.camera;
    RefCamera camera=(RefCamera){.origin=a.origin+(b.origin-a.origin)*t,
        .orientation=simd_slerp(a.orientation,b.orientation,t),.focus=a.focus+(b.focus-a.focus)*t,
        .fov=a.fov+(b.fov-a.fov)*t,.zNear=a.zNear+(b.zNear-a.zNear)*t};
    _shownCamera=camera;
    [_refresh setCamera:camera];
    if (!frame.fire) return;
    const int attacker=_shot.attacker,target=_shot.target;
    if (!BreachTacticsAttack(&_game,attacker,target)) return;
#if TARGET_OS_IOS
    [_fireFeedback impactOccurred];
#endif
    BreachActor *marine=(BreachActor *)_actors[attacker];
    _attacker=attacker; _attackTime=(float)marine.shotDuration;
    [marine poseX:_drawAt[attacker].x z:_drawAt[attacker].z angle:_yaw[attacker] moving:NO attack:YES dt:0];
    [self fireFrom:attacker to:target damage:_shownHP[target]-_game.units[target].hp];
    _refreshHUD=YES;
}
- (void)command:(NSString *)action {
    if (!_available || [self busy]) return;
    _notice=nil;
    if ([action isEqualToString:@"squad"] && _game.status==BreachTacticsPlaying) {
        for (int j=1;j<=_game.unitCount;j++) {
            int i=(_selected+j)%_game.unitCount;
            if (!_game.units[i].enemy && _game.units[i].hp>0) {
                [self selectUnit:i];
                [self highlight]; [self updateHUD];
                break;
            }
        }
        return;
    }
    if ([action isEqualToString:@"retry"] && _game.status!=BreachTacticsPlaying) { [self reset]; return; }
    if (_game.status!=BreachTacticsPlaying) return;
    if ([action isEqualToString:@"end"]) {
        [self endPanWithMomentum:NO];
        [self clearOrder];
        _enemyCount=BreachTacticsResolveTurn(&_game,_enemyActions);
        [self orderFeedback];
        _enemyIndex=0; _cursor=0;
        if (_game.status==BreachTacticsLost) {
            _selected=_map.corporal;
            _pan=NO;
        } else if (_selected<0 || _game.units[_selected].hp<=0) {
            _selected=-1;
            for (int i=0;i<_game.unitCount;i++) if (!_game.units[i].enemy && _game.units[i].hp>0) { _selected=i; break; }
        }
    } else if ([action isEqualToString:@"execute"]) {
        [self endPanWithMomentum:NO];
        if (_order==TacticsPulse && _target>=0 && BreachTacticsCanAttack(&_game,_selected,_target)) {
            [self orderFeedback];
            [self beginShotOn:_target];
            [self clearOrder];
        }
    }
    _refreshHUD=YES;
    [self highlight]; [self updateHUD];
}
- (void)step:(float)dt controls:(ControlState)controls actions:(InputAction)actions {
    if (!CGSizeEqualToSize(_lastSize,_hud.size)) [self layout];
#if TARGET_OS_IOS || TARGET_OS_TV
    ScreenInsets insets=_hud.view ? _hud.view.safeAreaInsets : (ScreenInsets){};
    if (memcmp(&insets,&_lastInsets,sizeof insets)!=0) [self layout];
#endif
    if (!_available) return;
    if (actions&InputActionSpace) {
        if (_order==TacticsNoOrder) [self command:@"end"];
        else if (_order==TacticsPulse) [self command:@"execute"];
    }
    BOOL wasBusy=[self busy];
    _attackTime=fmaxf(0,_attackTime-dt);
    _impactTime=fmaxf(0,_impactTime-dt);
    _impact.opacity=fminf(1,_impactTime*8);
    if (_impactTime==0 && _impact) { [_impact removeFromParentNode]; _impact=nil; }
    [self advanceBullet:dt];
    if (_attackTime==0) _attacker=-1;
    for (int i=0;i<_game.unitCount;i++) {
        BOOL alive=_shownHP[i]>0, moving=NO;
        BreachTacticsEnemyAction *enemy=_enemyIndex<_enemyCount ? &_enemyActions[_enemyIndex] : NULL;
        const BOOL playerRoute = i==_moving;
        const BOOL enemyRoute = enemy && enemy->unit==i;
        const int steps = playerRoute ? _count : enemyRoute ? enemy->pathCount : 0;
        float remaining = dt;
#if TARGET_OS_IOS
        float walkingSeconds=0;
#endif
        // Spend the whole frame along the route, including the remainder after a corner.
        // Each segment still ends exactly at the resolved cell center.
        while (_cursor<steps && remaining>0) {
            BreachTacticsCell cell = playerRoute ? _path[_cursor] : enemy->path[_cursor];
            simd_float3 target = BreachBoardCenter(&_map,cell,0);
            simd_float3 vector = target-_drawAt[i];
            float length = simd_length(vector);
            if (length<=.001f) {
                _drawAt[i]=target;
                ++_cursor;
                continue;
            }
            BOOL lifting = fabsf(vector.y)>.001f;
            // Match the unscaled Mixamo run stride; robots retain their own pace.
            const float pace = lifting ? 4.6f : playerRoute ? 4.42f : 5.7f;
            if (!lifting) _yaw[i]=atan2f(vector.x,vector.z);
            const float seconds = length/pace;
#if TARGET_OS_IOS
            if (playerRoute && !lifting) walkingSeconds+=fminf(remaining,seconds);
#endif
            moving = !lifting;
            if (remaining<seconds) {
                _drawAt[i]+=vector*(remaining/seconds);
                break;
            }
            _drawAt[i]=target;
            remaining-=seconds;
            ++_cursor;
        }
#if TARGET_OS_IOS
        if (playerRoute) {
            BreachActor *marine=(BreachActor *)_actors[i];
            if (_cursor>=steps) [_arrivalFeedback impactOccurred];
            else if (BreachFootstepAdvance(&_stepPhase,walkingSeconds,marine.stepInterval)) {
                [_stepFeedback impactOccurredWithIntensity:.45];
                [_stepFeedback prepare];
            }
        }
#endif
        if (playerRoute && _cursor>=steps) {
            if (_hasArrivalFacing) _yaw[i]=_arrivalYaw;
            moving=NO; _moving=-1; [self clearOrder];
        }
        if (_carriers[i].simdPosition.y!=_drawAt[i].y) [_carriers[i] setDeckHeight:_drawAt[i].y];
        id<BreachActorView> actor=_actors[i];
        BOOL falling=[actor isKindOfClass:BreachActor.class] && [(BreachActor *)actor keepsFallPose];
        actor.node.hidden=!alive && !falling;
        if (alive || falling) [actor poseX:_drawAt[i].x z:_drawAt[i].z angle:_yaw[i]
                              moving:moving attack:i==_attacker dt:dt];
    }
    if (_enemyIndex<_enemyCount && _attackTime==0 && !_tracer) {
        BreachTacticsEnemyAction *enemy=&_enemyActions[_enemyIndex];
        if (_cursor>=enemy->pathCount) {
            if (enemy->target>=0) {
                _attacker=enemy->unit; _attackTime=.31;
                simd_float3 d=_drawAt[enemy->target]-_drawAt[enemy->unit];
                _yaw[enemy->unit]=atan2f(d.x,d.z);
                [self fireFrom:enemy->unit to:enemy->target damage:enemy->damage];
                enemy->target=-1;
            } else { ++_enemyIndex; _cursor=0; _refreshHUD=YES; }
        }
    }
    if (_shot.clock.phase!=BreachShotIdle) [self advanceShot:dt];
    else if (_pan) [self advanceMapPan:dt];
    else if (_selected>=0) {
        simd_float3 delta=[self followPointForUnit:_selected]-_focus;
        float blend=BreachCameraFollowBlend(dt);
        if (blend>0 && simd_length_squared(delta)>1e-6f) {
            _focus+=delta*blend;
            [self placeCamera];
        }
    }
    if (_depot.usesStudyLighting) {
        BreachEffectLight pulse=_pulseLight;
        float envelope=_tracer ? 1 : _impact.opacity;
        pulse.energy*=envelope*envelope;
        [_depot updateEffectLight:pulse
                            camera:_shownCamera.origin orientation:_shownCamera.orientation];
    }
    [_hud advanceHold:dt];
    [self updateFacing];
    if (wasBusy && ![self busy]) { _refreshHUD=YES; [self highlight]; }
    [self updateHUD];
}
- (void)applicationResignedActive { [_hud pointerCancel]; }
@end
