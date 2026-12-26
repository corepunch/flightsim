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
#import "../../../plugins/locomotion/Locomotion.h"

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
// MARK: - Deck markers

static SCNNode *DeckMarker(const SCNVector3 *vertices,int vertexCount,const uint16_t *indices,
                           int triangleCount,uint32_t color,NSInteger order) {
    SCNGeometrySource *source=[SCNGeometrySource geometrySourceWithVertices:vertices count:vertexCount];
    NSData *data=[NSData dataWithBytes:indices length:3*triangleCount*sizeof(*indices)];
    SCNGeometryElement *element=[SCNGeometryElement geometryElementWithData:data
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:triangleCount bytesPerIndex:sizeof(*indices)];
    SCNGeometry *geometry=[SCNGeometry geometryWithSources:@[source] elements:@[element]];
    SCNMaterial *material=Highlight(color);
    // Hold feedback must clear the finger and remain visible through scenery.
    if (order) {
        material.readsFromDepthBuffer=NO;
        material.writesToDepthBuffer=NO;
    }
    geometry.firstMaterial=material;
    SCNNode *node=[SCNNode nodeWithGeometry:geometry];
    node.castsShadow=NO;
    node.renderingOrder=order;
    return node;
}

enum { HoldSegments=64 };
static SCNNode *DeckArc(float inner,float outer,float tip,float degrees,uint32_t color,NSInteger order) {
    const int segments=degrees==360 ? HoldSegments : 16;
    SCNVector3 vertices[2*(HoldSegments+1)];
    uint16_t indices[6*HoldSegments];
    for (int i=0;i<=segments;i++) {
        const float t=1-2.f*i/segments;
        const float angle=t*degrees*M_PI/360;
        const simd_float3 direction={sinf(angle),0,cosf(angle)};
        const int a=2*i;
        vertices[a]=SCNVector3FromFloat3(direction*inner);
        vertices[a+1]=SCNVector3FromFloat3(direction*(outer+tip*fmaxf(0,1-2*fabsf(t))));
        if (i==segments) break;
        const uint16_t pair[]={a,a+2,a+1,a+2,a+3,a+1};
        memcpy(&indices[6*i],pair,sizeof pair);
    }
    return DeckMarker(vertices,2*(segments+1),indices,2*segments,color,order);
}

static SCNNode *FacingPointer(SCNTorus *ring,uint32_t color) {
    // A single tip on local +Z, with the base curved along the outside of the ring.
    const float gap=1.5f*ring.pipeRadius;
    const float radius=ring.ringRadius+ring.pipeRadius+gap;
    enum { segments=8 };
    SCNVector3 vertices[segments+2];
    uint16_t indices[3*segments];
    vertices[0]=SCNVector3Make(0,0,radius+.18f);
    for (int i=0;i<=segments;i++) {
        const float angle=(.5f-(float)i/segments)*36.f*M_PI/180;
        vertices[i+1]=SCNVector3Make(radius*sinf(angle),0,radius*cosf(angle));
        if (i==segments) break;
        indices[3*i]=0;
        indices[3*i+1]=i+1;
        indices[3*i+2]=i+2;
    }
    return DeckMarker(vertices,segments+2,indices,segments,color,0);
}

static BOOL PointerInside(CGPoint at) { return at.x>=0 && at.x<=1 && at.y>=0 && at.y<=1; }

typedef NS_ENUM(int, TacticsOrder) { TacticsNoOrder, TacticsWalk, TacticsPulse };

@class BreachTacticsMode;
@interface BreachTacticsOverlay : SKScene <ScreenInput>
@property(nonatomic,weak) BreachTacticsMode *mode;
@property(nonatomic,strong) BreachSquadHUD *controls;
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
- (void)pointerClick:(CGPoint)at {
    // Both platforms queue a click after a stationary pointer-up.
    if (_consumeClick) return;
    CGPoint p=PointMultiply(at,self.size);
    NSString *action=[self.controls actionAt:p];
    if (action.length) [self.mode command:action];
    else if (!action) [self.mode boardClick:p];
}
- (BOOL)pointerDefersClickUntilRelease { return YES; }
- (void)pointerDown:(CGPoint)at {
    _pressAt=_dragAt=PointMultiply(at,self.size);
    _dragBoard=[self.controls actionAt:_pressAt]==nil;
    if (_dragBoard) [self.mode endPanWithMomentum:NO];
    _consumeClick=NO;
    _hold=_dragBoard ? [self.mode holdAt:_pressAt] : (BreachBoardHold){0};
    [self.controls pressAt:_pressAt];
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
    [self.controls endPress];
}
- (void)pointerCancel {
    _consumeClick=YES;
    [self.mode endPanWithMomentum:NO];
    [self clearPointer];
}
- (void)transformBoardAt:(CGPoint)at orbit:(CGFloat)radians zoom:(CGFloat)pinchLog {
    [self pointerCancel];
    CGPoint p=PointMultiply(at,self.size);
    if (![self.controls actionAt:p])
        [self.mode orbitBy:radians zoomBy:pinchLog about:p];
}
- (void)pointerMagnify:(CGFloat)delta at:(CGPoint)at { [self transformBoardAt:at orbit:0 zoom:delta]; }
- (void)pointerRotate:(CGFloat)delta at:(CGPoint)at { [self transformBoardAt:at orbit:delta zoom:0]; }
@end

typedef struct {
    BreachBullet flight;
    SCNNode *tracer;
    BreachImpact *impact;
    int target, damage;
    BOOL hit;
} BreachRound;

