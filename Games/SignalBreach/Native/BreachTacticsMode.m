#import "App.h"
#import "Render.h"
#import "Common.h"
#import "UI.h"
#import "BreachActors.h"
#import "BreachDepot.h"
#import "BreachFlyingInsect.h"
#import "../Game/BreachTactics.h"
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
static BOOL SameCell(BreachTacticsCell a,BreachTacticsCell b) { return a.x==b.x && a.z==b.z && a.level==b.level; }
static CGPoint Pixels(CGPoint at,CGSize size) { return CGPointMake(at.x*size.width,at.y*size.height); }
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
@end

@interface BreachTacticsMode : NSObject <LocalGameMode>
@property(nonatomic,readonly) SKScene<ScreenInput> *overlay;
- (void)boardClick:(CGPoint)p;
- (void)panBy:(CGPoint)delta;
- (void)command:(NSString *)action;
@end

@implementation BreachTacticsOverlay { CGPoint _dragAt; BOOL _dragBoard; }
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
    CGPoint p=Pixels(at,self.size);
    if (!self.toolbar) [self.mode boardClick:p];
    else if (![self.toolbar activateAt:p] && CGRectContainsPoint(self.toolbar.body,p))
        [self.mode boardClick:p];
}
- (void)pointerDown:(CGPoint)at {
    _dragAt=Pixels(at,self.size);
    _dragBoard=self.toolbar && CGRectContainsPoint(self.toolbar.body,_dragAt);
    [self.toolbar beginAt:_dragAt];
}
- (void)pointerDrag:(CGPoint)at {
    if (!_dragBoard) return;
    CGPoint p=Pixels(at,self.size);
    [self.mode panBy:CGPointMake(p.x-_dragAt.x,p.y-_dragAt.y)];
    _dragAt=p;
}
- (void)pointerUp:(CGPoint)at { _dragBoard=NO; [self.toolbar endPress]; }
- (void)pointerCancel { _dragBoard=NO; [self.toolbar endPress]; }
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
    SCNNode *_board,*_grid,*_objective;
    SKLabelNode *_goalHint;
    SCNGeometry *_markGeometry;
    NSMutableSet<NSNumber *> *_litMarks;
    NSMutableDictionary<NSNumber *,SCNNode *> *_marks;
    SCNNode *_carriers[BreachTacticsMaxUnits];
    SCNNode *_beacons[BreachTacticsMaxUnits];
    SCNNode *_flash;
    SCNMaterial *_range,*_pathMark,*_selection,*_targetMark,*_red;
    BreachActorArt *_soldier;
    BreachInsectArt *_robot;
    id<BreachActorView> _actors[BreachTacticsMaxUnits];
    simd_float3 _drawAt[BreachTacticsMaxUnits];
    float _yaw[BreachTacticsMaxUnits], _attackTime;
    BreachTacticsEnemyAction _enemyActions[BreachTacticsMaxUnits];
    int _enemyCount, _enemyIndex, _shownHP[BreachTacticsMaxUnits];
    int _selected,_target,_moving,_attacker,_cursor,_count;
    BreachTacticsCell _path[BreachTacticsMaxAP];
    TacticsOrder _order;
    BOOL _refreshHUD,_available,_pan;
    simd_float3 _focus,_cameraRight,_cameraUp;
    float _metresPerPoint;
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
    _refresh=refresh;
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
    _soldier=[[BreachActorArt alloc] initWithName:@"tactics-soldier"];
    if (!_soldier.ready) _soldier=[[BreachActorArt alloc] initWithName:@"soldier"];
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
            if (demo) [self command:@"execute"];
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
    return YES;
}
- (void)makeOverlay {
    _board=[SCNNode node];
    _grid=[SCNNode node];
    [_board addChildNode:_grid];
    [_refresh.localWorld addChildNode:_board];
    _marks=[NSMutableDictionary dictionary];
    _litMarks=[NSMutableSet set];
    _range=Highlight(0x398ea8); _pathMark=Highlight(0x68dbe5);
    _selection=Highlight(0xf6d977); _targetMark=Highlight(0xf78375); _red=Highlight(0xec8073);
    // A flat four-strip outline, with no solid floor or replacement surfaces.
    float h=BreachTacticsCellMeters*.43f, w=h-.061f;
    const SCNVector3 vertices[]={{-h,0,-h},{h,0,-h},{h,0,h},{-h,0,h},
                                 {-w,0,-w},{w,0,-w},{w,0,w},{-w,0,w}};
    const uint16_t indices[]={0,4,5,0,5,1,1,5,6,1,6,2,2,6,7,2,7,3,3,7,4,3,4,0};
    SCNGeometrySource *source=[SCNGeometrySource geometrySourceWithVertices:vertices count:8];
    SCNGeometryElement *element=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:indices length:sizeof indices]
                    primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:8 bytesPerIndex:sizeof(uint16_t)];
    _markGeometry=[SCNGeometry geometryWithSources:@[source] elements:@[element]];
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
    _order=TacticsNoOrder; _target=-1; _count=0;
    _refreshHUD=YES;
}
- (void)reset {
    BreachTacticsInit(&_game,&_map);
    _moving=_attacker=-1; _cursor=_enemyCount=_enemyIndex=0; _attackTime=0;
    [_flash removeFromParentNode]; _flash=nil;
    [self clearOrder];
    _selected=0; _notice=nil;
    const simd_float3 light=_depot.keyLightDirection;
    for (int i=0;i<_game.unitCount;i++) {
        [_carriers[i] removeFromParentNode]; [_beacons[i] removeFromParentNode];
        BreachTacticsUnit u=_game.units[i];
        _actors[i]=u.enemy ? (id<BreachActorView>)[[BreachBeetle alloc] initWithArt:_robot radius:.37 lightDirection:light]
          : [[BreachActor alloc] initWithArt:_soldier height:1.82 color:0x9fe5dc soldier:YES lightDirection:light];
        _carriers[i]=[SCNNode node];
        [_refresh.localWorld addChildNode:_carriers[i]];
        [_carriers[i] addChildNode:_actors[i].node];
        _drawAt[i]=Center(&_map,u.cell,0);
        _carriers[i].simdPosition=(simd_float3){0,_drawAt[i].y,0}; _yaw[i]=u.enemy?0:M_PI; _shownHP[i]=u.hp;
        [_actors[i] poseX:_drawAt[i].x z:_drawAt[i].z angle:_yaw[i] moving:NO attack:NO dt:0];
        _beacons[i]=nil;
        if (u.enemy) {
            SCNTorus *ring=[SCNTorus torusWithRingRadius:.49 pipeRadius:.029];
            ring.ringSegmentCount=20; ring.pipeSegmentCount=5;
            ring.firstMaterial=_red;
            _beacons[i]=[SCNNode nodeWithGeometry:ring];
            [_board addChildNode:_beacons[i]];
            _beacons[i].simdPosition=_drawAt[i]+(simd_float3){0,.032,0};
        } else {
            ((BreachActor *)_actors[i]).slingsWeaponBetweenAttacks=YES;
        }
    }
    _focus=_drawAt[_selected]; _pan=NO;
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
- (void)highlight {
    [self updateObjective];
    for (NSNumber *key in _litMarks) _marks[key].hidden=YES;
    [_litMarks removeAllObjects];
    if (!_available || _selected<0 || _game.status!=BreachTacticsPlaying || [self busy]) return;
    BreachTacticsCell at=_game.units[_selected].cell;
    int ap=_game.units[_selected].ap;
    for (int l=0;l<_map.levels;l++)
    for (int z=MAX(0,at.z-ap);z<MIN(_map.height,at.z+ap+1);z++)
    for (int x=MAX(0,at.x-ap);x<MIN(_map.width,at.x+ap+1);x++) {
        BreachTacticsCell cell={x,z,l};
        if (BreachTacticsPath(&_game,_selected,cell,NULL)>0) [self mark:cell material:_range];
    }
    if (_order==TacticsWalk) for (int i=0;i<_count;i++) [self mark:_path[i] material:_pathMark];
    if (_order==TacticsPulse && _target>=0) [self mark:_game.units[_target].cell material:_targetMark];
    [self mark:at material:_selection];
}
- (BOOL)busy { return _moving>=0 || _enemyIndex<_enemyCount || _attackTime>0; }
- (void)layout {
    CGSize size=_hud.size;
    if (size.width<1 || size.height<1) return;
    _lastSize=size;
#if TARGET_OS_IOS || TARGET_OS_TV
    _lastInsets=_hud.view ? _hud.view.safeAreaInsets : (ScreenInsets){};
#endif
    _refreshHUD=YES;
    [self updateHUD];
    if (_available) [self placeCamera];
}
- (void)placeCamera {
    CGSize size=_hud.size;
    if (size.width<1 || size.height<1) return;
    CGRect body=_hud.toolbar ? _hud.toolbar.body : CGRectMake(0,0,size.width,size.height-60);
    simd_float3 back=simd_normalize((simd_float3){.13,1,.62});
    simd_float3 right=simd_normalize(simd_cross((simd_float3){0,1,0},back)), up=simd_cross(back,right);
    const float fov=38;
    const float focal=.5f*size.height/tanf(fov*M_PI/360);
    // Keep at least five cell widths available across a portrait viewport.
    // Aim through the HUD's board frame rather than the center of the glass.
    const float horizontalSpan=MAX(1, CGRectGetWidth(body));
    const float distance=MAX(20, focal*(5*BreachTacticsCellMeters)/horizontalSpan);
    _cameraRight=right; _cameraUp=up; _metresPerPoint=distance/focal;
    simd_float3 focus=_focus+right*((size.width*.5f-CGRectGetMidX(body))*_metresPerPoint)
                    +up*((size.height*.5f-CGRectGetMidY(body))*_metresPerPoint);
    [_refresh setCamera:(RefCamera){.origin=focus+back*distance,.orientation=simd_quaternion(simd_matrix(right,up,back)),
                                   .focus=focus,.fov=fov,.zNear=.10}];
    [self updateObjective];
}
- (void)updateObjective {
    if (!_available) return;
    BOOL over=_game.status!=BreachTacticsPlaying;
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
- (void)panBy:(CGPoint)delta {
    if (!_available || [self busy]) return;
    _pan=YES;
    simd_float3 flatUp=simd_normalize((simd_float3){_cameraUp.x,0,_cameraUp.z});
    _focus-=(_cameraRight*delta.x+flatUp*delta.y)*_metresPerPoint;
    _focus.x=clampf(_focus.x,_map.originX,_map.originX+BreachTacticsCellMeters*(_map.width-1));
    _focus.z=clampf(_focus.z,_map.originZ,_map.originZ+BreachTacticsCellMeters*(_map.height-1));
    [self placeCamera];
}
- (void)updateHUD {
    if (!_refreshHUD) return;
    _refreshHUD=NO;
    BOOL over=_game.status!=BreachTacticsPlaying, busy=[self busy];
    NSString *status = !_available ? L10n(@"tactics.missing") : _game.status==BreachTacticsWon ? L10n(@"tactics.won") :
                        _game.status==BreachTacticsLost ? L10n(@"tactics.lost") :
        _notice ?: (_selected<0 ? L10n(@"tactics.select") :
        L10nFormat(@"tactics.readout",_game.turn,_selected+1,_game.units[_selected].ap,_game.units[_selected].hp));
    if (_enemyIndex<_enemyCount) status=L10n(@"tactics.hostile");
    int damage=_target>=0 ? BreachTacticsAttackDamage(&_game,_selected,_target) : 0;
    NSString *action=_order==TacticsWalk ? L10nFormat(@"tactics.move",_count) :
        L10nFormat(@"tactics.pulse",BreachTacticsAttackCost,damage);
    [_hud show:@{@"status":status,@"action":action,@"showOrder":@(!over&&_order!=TacticsNoOrder),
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
- (void)boardClick:(CGPoint)p {
    if (!_available || [self busy] || _game.status!=BreachTacticsPlaying) return;
    _notice=nil;
    BreachTacticsCell dest;
    int tapped=-1;
    CGFloat distance=15;
    for (int i=0;i<_game.unitCount;i++) if (_game.units[i].hp>0) {
        CGPoint center;
        if (![_refresh projectPoint:_drawAt[i]+(simd_float3){0,_game.units[i].enemy?.42:1.08,0} to:&center]) continue;
        CGFloat d=hypot(center.x-p.x,center.y-p.y);
        if (d<distance) { tapped=i; distance=d; }
    }
    if (tapped>=0) dest=_game.units[tapped].cell;
    else if (![self cellAt:p into:&dest]) return;
    [self previewCell:dest];
}
- (void)previewCell:(BreachTacticsCell)dest {
    int i=BreachTacticsUnitAt(&_game,dest);
    if (i>=0 && !_game.units[i].enemy) {
        _selected=i; _focus=_drawAt[i]; _pan=NO; [self placeCamera]; [self clearOrder];
    } else if (i>=0 && _order==TacticsPulse && i==_target) {
        [self command:@"execute"]; return;
    } else if (i>=0 && BreachTacticsCanAttack(&_game,_selected,i)) {
        [self clearOrder]; _order=TacticsPulse; _target=i;
    } else if (i<0 && _order==TacticsWalk && _count>0 && SameCell(_path[_count-1],dest)) {
        [self command:@"execute"]; return;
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
    [_flash removeFromParentNode]; _flash=[SCNNode nodeWithGeometry:line];
    _flash.simdPosition=(start+end)*.5f;
    _flash.simdOrientation=simd_quaternion((simd_float3){0,1,0},simd_normalize(delta));
    [_board addChildNode:_flash];
}
- (void)command:(NSString *)action {
    if (!_available || [self busy]) return;
    _notice=nil;
    if ([action isEqualToString:@"squad"] && _game.status==BreachTacticsPlaying) {
        for (int j=1;j<=_game.unitCount;j++) {
            int i=(_selected+j)%_game.unitCount;
            if (!_game.units[i].enemy && _game.units[i].hp>0) {
                _selected=i; _focus=_drawAt[i]; _pan=NO;
                [self clearOrder]; [self highlight]; [self placeCamera]; [self updateHUD];
                break;
            }
        }
        return;
    }
    if ([action isEqualToString:@"retry"] && _game.status!=BreachTacticsPlaying) { [self reset]; return; }
    if (_game.status!=BreachTacticsPlaying) return;
    if ([action isEqualToString:@"end"]) {
        [self clearOrder];
        _enemyCount=BreachTacticsResolveTurn(&_game,_enemyActions);
        _enemyIndex=0; _cursor=0;
        if (_selected<0 || _game.units[_selected].hp<=0) {
            _selected=-1;
            for (int i=0;i<_game.unitCount;i++) if (!_game.units[i].enemy && _game.units[i].hp>0) { _selected=i; break; }
        }
    } else if ([action isEqualToString:@"execute"]) {
        if (_order==TacticsWalk && _count>0 && BreachTacticsMove(&_game,_selected,_path[_count-1])) {
            _moving=_selected; _cursor=0; _order=TacticsNoOrder;
        } else if (_order==TacticsPulse && _target>=0 && BreachTacticsAttack(&_game,_selected,_target)) {
            _attacker=_selected; _attackTime=.31;
            simd_float3 d=_drawAt[_target]-_drawAt[_selected];
            _yaw[_selected]=atan2f(d.x,d.z);
            [_actors[_selected] poseX:_drawAt[_selected].x z:_drawAt[_selected].z angle:_yaw[_selected]
                               moving:NO attack:YES dt:0];
            [self pulseFrom:_selected to:_target];
            _shownHP[_target]=_game.units[_target].hp;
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
    _flash.opacity=fminf(1,fmaxf(0,(_attackTime-.10f)*11));
    if (_attackTime==0) { [_flash removeFromParentNode]; _flash=nil; _attacker=-1; }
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
        if (playerRoute && _cursor>=steps) { _moving=-1; [self clearOrder]; }
        _carriers[i].simdPosition=(simd_float3){0,_drawAt[i].y,0};
        _actors[i].node.hidden=!alive; _beacons[i].hidden=!alive;
        if (alive) [_actors[i] poseX:_drawAt[i].x z:_drawAt[i].z angle:_yaw[i]
                              moving:moving attack:i==_attacker dt:dt];
        _beacons[i].simdPosition=_drawAt[i]+(simd_float3){0,.032,0};
    }
    if (_enemyIndex<_enemyCount && _attackTime==0) {
        BreachTacticsEnemyAction *enemy=&_enemyActions[_enemyIndex];
        if (_cursor>=enemy->pathCount) {
            if (enemy->target>=0) {
                _attacker=enemy->unit; _attackTime=.31;
                simd_float3 d=_drawAt[enemy->target]-_drawAt[enemy->unit];
                _yaw[enemy->unit]=atan2f(d.x,d.z);
                [self pulseFrom:enemy->unit to:enemy->target];
                _shownHP[enemy->target]=MAX(0,_shownHP[enemy->target]-enemy->damage);
                enemy->target=-1;
            } else { ++_enemyIndex; _cursor=0; _refreshHUD=YES; }
        }
    }
    if (!_pan && _selected>=0) {
        simd_float3 dest=_drawAt[_selected]+(simd_float3){0,0,-2.8};
        if (simd_length_squared(dest-_focus)>.005f) {
            _focus+=(dest-_focus)*fminf(1,dt*6.f);
            [self placeCamera];
        }
    }
    if (wasBusy && ![self busy]) { _refreshHUD=YES; [self highlight]; }
    [self updateHUD];
}
- (void)applicationResignedActive { [_hud pointerCancel]; }
@end
