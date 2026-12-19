#import "App.h"
#import "Render.h"
#import "Common.h"
#import "UI.h"
#import "BreachActors.h"
#import "BreachFlyingInsect.h"
#import "../Game/BreachTactics.h"

static SKColor *Tint(uint32_t rgb) {
    return [SKColor colorWithRed:(rgb>>16)/255.f green:((rgb>>8)&255)/255.f blue:(rgb&255)/255.f alpha:1];
}
static SCNMaterial *Finish(NSString *asset,uint32_t color,BOOL luminous) {
    SCNMaterial *m=[SCNMaterial material];
    NSURL *url=asset ? FSURLWithFallbackExtension(@"textures/industrial",asset,@"jpg",@"png") : nil;
    m.diffuse.contents=url ?: Tint(color);
    m.lightingModelName=luminous ? SCNLightingModelConstant : SCNLightingModelLambert;
    return m;
}
static SCNNode *Box(SCNNode *root,simd_float3 p,simd_float3 size,SCNMaterial *material,float bevel) {
    SCNBox *g=[SCNBox boxWithWidth:size.x height:size.y length:size.z chamferRadius:bevel];
    g.firstMaterial=material;
    SCNNode *n=[SCNNode nodeWithGeometry:g];
    n.simdPosition=p;
    [root addChildNode:n];
    return n;
}
static simd_float3 Center(BreachTacticsCell cell,float y) {
    float s=BreachTacticsCellMeters;
    return (simd_float3){(cell.x-(BreachTacticsWidth-1)*.5f)*s,cell.level*BreachTacticsLevelMeters+y,(cell.z-(BreachTacticsHeight-1)*.5f)*s};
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
- (void)command:(NSString *)action;
@end

@implementation BreachTacticsOverlay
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
- (void)pointerDown:(CGPoint)at { [self.toolbar beginAt:Pixels(at,self.size)]; }
- (void)pointerUp:(CGPoint)at { [self.toolbar endPress]; }
- (void)pointerCancel { [self.toolbar endPress]; }
- (void)screen:(UIScreenView *)screen performAction:(NSString *)action { [self.mode command:action]; }
@end

@implementation BreachTacticsMode {
    SceneKitRefresh *_refresh;
    BreachTacticsOverlay *_hud;
    BreachTactics _game;
    SCNNode *_board,*_lift;
    SCNNode *_carriers[BreachTacticsMaxUnits];
    SCNNode *_marks[BreachTacticsLevels][BreachTacticsHeight][BreachTacticsWidth];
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
    BreachTacticsCell _path[BreachTacticsMaxPath];
    TacticsOrder _order;
    BOOL _refreshHUD;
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
    _soldier=[[BreachActorArt alloc] initWithName:@"tactics-soldier"];
    if (!_soldier.ready) _soldier=[[BreachActorArt alloc] initWithName:@"soldier"];
    _robot=[[BreachInsectArt alloc] initWithURL:FSURL(@"Models",@"Sentry",@"usdz") kind:BreachSentry];
    [self makeBoard];
    [self reset];
    [self layout];
    NSArray<NSString *> *args=NSProcessInfo.processInfo.arguments;
    BOOL demo=[args containsObject:@"--breach-tactics-demo-lift"];
    if (demo || [args containsObject:@"--breach-tactics-preview-lift"]) {
        // This capture entry uses the same legal path and command as a tap.
        int nearest=BreachTacticsMaxPath;
        BreachTacticsCell dest={0};
        for (int z=0;z<BreachTacticsHeight;z++) for (int x=0;x<BreachTacticsWidth;x++) {
            BreachTacticsCell c={x,z,BreachTacticsLevels-1};
            if (BreachTacticsTileAt(c)!=BreachTacticsFloor) continue;
            int n=BreachTacticsPath(&_game,_selected,c,NULL);
            if (n>0 && n<nearest) { nearest=n; dest=c; }
        }
        if (nearest<BreachTacticsMaxPath) {
            [self previewCell:dest];
            if (demo) [self command:@"execute"];
        }
    }
    return self;
}
- (void)makeBoard {
    _board=[SCNNode node];
    [_refresh.localWorld addChildNode:_board];
    const float s=BreachTacticsCellMeters;
    SCNMaterial *deck=Finish(@"deck",0x586673,NO), *grate=Finish(@"grate",0x354854,NO);
    SCNMaterial *wall=Finish(@"oxide",0x374658,NO), *rim=Finish(@"zinc",0x758993,NO);
    SCNMaterial *bulk=Finish(@"foundry",0x825c40,NO), *lamp=Finish(nil,0x71deed,YES);
    SCNMaterial *exit=Finish(nil,0x3eaaa1,YES);
    _range=Finish(nil,0x245d70,YES);
    _pathMark=Finish(nil,0x68dbe5,YES);
    _selection=Finish(nil,0xf6d977,YES);
    _targetMark=Finish(nil,0xf78375,YES);
    _red=Finish(nil,0xec8073,YES);
    SCNMaterial *safety=Finish(@"hazard",0xa58043,NO), *liftLamp=Finish(nil,0xefbc70,YES);
    for (int level=0;level<BreachTacticsLevels;level++)
    for (int z=0;z<BreachTacticsHeight;z++) for (int x=0;x<BreachTacticsWidth;x++) {
        BreachTacticsCell cell={x,z,level};
        BreachTacticsTile tile=BreachTacticsTileAt(cell);
        if (tile==BreachTacticsVoid) continue;
        simd_float3 p=Center(cell,-.084);
        if (tile==BreachTacticsLift) {
            for (int dir=-1;dir<=1;dir+=2) {
                Box(_board,p+(simd_float3){dir*s*.437f,0,0},(simd_float3){s*.115f,.17,s-.02},safety,.022);
                // Open cage rails give the moving platform a readable vertical track.
                if (level==0) for(int side=-1;side<=1;side+=2)
                    Box(_board,Center(cell,BreachTacticsLevelMeters*.57f)
                        +(simd_float3){dir*s*.458f,0,side*s*.32f},
                        (simd_float3){.087,BreachTacticsLevelMeters*1.14f,.087},rim,.018);
                Box(_board,Center(cell,.13)+(simd_float3){dir*s*.46f,0,0},
                    (simd_float3){.04,.055,s*.48f},liftLamp,.013);
            }
            if (level==0) {
                _lift=Box(_board,p,(simd_float3){s*.77f,.15,s*.91f},grate,.04);
            }
        } else {
            Box(_board,p,(simd_float3){s-.038,.17,s-.038},tile==BreachTacticsExit?exit:x%4==0?grate:deck,.025);
            // Walkable decks have separate physical boundaries, visible from
            // the oblique camera where the cell raster ends at open space.
            const BreachTacticsCell neighbors[]={{-1,0,0},{1,0,0},{0,-1,0},{0,1,0}};
            for (int k=0;k<4;k++) {
                BreachTacticsCell n={x+neighbors[k].x,z+neighbors[k].z,level};
                if (BreachTacticsTileAt(n)!=BreachTacticsVoid) continue;
                BOOL alongZ=neighbors[k].x!=0;
                simd_float3 edge=Center(cell,-.19)+(simd_float3){neighbors[k].x*s*.45f,0,neighbors[k].z*s*.45f};
                Box(_board,edge,(simd_float3){alongZ?.12:s,.24,alongZ?s:.12},rim,.025);
                if (tile!=BreachTacticsWall)
                    Box(_board,edge+(simd_float3){0,.26f,0},
                        (simd_float3){alongZ?.09:s,.105,alongZ?s:.09},safety,.019);
            }
        }
        if (tile==BreachTacticsWall || tile==BreachTacticsCover) {
            BOOL full=tile==BreachTacticsWall;
            float w=full?s-.034:s*.70, height=full?.94:.48, depth=full?w:s*.61;
            Box(_board,Center(cell,height*.5f),(simd_float3){w,height,depth},full?wall:bulk,.07);
            Box(_board,Center(cell,height+.015),(simd_float3){w*.94,.08,depth*.94},rim,.03);
            if (!full) for (int sign=-1;sign<=1;sign+=2)
                Box(_board,Center(cell,height+.059)+(simd_float3){sign*w*.29f,0,0},
                    (simd_float3){.12,.035,depth*.8f},lamp,.012);
        }
        // An inset marker leaves the actual tile boundary visible.
        if (tile==BreachTacticsFloor || tile==BreachTacticsExit || tile==BreachTacticsLift) {
            _marks[level][z][x]=Box(_board,Center(cell,.021),(simd_float3){s*.56,.027,s*.56},_range,.045);
            _marks[level][z][x].hidden=YES;
        }
    }
    SCNNode *ambient=[SCNNode node];
    ambient.light=[SCNLight light]; ambient.light.type=SCNLightTypeAmbient;
    ambient.light.color=Tint(0xc3ddeb); ambient.light.intensity=510;
    [_board addChildNode:ambient];
    SCNNode *key=[SCNNode node];
    key.light=[SCNLight light]; key.light.type=SCNLightTypeDirectional;
    key.light.color=Tint(0xffe6c6); key.light.intensity=760;
    key.simdPosition=(simd_float3){-8,15,4}; [key simdLookAt:(simd_float3){0,0,0}];
    [_board addChildNode:key];
}
- (void)clearOrder {
    _order=TacticsNoOrder; _target=-1; _count=0;
    _refreshHUD=YES;
}
- (void)reset {
    BreachTacticsInit(&_game);
    _moving=_attacker=-1; _cursor=_enemyCount=_enemyIndex=0; _attackTime=0;
    [_flash removeFromParentNode]; _flash=nil;
    [self clearOrder];
    _selected=0; _notice=nil;
    const simd_float3 light={.4,-.78,-.2};
    for (int i=0;i<_game.unitCount;i++) {
        [_carriers[i] removeFromParentNode]; [_beacons[i] removeFromParentNode];
        BreachTacticsUnit u=_game.units[i];
        _actors[i]=u.enemy ? (id<BreachActorView>)[[BreachBeetle alloc] initWithArt:_robot radius:.37 lightDirection:light]
          : [[BreachActor alloc] initWithArt:_soldier height:1.82 color:0x9fe5dc soldier:YES lightDirection:light];
        _carriers[i]=[SCNNode node];
        [_refresh.localWorld addChildNode:_carriers[i]];
        [_carriers[i] addChildNode:_actors[i].node];
        _drawAt[i]=Center(u.cell,0);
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
    if (_lift) { simd_float3 p=_lift.simdPosition; p.y=-.084; _lift.simdPosition=p; }
    [self highlight];
}
- (void)mark:(BreachTacticsCell)c material:(SCNMaterial *)m {
    SCNNode *node=_marks[c.level][c.z][c.x];
    node.geometry.firstMaterial=m; node.hidden=NO;
}
- (void)highlight {
    for (int level=0;level<BreachTacticsLevels;level++)
    for (int z=0;z<BreachTacticsHeight;z++) for (int x=0;x<BreachTacticsWidth;x++) _marks[level][z][x].hidden=YES;
    if (_selected<0 || _game.status!=BreachTacticsPlaying || [self busy]) return;
    for (int level=0;level<BreachTacticsLevels;level++)
    for (int z=0;z<BreachTacticsHeight;z++) for (int x=0;x<BreachTacticsWidth;x++) {
        BreachTacticsCell cell={x,z,level};
        if (BreachTacticsPath(&_game,_selected,cell,NULL)>0) [self mark:cell material:_range];
    }
    if (_order==TacticsWalk) for (int i=0;i<_count;i++) [self mark:_path[i] material:_pathMark];
    if (_order==TacticsPulse && _target>=0) [self mark:_game.units[_target].cell material:_targetMark];
    [self mark:_game.units[_selected].cell material:_selection];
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
    CGRect body=_hud.toolbar ? _hud.toolbar.body : CGRectMake(0,0,size.width,size.height-60);
    simd_float3 back=simd_normalize((simd_float3){.24,1,.70});
    simd_float3 right=simd_normalize(simd_cross((simd_float3){0,1,0},back));
    simd_float3 up=simd_cross(back,right);
    simd_quatf orientation=simd_quaternion(simd_matrix(right,up,back));
    float fov=35, tanHalf=tanf(fov*M_PI/360);
    float focal=.5f*size.height/tanHalf;
    float padX=MAX(10,CGRectGetWidth(body)*.06), padY=MAX(8,CGRectGetHeight(body)*.09);
    float availX=MAX(20,CGRectGetWidth(body)*.5-padX), availY=MAX(20,CGRectGetHeight(body)*.5-padY);
    float distance=10;
    simd_float3 anchor={0,BreachTacticsLevelMeters*.45f,0};
    float edge=BreachTacticsCellMeters*.52f;
    for (int l=0;l<BreachTacticsLevels;l++) for (int z=0;z<BreachTacticsHeight;z++)
    for (int x=0;x<BreachTacticsWidth;x++) {
        BreachTacticsCell tile={x,z,l};
        if (BreachTacticsTileAt(tile)==BreachTacticsVoid) continue;
        for(int dx=-1;dx<=1;dx+=2) for(int dz=-1;dz<=1;dz+=2) for(int y=0;y<2;y++) {
            simd_float3 p=Center(tile,y*1.92f)-anchor+(simd_float3){edge*dx,0,edge*dz};
            distance=fmaxf(distance,simd_dot(p,back)+fmaxf(fabsf(simd_dot(p,right))*focal/availX,
                                                        fabsf(simd_dot(p,up))*focal/availY));
        }
    }
    simd_float3 focus=anchor+right*((size.width*.5f-CGRectGetMidX(body))*distance/focal)
                    +up*((size.height*.5f-CGRectGetMidY(body))*distance/focal);
    [_refresh setCamera:(RefCamera){.origin=focus+back*distance,.orientation=orientation,.focus=focus,.fov=fov,.zNear=.10}];
}
- (void)updateHUD {
    if (!_refreshHUD) return;
    _refreshHUD=NO;
    BOOL over=_game.status!=BreachTacticsPlaying, busy=[self busy];
    NSString *status = _game.status==BreachTacticsWon ? L10n(@"tactics.won") :
                        _game.status==BreachTacticsLost ? L10n(@"tactics.lost") :
        _notice ?: (_selected<0 ? L10n(@"tactics.select") :
        L10nFormat(@"tactics.readout",_game.turn,_selected+1,_game.units[_selected].ap,_game.units[_selected].hp,_game.units[_selected].cell.level+1));
    if (_enemyIndex<_enemyCount) status=L10n(@"tactics.hostile");
    int damage=_target>=0 ? BreachTacticsAttackDamage(&_game,_selected,_target) : 0;
    NSString *action=_order==TacticsWalk ? L10nFormat(@"tactics.move",_count) :
        L10nFormat(@"tactics.pulse",BreachTacticsAttackCost,damage);
    [_hud show:@{@"status":status,@"action":action,@"showOrder":@(!over&&_order!=TacticsNoOrder),
                 @"playing":@(!over),@"finished":@(over),@"ready":@(!busy)}];
}
- (BOOL)cellAt:(CGPoint)p into:(BreachTacticsCell *)cell {
    float r=BreachTacticsCellMeters*.5f;
    const simd_float3 c[4]={{-r,0,-r},{r,0,-r},{r,0,r},{-r,0,r}};
    for (int level=BreachTacticsLevels-1;level>=0;level--)
    for (int z=0;z<BreachTacticsHeight;z++) for (int x=0;x<BreachTacticsWidth;x++) {
        BreachTacticsCell a={x,z,level};
        if (BreachTacticsTileAt(a)==BreachTacticsVoid) continue;
        CGPoint q[4]; BOOL valid=YES;
        for (int k=0;k<4;k++) valid &= [_refresh projectPoint:Center(a,0)+c[k] to:&q[k]];
        if (valid && ContainsQuad(p,q)) { *cell=a; return YES; }
    }
    return NO;
}
- (void)boardClick:(CGPoint)p {
    if ([self busy] || _game.status!=BreachTacticsPlaying) return;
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
        _selected=i; [self clearOrder];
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
    line.firstMaterial=Finish(nil,_game.units[attacker].enemy?0xf9a66c:0xa6ecff,YES);
    [_flash removeFromParentNode]; _flash=[SCNNode nodeWithGeometry:line];
    _flash.simdPosition=(start+end)*.5f;
    _flash.simdOrientation=simd_quaternion((simd_float3){0,1,0},simd_normalize(delta));
    [_board addChildNode:_flash];
}
- (void)command:(NSString *)action {
    if ([self busy]) return;
    _notice=nil;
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
    if (actions&InputActionSpace) [self command:_order==TacticsNoOrder?@"end":@"execute"];
    BOOL wasBusy=[self busy];
    _attackTime=fmaxf(0,_attackTime-dt);
    _flash.opacity=fminf(1,fmaxf(0,(_attackTime-.10f)*11));
    if (_attackTime==0) { [_flash removeFromParentNode]; _flash=nil; _attacker=-1; }
    for (int i=0;i<_game.unitCount;i++) {
        BOOL alive=_shownHP[i]>0, moving=NO;
        BreachTacticsEnemyAction *enemy=_enemyIndex<_enemyCount ? &_enemyActions[_enemyIndex] : NULL;
        BOOL enemyMoving=enemy && enemy->unit==i && _cursor<enemy->pathCount;
        simd_float3 target=_drawAt[i];
        if (i==_moving && _cursor<_count) target=Center(_path[_cursor],0);
        else if (enemyMoving) target=Center(enemy->path[_cursor],0);
        simd_float3 vector=target-_drawAt[i]; float length=simd_length(vector);
        if (length>.001f) {
            BOOL lifting=fabsf(vector.y)>.001f;
            if (!lifting) _yaw[i]=atan2f(vector.x,vector.z);
            _drawAt[i]+=vector*fminf(1,dt*(lifting?4.6f:5.7f)/length);
            if (lifting && _lift) {
                simd_float3 p=_lift.simdPosition;
                p.y=_drawAt[i].y-.084f;
                _lift.simdPosition=p;
            }
            moving=!lifting;
        }
        _carriers[i].simdPosition=(simd_float3){0,_drawAt[i].y,0};
        if (i==_moving && simd_length_squared(target-_drawAt[i])<.0001f) {
            if (++_cursor>=_count) { _moving=-1; [self clearOrder]; }
        }
        if (enemyMoving && simd_length_squared(target-_drawAt[i])<.0001f) ++_cursor;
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
    if (wasBusy && ![self busy]) { _refreshHUD=YES; [self highlight]; }
    [self updateHUD];
}
- (void)applicationResignedActive { [_hud pointerCancel]; }
@end