@implementation BreachTacticsMode {
#if TARGET_OS_OSX
    BOOL _reviewVolley, _reviewPressure, _reviewOverview;
    float _reviewPressureTime;
#endif
    NSArray<NSString *> *_missions;
    NSInteger _mission;
    NSUInteger _completed;
    BOOL _choosing, _offline;
    SceneKitRefresh *_refresh;
    BreachTacticsOverlay *_hud;
    BreachTactics _game;
    BreachTacticsMap _map;
    BreachBoardStorage _storage;
    BreachDepot *_depot;
    float _doorTime;
    BreachTacticsFog _fog;
    BreachDepotFog *_depotFog;
    SCNNode *_board,*_grid,*_objective,*_holdRing,*_holdFill;
    SCNNode *_arrivalSight,*_facingDial,*_facingAccent;
    SCNNode *_unitSight[BreachTacticsMaxUnits], *_selectionSight[BreachTacticsMaxUnits];
    simd_float3 _dialCenter;
    BreachTacticsFacing _previewFacing;
#if TARGET_OS_IOS
    UISelectionFeedbackGenerator *_selectionFeedback;
    UIImpactFeedbackGenerator *_orderFeedback, *_stepFeedback, *_arrivalFeedback, *_fireFeedback;
    UINotificationFeedbackGenerator *_hurtFeedback;
    float _stepPhase;
#endif
    SCNNode *_goalHint;
    int _goalIndex;
    SCNGeometry *_markGeometry;
    NSMutableSet<NSNumber *> *_litMarks;
    NSMutableDictionary<NSNumber *,SCNNode *> *_marks;
    BreachTacticsBadges *_apBadges;
    BreachActorShadow *_carriers[BreachTacticsMaxUnits];
    BreachRound _rounds[BreachBurstCount];
    int _inFlight;
    BreachEffectLight _pulseLight;
    float _impactTime, _pulseDuration;
    RefCamera _shownCamera;
    struct {
        BreachShotClock clock;
        int attacker, target, damage;
    } _shot;
    SCNMaterial *_pathMark,*_selection,*_targetMark;
    NSString *_armor[BreachTacticsMaxUnits];
    BreachActorArt *_soldiers[BreachTacticsMaxUnits];
    BreachInsectArt *_beetle;
    id<BreachActorView> _actors[BreachTacticsMaxUnits];
    simd_float3 _drawAt[BreachTacticsMaxUnits];
    float _yaw[BreachTacticsMaxUnits], _attackTime;
    BreachTacticsEnemyAction _enemyActions[BreachTacticsMaxUnits];
    int _enemyCount, _enemyIndex, _shownHP[BreachTacticsMaxUnits];
    int _selected,_target,_moving,_attacker,_cursor,_count;
    BreachTacticsCell _path[BreachTacticsMaxAP];
    TacticsOrder _order;
    BOOL _refreshHUD,_available,_pan,_centerOnMarine,_hasArrivalFacing;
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
    _refresh=refresh; _zoomDistanceScale=BreachZoomDefault;
    _target=_moving=_attacker=-1;
    _hud=[[BreachTacticsOverlay alloc] initWithSize:size];
    _hud.mode=self;
    _hud.controls=[BreachSquadHUD new];
    [_hud addChild:_hud.controls];
    _hud.scaleMode=SKSceneScaleModeResizeFill;
    _hud.backgroundColor=SKColor.clearColor;
    refresh.scene.background.contents=Tint(0x0b121a);
    NSArray<NSString *> *args=NSProcessInfo.processInfo.arguments;
    _offline=[args containsObject:@"--render-play"];
    BOOL study=[args containsObject:@"--breach-study"] || [args containsObject:@"--breach-pressure-review"] ||
        [args containsObject:@"--breach-pressure-overview"] || [args containsObject:@"--breach-volley"];
    if (study) {
        _depot=[[BreachDepot alloc] initWithColdReturnMap:&_map storage:&_storage];
    } else {
        _missions=BreachDepot.missionNames;
        NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
        _completed=_offline ? 0 : [defaults integerForKey:@"BreachCampaignCompleted"];
        _mission=_offline ? 1 : [defaults integerForKey:@"BreachCampaignMission"];
        NSUInteger index=[args indexOfObject:@"--breach-mission"];
        if (index!=NSNotFound && index+1<args.count) _mission=args[index+1].integerValue;
        if (_mission<1 || _mission>(NSInteger)_missions.count) _mission=1;
        if (_missions.count) _depot=[[BreachDepot alloc] initWithMission:_mission map:&_map storage:&_storage];
    }
    _available=_depot && BreachTacticsInit(&_game,&_map) && [self loadActors];
    if (!_available) {
        NSLog(@"SignalBreach: Could not load mission or its actors");
        _selected=-1;
        [self layout];
        return self;
    }
    refresh.cameraNode.camera.technique=[BreachActorShadow deckTechnique];
    refresh.worldScene.renderer=_depot;
    BOOL useFog=YES;
#if TARGET_OS_OSX
    // Review presets are only available to the offline gameplay renderer.
    NSUInteger volley=[args indexOfObject:@"--breach-volley"];
    _reviewOverview=_offline && ([args containsObject:@"--breach-pressure-overview"] ||
        [args containsObject:@"--breach-campaign-overview"]);
    useFog=!_reviewOverview;
    _reviewPressure=_offline && !_reviewOverview && [args containsObject:@"--breach-pressure-review"];
    _reviewVolley=_offline && !_reviewOverview && !_reviewPressure && volley!=NSNotFound && volley+1<args.count;
#endif
    if (useFog) _depotFog=[[BreachDepotFog alloc] initWithDepot:_depot map:&_map];
    else _hud.controls.hidden=YES;
    [self makeOverlay];
    [self reset];
    [self layout];
#if TARGET_OS_OSX
    if (_reviewVolley) _game.shotSeed=args[volley+1].intValue;
#endif
    return self;
}
// Every campaign mission shares the four squad rigs. Only the board and
// active actor instances change. Validate the candidate before discarding play.
- (BOOL)startMission:(NSInteger)number {
    if (number<1 || number>(NSInteger)_missions.count) return NO;
    BreachBoardStorage storage={0};
    BreachTacticsMap next;
    BreachTactics trial;
    BreachDepot *depot=[[BreachDepot alloc] initWithMission:number map:&next storage:&storage];
    if (!depot || !BreachTacticsInit(&trial,&next) || ![depot.escortArmor isEqual:_depot.escortArmor]) return NO;
    for (int i=0;i<_map.unitCount;i++) {
        [_carriers[i] removeFromParentNode];
        _carriers[i]=nil; _actors[i]=nil; _unitSight[i]=nil; _selectionSight[i]=nil;
    }
    for (SCNNode *marker in _marks.allValues) [marker removeFromParentNode];
    [_marks removeAllObjects];
    [_litMarks removeAllObjects];
    _storage=storage;
    _map=next;
    _map.tiles=_storage.tiles;
    _map.edgeMask=_storage.movement;
    _map.sightMask=_storage.sight;
    _map.doorEdges=_storage.doorEdges;
    _mission=number;
    _goalIndex=-1;
    _depot=depot;
    _refresh.worldScene.renderer=depot;
    _depotFog=[[BreachDepotFog alloc] initWithDepot:depot map:&_map];
    _orbitYaw=0; _zoomDistanceScale=BreachZoomDefault;
    [self reset];
    if (!_offline) [NSUserDefaults.standardUserDefaults setInteger:number forKey:@"BreachCampaignMission"];
    return YES;
}
- (BOOL)loadActors {
    _beetle=[[BreachInsectArt alloc] initWithURL:FSURL(@"models",@"Sentry",@"usdz") kind:BreachSentry];
    if (!_beetle) return NO;
    NSArray<NSString *> *escort=_depot.escortArmor;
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
        _armor[i]=slot;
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
    _apBadges=[BreachTacticsBadges new];
    _apBadges.castsShadow=NO;
    _apBadges.renderingOrder=3;
    [_grid addChildNode:_apBadges];
    _pathMark=Highlight(0x68dbe5);
    _selection=Highlight(0xf6d977); _targetMark=Highlight(0xf78375);
    SCNTorus *mark=[SCNTorus torusWithRingRadius:.53 pipeRadius:.025];
    mark.ringSegmentCount=40; mark.pipeSegmentCount=5;
    _markGeometry=mark;
    _arrivalSight=FacingPointer(mark,0x58f5e6);
    [_board addChildNode:_arrivalSight];
    _facingDial=[SCNNode node];
    for (int i=0;i<BreachFacingCount;i++) {
        SCNNode *key=DeckArc(.61f,.85f,0,32,0x112936,12);
        key.simdEulerAngles=(simd_float3){0,BreachFacingYaw(i),0};
        [key addChildNode:DeckArc(.72f,.79f,0,24,0x8fe6dc,13)];
        [_facingDial addChildNode:key];
    }
    _facingAccent=DeckArc(.61f,.85f,.15f,32,0xffc044,14);
    [_facingDial addChildNode:_facingAccent];
    [_board addChildNode:_facingDial];
    _holdRing=DeckArc(.915f,1.085f,0,360,0x405463,10);
    _holdFill=DeckArc(.95f,1.05f,0,360,0xb7fff1,11);
    [_holdRing addChildNode:_holdFill];
    [_board addChildNode:_holdRing];
    [self hideHold];

    SCNTorus *ring=[SCNTorus torusWithRingRadius:.40 pipeRadius:.065];
    ring.ringSegmentCount=32; ring.pipeSegmentCount=6;
    ring.firstMaterial=_selection;
    _objective=[SCNNode nodeWithGeometry:ring]; _objective.castsShadow=NO;
    [_board addChildNode:_objective];
    _goalHint=[SCNNode node];
    _goalHint.castsShadow=NO;
    _goalHint.renderingOrder=9;
    _goalIndex=-1;
    [_refresh.cameraNode addChildNode:_goalHint];
}
- (void)clearOrder {
    _order=TacticsNoOrder; _target=-1; _count=0; _hasArrivalFacing=NO;
    _refreshHUD=YES;
}
- (simd_float3)followPointForUnit:(int)unit {
    simd_float3 point=_drawAt[unit];
    if (!_game.units[unit].enemy) point.z=BreachCameraFollowZ(point.z,_centerOnMarine);
    return point;
}
- (void)selectUnit:(int)unit fromPortrait:(BOOL)fromPortrait {
    if (_selected!=unit) [self selectionFeedback];
    _selected=unit;
    [self endPanWithMomentum:NO];
    _pan=NO;
    [self clearOrder];
    // Let the follow update ease from the current view, even when retargeted mid-pan.
    _centerOnMarine=fromPortrait;
}
- (BOOL)visibleCell:(BreachTacticsCell)cell {
    return BreachTacticsVisibility(&_fog,&_map,cell)==BreachVisible;
}
- (BreachTacticsCell)drawnCell:(int)unit {
    simd_float3 p=_drawAt[unit];
    return BreachCellAtDeckPoint(&_map,p.x,p.z,(int)lroundf(p.y/BreachTacticsLevelMeters));
}
- (void)updateFog {
    if (!_depotFog) return;
    // Orders resolve before playback. Reveal only the steps and casualties already shown.
    BreachTactics shown=_game;
    for (int i=0;i<shown.unitCount;i++) {
        shown.units[i].cell=[self drawnCell:i];
        shown.units[i].hp=_shownHP[i];
    }
    BreachTacticsUpdateFog(&_fog,&shown);
    [_depotFog update:&_fog map:&_map];
    for (int i=0;i<shown.unitCount;i++) if (shown.units[i].enemy)
        _carriers[i].hidden=![self visibleCell:shown.units[i].cell];
}
#if TARGET_OS_OSX
- (BOOL)stagePressureReview:(simd_float3 *)focus yaw:(float *)yaw {
    if (!_map.doorEdgeCount) return NO;
    BreachTactics staged=_game;
    const BreachTacticsDoorEdge first=_map.doorEdges[0];
    const int corporal=_map.corporal;
    const simd_float3 start=BreachBoardCenter(&_map,staged.units[corporal].cell,0);
    const simd_float3 from=BreachBoardCenter(&_map,first.from,0), to=BreachBoardCenter(&_map,first.to,0);
    const BOOL fromNear=simd_distance_squared(start,from)<simd_distance_squared(start,to);
    const BreachTacticsCell near=fromNear ? first.from : first.to, far=fromNear ? first.to : first.from;
    const int dx=near.x-far.x, dz=near.z-far.z;
    int occupant=BreachTacticsUnitAt(&staged,near);
    if (occupant>=0 && occupant!=corporal) return NO;
    staged.units[corporal].cell=near;
    if (!BreachTacticsCanOpenDoor(&staged,corporal)) return NO;

    for (int i=0;i<staged.unitCount;i++) {
        if (i==corporal || staged.units[i].enemy) continue;
        BOOL placed=NO;
        for (int depth=1;depth<=3 && !placed;depth++) for (int e=0;e<_map.doorEdgeCount;e++) {
            const BreachTacticsDoorEdge edge=_map.doorEdges[e];
            const BreachTacticsCell end=fromNear ? edge.from : edge.to;
            const BreachTacticsCell cell={end.x+depth*dx,end.z+depth*dz,end.level};
            if (BreachTacticsTileAt(&_map,cell)!=BreachTacticsFloor || BreachTacticsUnitAt(&staged,cell)>=0 ||
                !BreachTacticsGameHasSight(&staged,near,cell)) continue;
            staged.units[i].cell=cell;
            placed=YES;
            break;
        }
        if (!placed) return NO;
    }

    _game=staged;
    const BreachTacticsDoorEdge last=_map.doorEdges[_map.doorEdgeCount-1];
    *focus=(from+to+BreachBoardCenter(&_map,last.from,0)+BreachBoardCenter(&_map,last.to,0))*.25f;
    // Keep the near-side cover in frame before the fog beyond the door lifts.
    *focus+=(simd_float3){.4f,0,2.4f};
    *yaw=atan2f(-dx,-dz);
    return YES;
}
#endif
- (void)reset {
    BreachTacticsInit(&_game,&_map);
    float marineYaw=M_PI;
#if TARGET_OS_OSX
    simd_float3 reviewFocus={0};
    if (_reviewPressure) _reviewPressure=[self stagePressureReview:&reviewFocus yaw:&marineYaw];
    _reviewPressureTime=0;
#endif
    _doorTime=0;
    [_depot setDoorTravel:0];
    _game.shotSeed=arc4random();
    _moving=_attacker=-1; _cursor=_enemyCount=_enemyIndex=0; _attackTime=0;
    for (int i=0;i<BreachBurstCount;i++) {
        [_rounds[i].tracer removeFromParentNode];
        [_rounds[i].impact removeFromParentNode];
        _rounds[i]=(BreachRound){0};
    }
    _inFlight=0; _impactTime=0;
    _shot.clock=(BreachShotClock){0};
    [self clearOrder];
    _selected=_map.corporal; _notice=nil;
    for (int i=0;i<_game.unitCount;i++) {
        [_carriers[i] removeFromParentNode];
        BreachTacticsUnit u=_game.units[i];
        _actors[i]=u.enemy ? [[BreachBeetle alloc] initWithArt:_beetle radius:.64f]
          : [[BreachActor alloc] initWithArt:_soldiers[i] height:1.82 color:0x9fe5dc soldier:YES];
        BreachActor *marine=u.enemy ? nil : (BreachActor *)_actors[i];
        if (marine) {
            marine.groundRing.geometry.firstMaterial=_selection;
            marine.groundRing.opacity=1;
            SCNTorus *ring=(SCNTorus *)marine.groundRing.geometry;
            _selectionSight[i]=FacingPointer(ring,0xffc044);
            [marine.groundRing addChildNode:_selectionSight[i]];
        }
        _carriers[i]=[[BreachActorShadow alloc] initWithActor:_actors[i].node
                                                   excluding:marine.groundRing];
        // Add after shadow construction so markers never cast silhouettes.
        // Enemy rigs are scaled by their radius, while markers use metres.
        SCNNode *root=_actors[i].node;
        SCNNode *arc=DeckArc(.50f,.60f,.10f,44,u.enemy?0xf0807b:0xc4dce4,0);
        arc.simdScale=1.f/root.simdScale;
        arc.simdPosition=(simd_float3){0,.035f/root.simdScale.y,0};
        [root addChildNode:arc];
        _unitSight[i]=arc;
        [_refresh.localWorld addChildNode:_carriers[i]];
        _drawAt[i]=BreachBoardCenter(&_map,u.cell,0);
        [_carriers[i] setDeckHeight:_drawAt[i].y];
        _yaw[i]=u.enemy?0:marineYaw; _shownHP[i]=u.hp;
        [_actors[i] poseX:_drawAt[i].x z:_drawAt[i].z angle:_yaw[i] moving:NO attack:NO dt:0];
    }
    _fog=(BreachTacticsFog){0};
    [self updateFog];
    _centerOnMarine=NO;
    _focus=[self followPointForUnit:_selected];
#if TARGET_OS_OSX
    if (_reviewPressure) {
        _focus=reviewFocus;
        _zoomDistanceScale=1.13f;
        // Look past the suspended charging bus to the squad at the threshold.
        _orbitYaw=.68f;
    }
#endif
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
- (void)highlight {
    [_depot updateSector:_game.destinationIndex];
    [self updateObjective];
    for (NSNumber *key in _litMarks) _marks[key].hidden=YES;
    [_litMarks removeAllObjects];
    _apBadges.hidden=YES;
    const BOOL showUnits=_game.status==BreachTacticsPlaying && _shot.clock.phase==BreachShotIdle;
    for (int i=0;i<_game.unitCount;i++) {
        _unitSight[i].hidden=!showUnits || i==_selected || _shownHP[i]<=0;
        if (!_game.units[i].enemy) {
            BreachActor *marine=(BreachActor *)_actors[i];
            marine.groundRing.hidden=!showUnits || i!=_selected || _shownHP[i]<=0;
            _selectionSight[i].hidden=i==_moving;
        }
    }
    if (!_available || !_depotFog || _selected<0 || !showUnits || [self busy]) return;
    [_apBadges showMoves:&_game unit:_selected fog:&_fog];
    _apBadges.hidden=NO;
    if (_order==TacticsWalk) for (int i=0;i<_count;i++) [self mark:_path[i] material:_pathMark];
    if (_order==TacticsPulse && _target>=0) [self mark:_game.units[_target].cell material:_targetMark];
}
- (BOOL)busy {
    return _doorTime>0 || _moving>=0 || _enemyIndex<_enemyCount || _attackTime>0 ||
           _inFlight || _shot.clock.phase!=BreachShotIdle;
}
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
    const simd_quatf orbit=simd_quaternion(_orbitYaw,(simd_float3){0,1,0});
    simd_float3 viewBack={.13,1,.62};
#if TARGET_OS_OSX
    if (_reviewPressure) viewBack=(simd_float3){.12,1,.94};
    if (_reviewOverview) viewBack=(simd_float3){0,1,.32};
#endif
    simd_float3 back=simd_normalize(simd_act(orbit,viewBack));
    simd_float3 right=simd_normalize(simd_cross((simd_float3){0,1,0},back)), up=simd_cross(back,right);
    const float fov=38;
    const float focal=.5f*size.height/tanf(fov*M_PI/360);
    // At scale 1, the portrait viewport spans at least five cell widths.
    const float horizontalSpan=MAX(1,size.width);
    float distance=MAX(20, focal*(5*BreachTacticsCellMeters)/horizontalSpan)*_zoomDistanceScale;
    simd_float3 focus=_focus;
#if TARGET_OS_OSX
    if (_reviewOverview) {
        // Frame the entry ramp, all three crossings and the first checkpoint at 1:1.
        focus=(simd_float3){0,0,_mission ? 0 : -.6};
        distance=_mission ? 1.64f*BreachTacticsCellMeters*MAX(_map.width*size.height/size.width,_map.height) : 48;
    }
#endif
    const float metresPerPoint=distance/focal;
    if (scale) *scale=metresPerPoint;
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
    [_apBadges faceRight:_cameraRight up:_cameraUp diameter:clampf(_metresPerPoint*16,.14f,.54f)];
    [self updateObjective];
}
- (void)updateObjective {
    if (!_available || _shownCamera.fov<=0) return;
    BOOL over=_game.status!=BreachTacticsPlaying || _shot.clock.phase!=BreachShotIdle;
    _objective.hidden=over;
    _goalHint.hidden=over;
    if (over) return;
    BreachTacticsCell target=BreachTacticsDestination(&_game);
    _objective.simdPosition=BreachBoardCenter(&_map,target,.071);
    CGRect body=(CGRect){.size=_hud.size};
    if (CGRectIsEmpty(body)) { _goalHint.hidden=YES; return; }
    CGPoint point;
    if (![_refresh projectPoint:BreachBoardCenter(&_map,target,.37) to:&point]) {
        _goalHint.hidden=YES;
        return;
    }
    CGRect safe=CGRectInset(body,54,23);
    if (!CGRectContainsPoint(safe,point)) { _goalHint.hidden=YES; return; }
    if (_goalIndex!=_game.destinationIndex) {
        _goalIndex=_game.destinationIndex;
        NSString *text=L10nFormat(@"tactics.destination",_goalIndex+1,_map.destinationCount);
        _goalHint.geometry=BreachTacticsGoalLabel(text);
    }
    // Place the objective label one metre in front of this frame's camera.
    CGSize size=_hud.size;
    float scale=2*tanf(_shownCamera.fov*M_PI/360)/size.height;
    float x=clampf(point.x,CGRectGetMinX(safe),CGRectGetMaxX(safe))-.5f*size.width;
    float y=clampf(point.y+12,CGRectGetMinY(safe),CGRectGetMaxY(safe))-.5f*size.height;
    _goalHint.simdScale=(simd_float3){scale,scale,scale};
    _goalHint.simdPosition=(simd_float3){x*scale,y*scale,-1};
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
    if (_enemyIndex<_enemyCount) {
        // Orbit the action without switching back to manual panning.
        [self placeCamera];
        return;
    }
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
    BOOL won=over && _game.status==BreachTacticsWon;
    if (won && _mission && !(_completed & (1u<<(_mission-1)))) {
        _completed|=1u<<(_mission-1);
        if (!_offline) [NSUserDefaults.standardUserDefaults setInteger:_completed forKey:@"BreachCampaignCompleted"];
    }
    BOOL cleared=won && _mission && (_completed & ((1u<<_missions.count)-1))==((1u<<_missions.count)-1);
    NSString *status = cleared ? L10n(@"tactics.complete") : !_available ? L10n(@"tactics.missing") : over && _game.status==BreachTacticsWon ? L10n(@"tactics.won") :
                        over && _game.status==BreachTacticsLost ? L10n(@"tactics.lost") :
        _notice ?: (_selected<0 ? L10n(@"tactics.select") :
        _selected==_map.corporal ?
        L10nFormat(@"tactics.corporal",_game.units[_selected].ap) :
        L10nFormat(@"tactics.readout",_selected+1,_game.units[_selected].ap));
    if (_enemyIndex<_enemyCount) status=L10n(@"tactics.hostile");
    int damage=_available && _target>=0 ? BreachTacticsAttackDamage(&_game,_selected,_target) : 0;
    int chance=damage ? BreachTacticsHitChance(_game.units[_selected].cell,_game.units[_target].cell) : 0;
    BOOL open=_order==TacticsNoOrder && !busy && BreachTacticsCanOpenDoor(&_game,_selected);
    NSString *action=open ? L10nFormat(@"tactics.open",BreachTacticsDoorCost) :
        L10nFormat(@"tactics.pulse",BreachTacticsAttackCost,chance,damage);
    ScreenInsets insets={};
#if TARGET_OS_IOS || TARGET_OS_TV
    insets=_lastInsets;
#endif
    NSString *turn=_available && !over ? L10nFormat(@"tactics.turn",_game.turn,
        MIN(_game.destinationIndex+1,_map.destinationCount),_map.destinationCount) : @"";
    [_hud.controls layout:_hud.size insets:insets values:@{@"status":status,@"turn":turn,@"action":action,
        @"missions":_missions ?: @[], @"mission":@(_mission), @"completed":@(_completed),
        @"briefing":_depot.briefing ?: @"", @"choosing":@(_choosing),
        @"next":@(won && _mission && _mission<(NSInteger)_missions.count),
        @"showOrder":@(!over&&(_order==TacticsPulse || open)),@"playing":@(_available&&!over),@"finished":@(over),@"ready":@(!busy)}
        game:&_game health:_shownHP selected:_selected armor:_armor];
}
- (BOOL)cellAt:(CGPoint)p into:(BreachTacticsCell *)cell {
    // Intersect each deck once, from the highest down. Empty space on
    // an upper floor still lets the pointer reach the floor underneath.
    for (int level=_map.levels-1;level>=0;level--) {
        simd_float3 hit;
        if (!DeckPointAt(_shownCamera,_hud.size,p,level*BreachTacticsLevelMeters,&hit)) continue;
        BreachTacticsCell candidate=BreachCellAtDeckPoint(&_map,hit.x,hit.z,level);
        if (BreachTacticsTileAt(&_map,candidate)==BreachTacticsVoid) continue;
        *cell=candidate;
        return YES;
    }
    return NO;
}
- (BOOL)pointedCellAt:(CGPoint)p into:(BreachTacticsCell *)cell {
    int tapped=-1;
    CGFloat distance=15;
    for (int i=0;i<_game.unitCount;i++) if (_game.units[i].hp>0 && !_carriers[i].hidden) {
        CGPoint center;
        simd_float3 focus=_game.units[i].enemy ? [self aimPoint:i] : _drawAt[i]+(simd_float3){0,1.08f,0};
        if (![_refresh projectPoint:focus to:&center]) continue;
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
- (void)updateArrival {
    _arrivalSight.hidden=YES;
    if (_game.status!=BreachTacticsPlaying || _shot.clock.phase!=BreachShotIdle ||
        _selected<0 || !_game.units[_selected].hp || !_facingDial.hidden) return;
    if (_moving>=0 || _count<=0 || _order!=TacticsWalk) return;
    simd_float3 dest=BreachBoardCenter(&_map,_path[_count-1],0);
    if (simd_distance(dest,_drawAt[_selected])<.9f) return;
    BreachTacticsFacing facing=BreachRouteFacing(_game.units[_selected].cell,_path,_count);
    float yaw=facing==BreachFacingNone ? _yaw[_selected] : BreachFacingYaw(facing);
    _arrivalSight.simdPosition=dest+(simd_float3){0,.055f,0};
    _arrivalSight.simdEulerAngles=(simd_float3){0,yaw,0};
    _arrivalSight.hidden=NO;
}
- (BOOL)showHold:(BreachBoardHold)hold at:(CGPoint)p {
    if ([self busy] || hold.unit!=_selected || _game.status!=BreachTacticsPlaying) return NO;
    // Unproject the finger and the far rim onto the same deck. The short
    // axis of the tilted ring must clear the finger even at minimum zoom.
    float plane=hold.cell.level*BreachTacticsLevelMeters+.081f;
    simd_float3 center,rim;
    if (hold.phase==BreachHoldReady && hold.target<0) {
        _holdRing.hidden=YES;
        // Keep the dial on the deck and inset it at the viewport edges.
        CGRect safe=CGRectInset((CGRect){.size=_hud.size},81,81);
        CGPoint anchor=CGRectIsEmpty(safe) ? p :
            CGPointMake(clampf(p.x,CGRectGetMinX(safe),CGRectGetMaxX(safe)),
                        clampf(p.y,CGRectGetMinY(safe),CGRectGetMaxY(safe)));
        if (!DeckPointAt(_shownCamera,_hud.size,anchor,plane,&_dialCenter) ||
            !DeckPointAt(_shownCamera,_hud.size,PointAdd(anchor,CGPointMake(79,0)),plane,&rim)) return NO;
        float radius=simd_distance(_dialCenter,rim);
        _facingDial.simdPosition=_dialCenter;
        _facingDial.simdScale=simd_make_float3(radius,radius,radius);
        BreachTacticsFacing facing=_previewFacing==BreachFacingNone ? hold.arrival : _previewFacing;
        if (facing==BreachFacingNone) facing=BreachFacingForYaw(_yaw[hold.unit]);
        _facingAccent.simdEulerAngles=(simd_float3){0,BreachFacingYaw(facing),0};
        _facingDial.hidden=NO;
        return YES;
    }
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
- (void)hideHold {
    _holdRing.hidden=_facingDial.hidden=YES;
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
    int i=[self visibleCell:dest] ? BreachTacticsUnitAt(&_game,dest) : -1;
    if (i>=0 && !_game.units[i].enemy) {
        [self selectUnit:i fromPortrait:NO];
    } else if (i>=0 && _order==TacticsPulse && i==_target) {
        [self command:@"execute"]; return;
    } else if (i>=0 && BreachTacticsCanAttack(&_game,_selected,i)) {
        [self clearOrder]; _order=TacticsPulse; _target=i;
    } else {
        [self clearOrder];
        int steps=i<0 ? BreachTacticsPath(&_game,_selected,dest,_path) : -1;
        if (steps>0) { _count=steps; _order=TacticsWalk; }
        else if (_selected<0) _notice=L10n(@"tactics.select");
        else if (i<0) _notice=L10n(@"tactics.unreachable");
        else if (_game.units[_selected].ap<BreachTacticsAttackCost)
            _notice=L10nFormat(@"tactics.fire_cost",BreachTacticsAttackCost);
        else _notice=L10n(@"tactics.blocked");
    }
    [self highlight]; [self updateHUD];
}
// MARK: - Shot playback

- (simd_float3)aimPoint:(int)unit {
    if (_game.units[unit].enemy) {
        SCNNode *body=((BreachMonster *)_actors[unit]).body;
        return [_board simdConvertPosition:(simd_float3){0,0,0} fromNode:body];
    }
    return _drawAt[unit]+(simd_float3){0,1.16f,0};
}
- (void)fireFrom:(int)attacker to:(int)target damage:(int)damage round:(int)index {
    const BOOL enemy=_game.units[attacker].enemy;
    BreachRound *round=&_rounds[index];
    round->target=target;
    round->hit=damage>0;
    // The burst is one attack. Show sparks on each hit and resolve HP on the last.
    round->damage=enemy || index==BreachBurstCount-1 ? damage : 0;
    SCNNode *muzzle=enemy ? nil : ((BreachActor *)_actors[attacker]).muzzle;
    simd_float3 origin=muzzle ? [_board simdConvertPosition:(simd_float3){0,0,0} fromNode:muzzle] :
                               [self aimPoint:attacker];
    const float miss=damage ? 0 : ((_game.shotSeed & 0x10000) ? .9f : -.9f);
    simd_float3 aim=[self aimPoint:target];
    // A wide round should clear the target and continue into the scenery.
    if (miss) aim.y=fmaxf(aim.y,_drawAt[target].y+.93f);
    BreachBullet bullet=BreachBulletLaunch(origin,aim,miss);
    if (miss) {
        simd_float3 end=origin+bullet.travel;
        SCNHitTestResult *contact=[_depot.node hitTestWithSegmentFromPoint:SCNVector3FromFloat3(origin)
            toPoint:SCNVector3FromFloat3(end) options:@{SCNHitTestBackFaceCullingKey:@NO,
            SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest)}].firstObject;
        if (contact) {
            simd_float3 p=[_board simdConvertPosition:SCNVector3ToFloat3(contact.worldCoordinates) fromNode:nil];
            simd_float3 n=[_board simdConvertVector:SCNVector3ToFloat3(contact.worldNormal) fromNode:nil];
            if (simd_dot(n,bullet.travel)>0) n=-n;
            if (simd_distance_squared(origin,p)>.0001f && simd_length_squared(n)>.0001f)
                BreachBulletWallImpact(&bullet,p,simd_normalize(n));
        }
    }
    round->flight=bullet;
    ++_inFlight;

    const uint32_t color=enemy ? 0x99ec35 : 0x78e4ff;
    SCNCapsule *capsule=[SCNCapsule capsuleWithCapRadius:enemy?.105f:.055f height:enemy?.24f:.20f];
    capsule.radialSegmentCount=8;
    capsule.firstMaterial=Highlight(enemy ? 0xedff86 : 0xe4faff);
    round->tracer=[SCNNode nodeWithGeometry:capsule];
    round->tracer.castsShadow=NO;
    round->tracer.simdPosition=origin;
    round->tracer.simdOrientation=simd_quaternion((simd_float3){0,1,0},simd_normalize(bullet.travel));
    const float length=fminf(enemy?.48f:.95f,simd_length(bullet.travel)*.18f);
    SCNCone *tail=[SCNCone coneWithTopRadius:enemy?.085f:.048f bottomRadius:0 height:length];
    tail.radialSegmentCount=8;
    tail.firstMaterial=Highlight(color);
    SCNNode *streak=[SCNNode nodeWithGeometry:tail];
    streak.castsShadow=NO;
    streak.simdPosition=(simd_float3){0,-.5f*length-.05f,0};
    [round->tracer addChildNode:streak];
    [_board addChildNode:round->tracer];
    _impactTime=0;
    _pulseLight=(BreachEffectLight){.position=origin,.color=BreachLightRGB(color),.radius=3.2f,.energy=1.5f};
}
- (void)showHitOn:(int)unit health:(int)health {
    if (health >= _shownHP[unit]) return;
    _shownHP[unit]=health;
    if (health<=0) _unitSight[unit].hidden=YES;
    if (health<=0 && !_game.units[unit].enemy) [self updateFog];
#if TARGET_OS_IOS
    if (!_game.units[unit].enemy) [_hurtFeedback notificationOccurred:UINotificationFeedbackTypeError];
#endif
    [_actors[unit] reactToHit:health==0];
    _refreshHUD=YES;
}
- (void)advanceRound:(BreachRound *)round dt:(float)dt {
    if (round->impact && ![round->impact advance:dt]) {
        [round->impact removeFromParentNode];
        round->impact=nil;
    }
    if (!round->tracer) return;
    BreachBullet *bullet=&round->flight;
    simd_float3 position;
    const bool arrived=BreachBulletAdvance(bullet,dt,&position);
    round->tracer.simdPosition=position;
    _pulseLight.position=position;
    if (!arrived) return;
    [round->tracer removeFromParentNode]; round->tracer=nil;
    --_inFlight;
    if (!round->hit && !bullet->wallImpact) return;
    const int target=round->target;
    if (round->damage) [self showHitOn:target health:MAX(0,_shownHP[target]-round->damage)];
    BOOL explosion=round->damage && _game.units[target].enemy && !_shownHP[target];
    simd_float3 normal=bullet->wallImpact ? bullet->wallNormal : -simd_normalize(bullet->travel);
    // Keep sparks on the incoming side of the armor and clear of the wall.
    position+=normal*(bullet->wallImpact?.035f:explosion?0.f:.28f);
    [round->impact removeFromParentNode];
    round->impact=[[BreachImpact alloc] initWithNormal:normal explosion:explosion];
    round->impact.simdPosition=position;
    [_board addChildNode:round->impact];
    // Keep the shared light on the newest tracer until the burst lands.
    if (_inFlight) return;
    _pulseLight=(BreachEffectLight){.position=position+normal*.09f,
        .color=BreachLightRGB(explosion ? 0xaceb48 : 0xffc475),
        .radius=explosion ? 5.f : 2.4f,.energy=explosion ? 5.f : 2.f};
    _impactTime=_pulseDuration=explosion?.62f:.24f;
}
- (void)beginShotOn:(int)target {
    BreachActor *marine=(BreachActor *)_actors[_selected];
    _shot.clock=(BreachShotClock){.phase=BreachShotAim,.hold=MAX(.58f,(float)marine.shotDuration+.23f)};
    _shot.attacker=_selected; _shot.target=target;
#if TARGET_OS_IOS
    [_fireFeedback prepare];
#endif
    const simd_float3 d=_drawAt[target]-_drawAt[_shot.attacker];
    _yaw[_shot.attacker]=atan2f(d.x,d.z);
}
- (void)advanceShot:(float)dt {
    if (!BreachShotAdvance(&_shot.clock,dt)) return;
    const int attacker=_shot.attacker,target=_shot.target;
    const int index=_shot.clock.fired-1;
    if (index==0) {
        if (!BreachTacticsAttack(&_game,attacker,target)) {
            _shot.clock=(BreachShotClock){0};
            return;
        }
        _shot.damage=_shownHP[target]-_game.units[target].hp;
        BreachActor *marine=(BreachActor *)_actors[attacker];
        _attacker=attacker; _attackTime=(float)marine.shotDuration;
        [marine poseX:_drawAt[attacker].x z:_drawAt[attacker].z angle:_yaw[attacker] moving:NO attack:YES dt:0];
        _refreshHUD=YES;
    }
    [self fireFrom:attacker to:target damage:_shot.damage round:index];
#if TARGET_OS_IOS
    [_fireFeedback impactOccurred];
    if (index<BreachBurstCount-1) [_fireFeedback prepare];
#endif
    if (index==BreachBurstCount-1) {
        const float aftermath=_shot.damage && !_game.units[target].hp ? .90f : 0.f;
        _shot.clock.hold=fmaxf(_shot.clock.hold,_rounds[index].flight.duration+aftermath);
    }
}
static const float DoorDuration=.54f;

- (void)command:(NSString *)action {
    if (!_available || [self busy]) return;
    _notice=nil;
    if (_mission && [action isEqualToString:@"missions"]) {
        _choosing=!_choosing;
        [self endPanWithMomentum:NO];
        _refreshHUD=YES;
        [self updateHUD];
        return;
    }
    BOOL next=[action isEqualToString:@"next"] && _game.status==BreachTacticsWon;
    if (_mission && (next || (_choosing && [action hasPrefix:@"mission-"]))) {
        NSInteger number=next ? _mission+1 : [action substringFromIndex:8].integerValue;
        _choosing=NO;
        if (![self startMission:number]) _notice=L10n(@"tactics.missing");
        _refreshHUD=YES;
        [self updateHUD];
        return;
    }
    if (_choosing) return;
    if ([action hasPrefix:@"unit-"] && _game.status==BreachTacticsPlaying) {
        int i=[action substringFromIndex:5].intValue;
        if (i>=0 && i<_game.unitCount && !_game.units[i].enemy && _game.units[i].hp>0) {
            [self selectUnit:i fromPortrait:YES];
            [self highlight]; [self updateHUD];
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
        _pan=NO;
        if (_game.status==BreachTacticsLost) {
            _selected=_map.corporal;
        } else if (_selected<0 || _game.units[_selected].hp<=0) {
            _selected=-1;
            for (int i=0;i<_game.unitCount;i++) if (!_game.units[i].enemy && _game.units[i].hp>0) { _selected=i; break; }
        }
    } else if ([action isEqualToString:@"execute"]) {
        [self endPanWithMomentum:NO];
        if (_order==TacticsNoOrder && BreachTacticsCanOpenDoor(&_game,_selected)) {
            [self orderFeedback];
            _doorTime=DoorDuration;
        } else if (_order==TacticsPulse && _target>=0 && BreachTacticsCanAttack(&_game,_selected,_target)) {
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
    if (!_available || _choosing) return;
#if TARGET_OS_OSX
    if (_reviewPressure && _reviewPressureTime<1.5f) {
        _reviewPressureTime+=dt;
        if (_reviewPressureTime>=1.5f) [self command:@"execute"];
    }
    if (_reviewVolley && ![self busy]) {
        _reviewVolley=NO;
        for (int i=0;i<_game.unitCount;i++) if (BreachTacticsCanAttack(&_game,_selected,i)) {
            [self previewCell:_game.units[i].cell];
            [self command:@"execute"];
            _reviewVolley=YES;
            break;
        }
    }
#endif
    if (actions&InputActionSpace) {
        if (_order==TacticsNoOrder) [self command:@"end"];
        else if (_order==TacticsPulse) [self command:@"execute"];
    }
    BOOL wasBusy=[self busy];
    if (_doorTime>0) {
        _doorTime=fmaxf(0,_doorTime-dt);
        float t=1-_doorTime/DoorDuration;
        [_depot setDoorTravel:t*t*(3-2*t)];
        // Keep the passage sealed to both movement and fire until the leaves clear it.
        if (_doorTime==0) {
            if (!BreachTacticsOpenDoor(&_game,_selected)) [_depot setDoorTravel:0];
            [self updateFog];
        }
    }
    _attackTime=fmaxf(0,_attackTime-dt);
    _impactTime=fmaxf(0,_impactTime-dt);
    for (int i=0;i<BreachBurstCount;i++) [self advanceRound:&_rounds[i] dt:dt];
    if (_attackTime==0) _attacker=-1;
    BreachTacticsEnemyAction *enemy=_enemyIndex<_enemyCount ? &_enemyActions[_enemyIndex] : NULL;
    const BOOL visible=enemy && [self visibleCell:[self drawnCell:enemy->unit]];
    const BreachCameraFollow follow=BreachCameraSubject(_selected,enemy,visible,
        visible ? simd_distance(_focus,_drawAt[enemy->unit]) : 0);
    for (int i=0;i<_game.unitCount;i++) {
        BOOL alive=_shownHP[i]>0, moving=NO;
        const BOOL playerRoute = i==_moving;
        const BOOL enemyRoute = enemy && enemy->unit==i;
        const int steps = playerRoute ? _count : enemyRoute ? enemy->pathCount : 0;
        float remaining = enemyRoute && follow.wait ? 0 : dt;
#if TARGET_OS_IOS
        float walkingSeconds=0;
#endif
        // Spend the whole frame along the route, including the remainder after a corner.
        // Each segment still ends exactly at the resolved cell center.
        while (_cursor<steps && remaining>0) {
            BreachTacticsCell cell = playerRoute ? _path[_cursor] : enemy->path[_cursor];
            simd_float3 target = BreachBoardCenter(&_map,cell,0);
            // Unobserved travel should not hold the player on an empty board.
            if (enemyRoute && ![self visibleCell:[self drawnCell:i]] && ![self visibleCell:cell]) {
                _drawAt[i]=target;
                ++_cursor;
                continue;
            }
            simd_float3 vector = target-_drawAt[i];
            BOOL lifting = fabsf(vector.y)>.001f;
            // Match the unscaled Mixamo run stride; insects retain their own pace.
            const float pace = lifting ? 4.6f : playerRoute ? 4.42f : 5.7f;
            LocomotionStep step = LocomotionAdvanceWaypoint(&_drawAt[i], target, pace, .001f, &remaining);
            if (step.seconds>0) {
                if (!lifting) _yaw[i]=atan2f(vector.x,vector.z);
#if TARGET_OS_IOS
                if (playerRoute && !lifting) walkingSeconds+=step.seconds;
#endif
                moving = !lifting;
            }
            if (!step.arrived) break;
            ++_cursor;
            if (playerRoute) [self updateFog];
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
        if (enemyRoute) {
            _carriers[i].hidden=![self visibleCell:[self drawnCell:i]];
            _unitSight[i].hidden=!alive || _cursor<steps || _game.status!=BreachTacticsPlaying;
        }
        if (_carriers[i].simdPosition.y!=_drawAt[i].y) [_carriers[i] setDeckHeight:_drawAt[i].y];
        id<BreachActorView> actor=_actors[i];
        BOOL falling=actor.keepsFallPose;
        actor.node.hidden=!alive && !falling;
        if (alive || falling) [actor poseX:_drawAt[i].x z:_drawAt[i].z angle:_yaw[i]
                              moving:moving attack:i==_attacker dt:dt];
    }
    if (enemy && !follow.wait && _attackTime==0 && !_inFlight) {
        if (_cursor>=enemy->pathCount) {
            if (enemy->target>=0) {
                _attacker=enemy->unit; _attackTime=.31;
                simd_float3 d=_drawAt[enemy->target]-_drawAt[enemy->unit];
                _yaw[enemy->unit]=atan2f(d.x,d.z);
                [self fireFrom:enemy->unit to:enemy->target damage:enemy->damage round:0];
                enemy->target=-1;
            } else { ++_enemyIndex; _cursor=0; _refreshHUD=YES; }
        }
    }
    if (_shot.clock.phase!=BreachShotIdle) [self advanceShot:dt];
    else if (_pan) [self advanceMapPan:dt];
    else if (follow.unit>=0 && (!enemy || !_carriers[follow.unit].hidden)) {
        simd_float3 delta=[self followPointForUnit:follow.unit]-_focus;
#if TARGET_OS_OSX
        if (_reviewPressure) delta=(simd_float3){0};
#endif
        float blend=BreachCameraFollowBlend(dt);
        if (blend>0 && simd_length_squared(delta)>1e-6f) {
            _focus+=delta*blend;
            [self placeCamera];
        }
    }
    BreachEffectLight pulse=_pulseLight;
    float envelope=_inFlight ? 1 : (_impactTime>0 ? _impactTime/_pulseDuration : 0);
    pulse.energy*=envelope*envelope;
    [_depot updateEffectLight:pulse
                        camera:_shownCamera.origin orientation:_shownCamera.orientation];
    [_hud advanceHold:dt];
    [self updateArrival];
    if (wasBusy && ![self busy]) { _refreshHUD=YES; [self highlight]; }
    [self updateHUD];
}
- (void)applicationResignedActive { [_hud pointerCancel]; }
@end
