#import "App.h"
#import "Render.h"
#import "Common.h"
#import "UI.h"
#import "BreachActors.h"
#import "BreachTacticsBadge.h"
#import "BreachDepot.h"
#import "BreachFlyingInsect.h"
#import "../Game/BreachTactics.h"
#import "../Game/BreachTacticsShot.h"
#import "../Game/BreachTacticsPan.h"
#import <QuartzCore/QuartzCore.h>
#import "../Game/BreachTacticsGesture.h"
#include <limits.h>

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
static simd_float3 Center(const BreachTacticsMap *map,BreachTacticsCell cell,float y) {
    float s=BreachTacticsCellMeters;
    return (simd_float3){map->originX+cell.x*s,cell.level*BreachTacticsLevelMeters+y,map->originZ+cell.z*s};
}
static int GridNumber(id object,int fallback) {
    if (![object isKindOfClass:NSNumber.class]) return fallback;
    double v=[object doubleValue];
    return isfinite(v) && v>=INT_MIN && v<=INT_MAX && trunc(v)==v ? (int)v : fallback;
}
static BOOL GridCell(id row,BreachTacticsCell *cell) {
    if (![row isKindOfClass:NSArray.class] || [row count]<3) return NO;
    *cell=(BreachTacticsCell){GridNumber(row[0],-1),GridNumber(row[1],-1),GridNumber(row[2],-1)};
    return cell->x>=0 && cell->z>=0 && cell->level>=0;
}
static BOOL GridMask(id rows,int count,uint8_t *bytes) {
    if (![rows isKindOfClass:NSArray.class] || [rows count]!=(NSUInteger)count) return NO;
    for (int i=0;i<count;i++) {
        int n=GridNumber(rows[i],-1);
        if (n<0 || n>15) return NO;
        bytes[i]=(uint8_t)n;
    }
    return YES;
}
static CGPoint Pixels(CGPoint at,CGSize size) { return CGPointMake(at.x*size.width,at.y*size.height); }
static BOOL PointerInside(CGPoint at) { return at.x>=0 && at.x<=1 && at.y>=0 && at.y<=1; }
static BOOL ContainsQuad(CGPoint p,const CGPoint q[4]) {
    int pos=0,neg=0;
    for (int i=0;i<4;i++) {
        CGPoint a=q[i],b=q[(i+1)%4];
        CGFloat d=(b.x-a.x)*(p.y-a.y)-(b.y-a.y)*(p.x-a.x);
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
    CGPoint p=Pixels(at,self.size);
    if (!self.toolbar) [self.mode boardClick:p];
    else if (![self.toolbar activateAt:p] && CGRectContainsPoint(self.toolbar.body,p))
        [self.mode boardClick:p];
}
- (BOOL)pointerDefersClickUntilRelease { return YES; }
- (void)pointerDown:(CGPoint)at {
    _pressAt=_dragAt=Pixels(at,self.size);
    _dragBoard=!self.toolbar || CGRectContainsPoint(self.toolbar.body,_pressAt);
    if (_dragBoard) [self.mode endPanWithMomentum:NO];
    _consumeClick=NO;
    _hold=_dragBoard ? [self.mode holdAt:_pressAt] : (BreachBoardHold){0};
    [self.toolbar beginAt:_pressAt];
}
- (void)advanceHold:(float)dt {
    if (_hold.phase!=BreachHoldWaiting && _hold.phase!=BreachHoldReady) return;
    if (BreachHoldAdvance(&_hold,dt)) _consumeClick=YES;
    if (![self.mode showHold:_hold at:_dragAt]) [self pointerCancel];
}
- (void)pointerDrag:(CGPoint)at {
    if (!_dragBoard) return;
    if (!PointerInside(at)) {
        [self pointerCancel];
        return;
    }
    CGPoint p=Pixels(at,self.size);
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
    CGPoint p=Pixels(at,self.size);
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
    CGPoint p=Pixels(at,self.size);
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
    char _tiles[BreachTacticsMaxPath];
    uint8_t _edges[BreachTacticsMaxPath], _sightEdges[BreachTacticsMaxPath];
    BreachDepot *_depot;
    SCNNode *_board,*_grid,*_objective,*_holdRing,*_holdFill,*_facingArrow;
    SKLabelNode *_goalHint;
    SCNGeometry *_markGeometry;
    NSMutableSet<NSNumber *> *_litMarks;
    NSMutableDictionary<NSNumber *,SCNNode *> *_marks;
    NSMutableArray<SCNNode *> *_apBadges;
    NSUInteger _visibleAPBadges;
    SCNNode *_carriers[BreachTacticsMaxUnits];
    SCNNode *_flash,*_impact;
    float _impactTime;
    RefCamera _shownCamera;
    struct {
        BreachShotClock clock;
        RefCamera board, shoulder;
        int attacker, target;
    } _shot;
    SCNMaterial *_pathMark,*_selection,*_targetMark;
    BreachActorArt *_soldiers[BreachTacticsMaxUnits];
    BreachInsectArt *_robot;
    id<BreachActorView> _actors[BreachTacticsMaxUnits];
    simd_float3 _drawAt[BreachTacticsMaxUnits];
    float _yaw[BreachTacticsMaxUnits], _attackTime, _flashTime;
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
- (InputTouchLayout)touchLayout { return InputTouchLayoutSingleStick; } // Never activated in this mode.
#endif
- (instancetype)initWithRefresh:(SceneKitRefresh *)refresh size:(CGSize)size {
    if (!(self=[super init])) return nil;
    _refresh=refresh; _zoomDistanceScale=1;
    _hud=[[BreachTacticsOverlay alloc] initWithSize:size];
    _hud.mode=self;
    _hud.scaleMode=SKSceneScaleModeResizeFill;
    _hud.backgroundColor=SKColor.clearColor;
    refresh.scene.background.contents=Tint(0x0b121a);
#if BREACH_STUDY_ENABLED
    NSDictionary *plan=BreachDepotStudyPlan();
    if ([self loadGrid:plan[@"tactics"]] && BreachTacticsInit(&_game,&_map))
        _depot=[[BreachDepot alloc] initWithStudyPlan:plan];
#endif
    _available=(_depot!=nil);
    if (!_available) { _selected=-1; [self layout]; return self; }
    refresh.worldScene.renderer=_depot;
    _robot=[[BreachInsectArt alloc] initWithURL:FSURL(@"Models",@"Sentry",@"usdz") kind:BreachSentry];
    [self makeOverlay];
    [self reset];
    [self layout];
    NSArray<NSString *> *args=NSProcessInfo.processInfo.arguments;
    BOOL demo=[args containsObject:@"--breach-tactics-demo-route"];
    if (demo || [args containsObject:@"--breach-tactics-preview-route"]) {
        int farthest=0;
        BreachTacticsCell dest={0};
        simd_float3 start=_drawAt[_selected];
        for (int z=0;z<_map.height;z++) for (int x=0;x<_map.width;x++) {
            BreachTacticsCell c={x,z,0};
            int n=BreachTacticsPath(&_game,_selected,c,NULL);
            if (n>farthest && Center(&_map,c,0).z<start.z) { farthest=n; dest=c; }
        }
        if (farthest) {
            [self previewCell:dest];
            if (demo) [self commitHeldMoveTo:dest unit:_selected heading:BreachFacingNone];
        }
    }
#if BREACH_STUDY_ENABLED
    if ([args containsObject:@"--breach-tactics-inspect-core"]) {
        NSArray *bridge=BreachDepotStudyPlan()[@"bridge"];
        if ([bridge isKindOfClass:NSArray.class] && bridge.count==4) {
            _focus=(simd_float3){([bridge[0] floatValue]+[bridge[2] floatValue])*.5f,0,
                                 ([bridge[1] floatValue]+[bridge[3] floatValue])*.5f};
            _pan=YES;
            [self placeCamera];
        }
    }
#if TARGET_OS_OSX
    // Use the combat camera for a still without firing or advancing a turn.
    NSUInteger shot=[args indexOfObject:@"--breach-tactics-inspect-shot"];
    if ([args containsObject:@"--render-play"] && shot!=NSNotFound && shot+2<args.count) {
        NSInteger marine=[args[shot+1] integerValue], target=[args[shot+2] integerValue];
        if (marine>0 && marine<=_game.unitCount && !_game.units[marine-1].enemy &&
            target>0 && target<=_game.unitCount && _game.units[target-1].enemy) {
            [self selectUnit:(int)marine-1];
            _focus=[self followPointForUnit:_selected];
            [self highlight];
            [self layout];
            _shownCamera=[self shotViewFrom:_selected to:(int)target-1 board:_shownCamera];
            [_refresh setCamera:_shownCamera];
        }
    }
#endif
#endif
    return self;
}
- (BOOL)loadGrid:(id)object {
    if (![object isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *grid=object;
    _map.width=GridNumber(grid[@"width"],0);
    _map.height=GridNumber(grid[@"height"],0);
    _map.levels=GridNumber(grid[@"levels"],0);
    if (_map.width<1 || _map.width>BreachTacticsMaxWidth || _map.height<1 ||
        _map.height>BreachTacticsMaxHeight || _map.levels!=1) return NO;
    int count=_map.width*_map.height*_map.levels;
    id origin=grid[@"origin"], tiles=grid[@"tiles"], units=grid[@"units"];
    if (![origin isKindOfClass:NSArray.class] || [origin count]!=2 ||
        ![origin[0] isKindOfClass:NSNumber.class] || ![origin[1] isKindOfClass:NSNumber.class] ||
        ![tiles isKindOfClass:NSString.class] || ![units isKindOfClass:NSArray.class]) return NO;
    NSData *ascii=[tiles dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:NO];
    if (ascii.length!=(NSUInteger)count || !GridMask(grid[@"edges"],count,_edges) ||
        [units count]<1 || [units count]>BreachTacticsMaxUnits || !GridCell(grid[@"exit"],&_map.exit)) return NO;
    _map.originX=[origin[0] floatValue]; _map.originZ=[origin[1] floatValue];
    if (!isfinite(_map.originX) || !isfinite(_map.originZ)) return NO;
    memcpy(_tiles,ascii.bytes,ascii.length);
    _map.tiles=_tiles; _map.edgeMask=_edges; _map.requireExtraction=true;
    if (grid[@"sightEdges"]) {
        if (!GridMask(grid[@"sightEdges"],count,_sightEdges)) return NO;
        _map.sightMask=_sightEdges;
    }
    id destinations=grid[@"destinations"];
    if (![destinations isKindOfClass:NSArray.class] || [destinations count]<1 ||
        [destinations count]>BreachTacticsMaxDestinations) return NO;
    _map.destinationCount=(int)[destinations count];
    for (int i=0;i<_map.destinationCount;i++)
        if (!GridCell(destinations[i],&_map.destinations[i]) || [destinations[i] count]!=3) return NO;
    _map.unitCount=(int)[units count];
    for (int i=0;i<_map.unitCount;i++) {
        id row=units[i];
        BreachTacticsCell cell;
        if (!GridCell(row,&cell) || [row count]!=4) return NO;
        int enemy=GridNumber(row[3],-1);
        if (enemy<0 || enemy>1) return NO;
        _map.starts[i]=(BreachTacticsUnit){.cell=cell,.hp=enemy?3:BreachTacticsMaxHP,
                                          .ap=enemy?0:BreachTacticsMaxAP,.enemy=enemy!=0};
    }
    _map.corporal=GridNumber(grid[@"corporal"],-1);
    if (!grid[@"corporal"]) {
        // Older staged maps have no rank field. The first friendly leads the squad.
        for (int i=0;i<_map.unitCount;i++) if (!_map.starts[i].enemy) { _map.corporal=i; break; }
    }
    if (_map.corporal<0 || _map.corporal>=_map.unitCount || _map.starts[_map.corporal].enemy) return NO;
    NSArray *escort=grid[@"escortArmor"] ?: @[];
    if (![escort isKindOfClass:NSArray.class]) return NO;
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
            if (![@[@"Mantis",@"Bulwark",@"Relay",@"Riptide",@"Warden"] containsObject:slot]) return NO;
        }
        if (!art[slot]) {
            BreachActorArt *variant=[[BreachActorArt alloc] initWithName:name armor:slot motions:common];
            if (!variant.ready) return NO;
            art[slot]=variant;
        }
        _soldiers[i]=art[slot];
    }
    return next==escort.count;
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
    // A flat, high-contrast arrow pointing along +Z before rotating it.
    const SCNVector3 arrow[]={{-.065,0,-.38},{.065,0,-.38},{.065,0,.13},{-.065,0,.13},
                              {-.24,0,.11},{.24,0,.11},{0,0,.49}};
    const uint16_t arrowIndices[]={0,1,2,0,2,3,4,5,6};
    SCNGeometrySource *arrowSource=[SCNGeometrySource geometrySourceWithVertices:arrow count:7];
    SCNGeometryElement *arrowElement=[SCNGeometryElement geometryElementWithData:
        [NSData dataWithBytes:arrowIndices length:sizeof arrowIndices]
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:3 bytesPerIndex:sizeof(uint16_t)];
    SCNGeometry *arrowGeometry=[SCNGeometry geometryWithSources:@[arrowSource] elements:@[arrowElement]];
    arrowGeometry.firstMaterial=_selection;
    _facingArrow=[SCNNode nodeWithGeometry:arrowGeometry];
    _facingArrow.hidden=YES; _facingArrow.castsShadow=NO;
    [_board addChildNode:_facingArrow];
    _holdRing=HoldArc(.085f,0x405463,10);
    _holdFill=HoldArc(.05f,0xb7fff1,11);
    [_holdRing addChildNode:_holdFill];
    _holdRing.hidden=YES;
    [_board addChildNode:_holdRing];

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
    _selected=unit;
    [self endPanWithMomentum:NO];
    _pan=NO;
    [self clearOrder];
    // Selection changes the tracking target, not the current camera position.
}
- (void)reset {
    BreachTacticsInit(&_game,&_map);
    _moving=_attacker=-1; _cursor=_enemyCount=_enemyIndex=0; _attackTime=_flashTime=0;
    [_flash removeFromParentNode]; _flash=nil;
    [_impact removeFromParentNode]; _impact=nil; _impactTime=0;
    _shot.clock=(BreachShotClock){0};
    [self clearOrder];
    _selected=_map.corporal; _notice=nil;
    const simd_float3 light=_depot.keyLightDirection;
    for (int i=0;i<_game.unitCount;i++) {
        [_carriers[i] removeFromParentNode];
        BreachTacticsUnit u=_game.units[i];
        _actors[i]=u.enemy ? (id<BreachActorView>)[[BreachBeetle alloc] initWithArt:_robot radius:.37 lightDirection:light]
          : [[BreachActor alloc] initWithArt:_soldiers[i] height:1.82 color:0x9fe5dc soldier:YES lightDirection:light];
        if (!u.enemy) {
            BreachActor *marine=(BreachActor *)_actors[i];
            marine.usesTacticsPoses=YES;
            marine.groundRing.geometry.firstMaterial=_selection;
            marine.groundRing.opacity=1;
        }
        _carriers[i]=[SCNNode node];
        [_refresh.localWorld addChildNode:_carriers[i]];
        [_carriers[i] addChildNode:_actors[i].node];
        _drawAt[i]=Center(&_map,u.cell,0);
        _carriers[i].simdPosition=(simd_float3){0,_drawAt[i].y,0}; _yaw[i]=u.enemy?0:M_PI; _shownHP[i]=u.hp;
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
        node.simdPosition=Center(&_map,c,.026);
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
    badge.simdPosition=Center(&_map,cell,.19f);
    BreachTacticsSetAPBadgeValue(badge,remaining);
    badge.hidden=NO;
}
- (void)highlight {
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
- (BOOL)busy { return _moving>=0 || _enemyIndex<_enemyCount || _attackTime>0 || _shot.clock.phase!=BreachShotIdle; }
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
    simd_float3 focus=_focus+right*((size.width*.5f-CGRectGetMidX(body))*metresPerPoint)
                    +up*((size.height*.5f-CGRectGetMidY(body))*metresPerPoint);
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
    _objective.simdPosition=Center(&_map,target,.071);
    CGRect body=_hud.toolbar.body;
    if (CGRectIsEmpty(body)) { _goalHint.hidden=YES; return; }
    CGPoint point;
    if (![_refresh projectPoint:Center(&_map,target,.37) to:&point]) {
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
    const simd_float3 local={(p.x-size.width*.5f)/focal,(p.y-size.height*.5f)/focal,-1};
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
    BOOL over=_game.status!=BreachTacticsPlaying, busy=[self busy];
    NSString *status = !_available ? L10n(@"tactics.missing") : _game.status==BreachTacticsWon ? L10n(@"tactics.won") :
                        _game.status==BreachTacticsLost ? L10n(@"tactics.lost") :
        _notice ?: (_selected<0 ? L10n(@"tactics.select") :
        _selected==_map.corporal ?
        L10nFormat(@"tactics.corporal",_game.turn,_game.units[_selected].ap,_game.units[_selected].hp) :
        L10nFormat(@"tactics.readout",_game.turn,_selected+1,_game.units[_selected].ap,_game.units[_selected].hp));
    if (_enemyIndex<_enemyCount) status=L10n(@"tactics.hostile");
    int damage=_target>=0 ? BreachTacticsAttackDamage(&_game,_selected,_target) : 0;
    NSString *action=_order==TacticsWalk ? L10nFormat(@"tactics.move",_count) :
        L10nFormat(@"tactics.pulse",BreachTacticsAttackCost,damage);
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
        for (int k=0;k<4;k++) valid &= [_refresh projectPoint:Center(&_map,a,0)+c[k] to:&q[k]];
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
- (BOOL)showHold:(BreachBoardHold)hold at:(CGPoint)p {
    if ([self busy] || hold.unit!=_selected || _game.status!=BreachTacticsPlaying) return NO;
    // Unproject the finger and the far rim onto the same deck. The short
    // axis of the tilted ring must clear the finger even at minimum zoom.
    float plane=hold.cell.level*BreachTacticsLevelMeters+.081f;
    simd_float3 center,rim;
    if (!DeckPointAt(_shownCamera,_hud.size,p,plane,&center) ||
        !DeckPointAt(_shownCamera,_hud.size,PointAdd(p,CGPointMake(0,44)),plane,&rim)) return NO;
    float radius=fmaxf(.60f,simd_distance(center,rim));
    _holdRing.simdPosition=center;
    _holdRing.simdScale=simd_make_float3(radius,radius,radius);
    _holdRing.simdEulerAngles=(simd_float3){0,atan2f(-_cameraRight.z,_cameraRight.x),0};
    if (_holdRing.hidden) _holdFill.geometry.firstMaterial.diffuse.contents=Tint(hold.target>=0?0xff8878:0xb7fff1);
    NSUInteger steps=(NSUInteger)(HoldSegments*BreachHoldProgress(hold));
    [_holdFill.geometry geometryElementAtIndex:0].primitiveRange=NSMakeRange(0,2*steps);
    _holdRing.hidden=NO;
    return YES;
}
- (void)hideHold { _holdRing.hidden=YES; _facingArrow.hidden=YES; }
- (void)commitHeldShot:(BreachBoardHold)hold {
    if ([self busy] || hold.unit!=_selected || !BreachTacticsCanAttack(&_game,_selected,hold.target)) return;
    [self clearOrder];
    _order=TacticsPulse; _target=hold.target;
    [self command:@"execute"];
}
- (void)dragFacingFrom:(CGPoint)start to:(CGPoint)p cell:(BreachTacticsCell)c unit:(int)unit finish:(BOOL)finish {
    _facingArrow.hidden=YES;
    const simd_float3 center=Center(&_map,c,0);
    CGPoint o,x,z;
    const BOOL projected=[_refresh projectPoint:center to:&o] &&
        [_refresh projectPoint:center+(simd_float3){1,0,0} to:&x] &&
        [_refresh projectPoint:center+(simd_float3){0,0,1} to:&z];
    BreachTacticsFacing heading=BreachFacingNone;
    if (projected) {
        CGPoint drag=PointSub(p,start), east=PointSub(x,o), south=PointSub(z,o);
        heading=BreachFacingFromDrag(drag.x,drag.y,east.x,east.y,south.x,south.y);
    }
    if (finish) {
        [self commitHeldMoveTo:c unit:unit heading:heading];
    } else if (heading!=BreachFacingNone) {
        _facingArrow.simdPosition=Center(&_map,c,.112f);
        _facingArrow.simdEulerAngles=(simd_float3){0,(float)heading*M_PI_2,0};
        _facingArrow.hidden=NO;
    }
}
- (void)commitHeldMoveTo:(BreachTacticsCell)c unit:(int)unit heading:(BreachTacticsFacing)heading {
    if (!_available || [self busy] || unit!=_selected || _game.status!=BreachTacticsPlaying) return;
    BreachTacticsCell path[BreachTacticsMaxAP];
    const int steps=BreachTacticsPath(&_game,unit,c,path);
    if (steps<=0 || !BreachTacticsMove(&_game,unit,c)) return;
    [self clearOrder]; _notice=nil;
    [self endPanWithMomentum:NO];
    memcpy(_path,path,(size_t)steps*sizeof(*path));
    _count=steps; _moving=unit; _cursor=0;
    _hasArrivalFacing=heading!=BreachFacingNone;
    if (_hasArrivalFacing) _arrivalYaw=(float)heading*M_PI_2;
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
- (void)pulseFrom:(int)attacker to:(int)target {
    id<BreachActorView> view=_actors[attacker];
    SCNNode *muzzle=[view isKindOfClass:BreachActor.class] ? ((BreachActor *)view).muzzle : nil;
    simd_float3 start=muzzle ? muzzle.simdWorldPosition :
        _drawAt[attacker]+(simd_float3){0,_game.units[attacker].enemy?.47:1.05,0};
    simd_float3 end=_drawAt[target]+(simd_float3){0,.44,0}, delta=end-start;
    if (simd_length_squared(delta)<.01f) return;
    SCNCylinder *line=[SCNCylinder cylinderWithRadius:.038 height:simd_length(delta)];
    line.firstMaterial=Highlight(_game.units[attacker].enemy?0xf9a66c:0xa6ecff);
    [_flash removeFromParentNode]; _flash=[SCNNode nodeWithGeometry:line]; _flashTime=.19f;
    _flash.simdPosition=(start+end)*.5f;
    _flash.simdOrientation=simd_quaternion((simd_float3){0,1,0},simd_normalize(delta));
    [_board addChildNode:_flash];
}
- (void)showHitOn:(int)unit health:(int)health {
    if (health >= _shownHP[unit]) return;
    _shownHP[unit]=health;
    id<BreachActorView> view=_actors[unit];
    if ([view isKindOfClass:BreachActor.class]) [(BreachActor *)view reactToHit:health==0];
    _refreshHUD=YES;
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
    const simd_float3 shoulder=shooter+up*1.52f, hit=victim+up*.44f;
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
    BreachActor *marine=(BreachActor *)_actors[attacker];
    _attacker=attacker; _attackTime=(float)marine.shotDuration;
    [marine poseX:_drawAt[attacker].x z:_drawAt[attacker].z angle:_yaw[attacker] moving:NO attack:YES dt:0];
    [self pulseFrom:attacker to:target];
    [self showHitOn:target health:_game.units[target].hp];
    [_impact removeFromParentNode];
    SCNSphere *spark=[SCNSphere sphereWithRadius:.12f];
    spark.segmentCount=10;
    spark.firstMaterial=Highlight(0xe4faff);
    _impact=[SCNNode nodeWithGeometry:spark];
    _impact.castsShadow=NO;
    _impact.simdPosition=_drawAt[target]+(simd_float3){0,.44,0};
    [_board addChildNode:_impact];
    _impactTime=.28f;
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
    if (actions&InputActionSpace) [self command:_order==TacticsNoOrder?@"end":@"execute"];
    BOOL wasBusy=[self busy];
    _attackTime=fmaxf(0,_attackTime-dt);
    _flashTime=fmaxf(0,_flashTime-dt);
    _flash.opacity=fminf(1,_flashTime*11);
    _impactTime=fmaxf(0,_impactTime-dt);
    _impact.opacity=fminf(1,_impactTime*8);
    if (_impactTime==0 && _impact) { [_impact removeFromParentNode]; _impact=nil; }
    if (_flashTime==0 && _flash) { [_flash removeFromParentNode]; _flash=nil; }
    if (_attackTime==0) _attacker=-1;
    for (int i=0;i<_game.unitCount;i++) {
        BOOL alive=_shownHP[i]>0, moving=NO;
        BreachTacticsEnemyAction *enemy=_enemyIndex<_enemyCount ? &_enemyActions[_enemyIndex] : NULL;
        const BOOL playerRoute = i==_moving;
        const BOOL enemyRoute = enemy && enemy->unit==i;
        const int steps = playerRoute ? _count : enemyRoute ? enemy->pathCount : 0;
        float remaining = dt;
        // Spend the whole frame along the route, including the remainder after a corner.
        // Each segment still ends exactly at the resolved cell center.
        while (_cursor<steps && remaining>0) {
            BreachTacticsCell cell = playerRoute ? _path[_cursor] : enemy->path[_cursor];
            simd_float3 target = Center(&_map,cell,0);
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
            moving = !lifting;
            if (remaining<seconds) {
                _drawAt[i]+=vector*(remaining/seconds);
                break;
            }
            _drawAt[i]=target;
            remaining-=seconds;
            ++_cursor;
        }
        if (playerRoute && _cursor>=steps) {
            if (_hasArrivalFacing) _yaw[i]=_arrivalYaw;
            moving=NO; _moving=-1; [self clearOrder];
        }
        _carriers[i].simdPosition=(simd_float3){0,_drawAt[i].y,0};
        id<BreachActorView> actor=_actors[i];
        BOOL falling=[actor isKindOfClass:BreachActor.class] && [(BreachActor *)actor keepsFallPose];
        actor.node.hidden=!alive && !falling;
        if (alive || falling) [actor poseX:_drawAt[i].x z:_drawAt[i].z angle:_yaw[i]
                              moving:moving attack:i==_attacker dt:dt];
    }
    if (_enemyIndex<_enemyCount && _attackTime==0) {
        BreachTacticsEnemyAction *enemy=&_enemyActions[_enemyIndex];
        if (_cursor>=enemy->pathCount) {
            if (enemy->target>=0) {
                _attacker=enemy->unit; _attackTime=.31;
                simd_float3 d=_drawAt[enemy->target]-_drawAt[enemy->unit];
                _yaw[enemy->unit]=atan2f(d.x,d.z);
                [self pulseFrom:enemy->unit to:enemy->target];
                [self showHitOn:enemy->target health:MAX(0,_shownHP[enemy->target]-enemy->damage)];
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
    [_hud advanceHold:dt];
    if (wasBusy && ![self busy]) { _refreshHUD=YES; [self highlight]; }
    [self updateHUD];
}
- (void)applicationResignedActive { [_hud pointerCancel]; }
@end
