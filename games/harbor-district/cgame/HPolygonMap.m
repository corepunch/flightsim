#import "Harbor.h"
#import "Common.h"

#if TARGET_OS_OSX

static const uint32_t PM_INK=0x09252AFF, PM_PAPER=0xF9EFD5FF, PM_MINT=0x74F5C4FF;
static const uint32_t PM_GOLD=0xFFC262FF, PM_BLUE=0x91B8FFFF, PM_MUTED=0xA9B6B4FF;
static CGPoint PolygonClamp(CGPoint p,CGPoint low,CGPoint high) {
    return CGPointMake(fmin(high.x,fmax(low.x,p.x)),fmin(high.y,fmax(low.y,p.y)));
}

@implementation HPolygonMap {
    CGPoint _low,_high,_center,_cursor,_panLast;
    CGRect _pane,_safe,_panel,_resume,_clear,_restart,_plus,_minus;
    CGFloat _fit,_zoom;
    BOOL _panActive,_restartAvailable,_restartArmed,_restartRequested,_restartDone,_restartFailed;
    HarborHUDFrame _last;
    NSValue *_waypoint;
    HNavigationRoute *_route;
    NSArray<NSDictionary *> *_districts;
    NSString *_district,*_credit,*_brief;
    BOOL _routeRequested,_routePersonal;
}

- (instancetype)initWithLow:(CGPoint)low high:(CGPoint)high credit:(NSString *)credit {
    if(!(self=[super init]))return nil;
    _low=low;_high=high;_center=PointScale(PointAdd(low,high),.5);_cursor=_center;_zoom=1;_credit=[credit copy];
    return self;
}
- (NSValue *)waypoint { return _waypoint; }
- (CGRect)pane { return _pane; }
- (CGFloat)mapScale { return _fit*_zoom; }
- (CGPoint)project:(CGPoint)p {
    CGPoint d=PointSub(p,_center);return PointAdd(RectCenter(_pane),CGPointMake(d.x*[self mapScale],-d.y*[self mapScale]));
}
- (CGPoint)worldAt:(CGPoint)p {
    CGFloat s=fmax(.0001,[self mapScale]);CGPoint d=PointSub(p,RectCenter(_pane));return PointAdd(_center,CGPointMake(d.x/s,-d.y/s));
}
- (void)clampCenter {
    CGFloat s=[self mapScale];if(s<=0)return;
    CGPoint h=CGPointMake(_pane.size.width/(2*s),_pane.size.height/(2*s));
    CGFloat x0=_low.x+h.x,x1=_high.x-h.x,y0=_low.y+h.y,y1=_high.y-h.y;
    _center.x=x0>x1?(_low.x+_high.x)*.5:fmin(x1,fmax(x0,_center.x));
    _center.y=y0>y1?(_low.y+_high.y)*.5:fmin(y1,fmax(y0,_center.y));
}
- (void)setDistricts:(NSArray<NSDictionary *> *)districts { _districts=[districts copy]; }
- (void)setRoadRoute:(HNavigationRoute *)route personal:(BOOL)personal requested:(BOOL)requested district:(NSString *)district {
    _route=route;_routePersonal=personal;_routeRequested=requested;_district=[district copy];
}
- (void)openAt:(CGPoint)player {
    _zoom=1;_center=PointScale(PointAdd(_low,_high),.5);_cursor=_waypoint?UnboxPoint(_waypoint):PolygonClamp(player,_low,_high);_panActive=NO;
    if(!_restartDone){_restartArmed=_restartRequested=NO;}
}
- (void)layoutIn:(CGRect)safe {
    _safe=safe;
    CGFloat right=CGRectGetMaxX(safe)-24,top=CGRectGetMaxY(safe)-84,bottom=safe.origin.y+24;
    CGFloat width=MIN(316,.4*safe.size.width);
    _panel=CGRectMake(right-width,bottom,width,top-bottom);
    _resume=CGRectMake(right-140,top+22,140,38);
    CGFloat button=(width-40)*.5;
    _clear=CGRectMake(_panel.origin.x+16,bottom+16,button,38);
    _restart=CGRectMake(right-16-button,bottom+16,button,38);
    CGFloat left=safe.origin.x+24;
    CGRect area=CGRectMake(left,bottom,_panel.origin.x-18-left,top-bottom);
    CGPoint span=PointSub(_high,_low);_fit=fmax(.0001,fmin(area.size.width/fmax(1,span.x),area.size.height/fmax(1,span.y)));
    CGSize size=CGSizeMake(span.x*_fit,span.y*_fit);CGPoint mid=RectCenter(area);
    _pane=CGRectMake(mid.x-size.width/2,mid.y-size.height/2,size.width,size.height);
    _plus=CGRectMake(_pane.origin.x+10,CGRectGetMaxY(_pane)-48,32,32);
    _minus=CGRectOffset(_plus,0,-36);
    [self clampCenter];
}
- (void)updateFrame:(HarborHUDFrame)frame safe:(CGRect)safe brief:(NSString *)brief { _last=frame;_brief=[brief copy]?:L10n(@"harbor.map.explore");if(!CGRectEqualToRect(_safe,safe))[self layoutIn:safe]; }
- (void)moveCursor:(CGPoint)delta {
    CGFloat s=[self mapScale];if(s<=0)return;
    _cursor=CGPointMake(fmin(_high.x,fmax(_low.x,_cursor.x+delta.x/s)),fmin(_high.y,fmax(_low.y,_cursor.y-delta.y/s)));
    CGPoint q=[self project:_cursor],inner=RectCenter(_pane);CGPoint limit=CGPointMake(_pane.size.width*.43,_pane.size.height*.43);
    if(fabs(q.x-inner.x)>limit.x)_center.x+=copysign((fabs(q.x-inner.x)-limit.x)/s,q.x-inner.x);
    if(fabs(q.y-inner.y)>limit.y)_center.y-=copysign((fabs(q.y-inner.y)-limit.y)/s,q.y-inner.y);
    [self clampCenter];
}
- (void)confirmWaypoint { _waypoint=BoxPoint(_cursor); }
- (void)clearWaypoint { _waypoint=nil; }
- (void)zoom:(CGFloat)logScale at:(CGPoint)screen {
    if(!isfinite(logScale)||_fit<=0)return;if(!CGRectContainsPoint(_pane,screen))screen=RectCenter(_pane);
    CGPoint w=[self worldAt:screen];_zoom=fmin(5,fmax(1,_zoom*exp(logScale)));CGFloat s=[self mapScale],dX=screen.x-CGRectGetMidX(_pane),dY=screen.y-CGRectGetMidY(_pane);
    _center=CGPointMake(w.x-dX/s,w.y+dY/s);[self clampCenter];
}
- (void)beginPan:(CGPoint)screen { _panActive=CGRectContainsPoint(_pane,screen);_panLast=screen; }
- (void)pan:(CGPoint)screen { if(!_panActive||_fit<=0)return;CGPoint d=PointSub(screen,_panLast);_panLast=screen;CGFloat s=[self mapScale];_center=CGPointMake(_center.x-d.x/s,_center.y+d.y/s);[self clampCenter]; }
- (void)endPan { _panActive=NO; }
- (void)setCheckpointResetAvailable:(BOOL)available { _restartAvailable=available; }
- (void)confirmCheckpointRestart { if(!_restartAvailable||_restartDone||_restartRequested)return;if(_restartArmed)_restartRequested=YES;else _restartArmed=YES; }
- (void)cancelCheckpointRestart { if(!_restartDone){_restartArmed=_restartRequested=NO;} }
- (BOOL)consumeCheckpointRestart { BOOL r=_restartRequested;_restartRequested=NO;return r; }
- (void)checkpointResetFinished:(BOOL)success { _restartDone=success;_restartFailed=!success;_restartArmed=NO; }
- (BOOL)click:(CGPoint)p {
    if(_restartAvailable && CGRectContainsPoint(_restart,p)){ [self confirmCheckpointRestart];return NO; }
    [self cancelCheckpointRestart];
    if(CGRectContainsPoint(_resume,p))return YES;
    if(CGRectContainsPoint(_clear,p))[self clearWaypoint];
    else if(CGRectContainsPoint(_plus,p))[self zoom:.35 at:RectCenter(_pane)];
    else if(CGRectContainsPoint(_minus,p))[self zoom:-.35 at:RectCenter(_pane)];
    else if(CGRectContainsPoint(_pane,p)){
        _cursor=PolygonClamp([self worldAt:p],_low,_high);
        [self confirmWaypoint];
    }
    return NO;
}

static void MapControl(FXHUDCanvas *canvas,CGRect frame,NSString *label,CGFloat size,BOOL primary) {
    [canvas fill:frame color:primary?PM_MINT:0x344D4FFF];
    CGFloat width=[canvas widthOf:label size:size];
    if(width>frame.size.width-10)size*=(frame.size.width-10)/width;
    CGPoint p=RectCenter(frame);
    p.x-=[canvas widthOf:label size:size]*.5;
    p.y+=size*.5;
    [canvas text:label at:p size:size color:primary?PM_INK:PM_PAPER];
}

- (void)drawOn:(FXHUDCanvas *)canvas chart:(HPolygonChart *)chart {
    CGSize sz=canvas.size;CGRect full=CGRectMake(0,0,sz.width,sz.height);if(CGRectIsEmpty(_pane))[self layoutIn:full];
    [canvas fill:full color:PM_INK];
    [canvas fill:_pane color:0xF7EED8FF];
    [canvas clip:_pane];
    [chart drawOn:canvas center:_center origin:RectCenter(_pane) scale:[self mapScale] yaw:0 bounds:_pane];
    [canvas clip:CGRectInset(_pane,2,2)];
    if(_route&&_route.points.length>=sizeof(simd_float3)*2){const simd_float3 *pts=_route.points.bytes;NSUInteger n=_route.points.length/sizeof(*pts);uint32_t color=_routePersonal?PM_BLUE:PM_GOLD;
        for(NSUInteger i=1;i<n;i++)[canvas line:[self project:CGPointMake(pts[i-1].x,pts[i-1].z)] to:[self project:CGPointMake(pts[i].x,pts[i].z)] width:3 color:color];}
    for(NSDictionary *d in _districts){NSArray *b=d[@"bounds"];if(b.count<4)continue;CGPoint c=CGPointMake(([b[0] doubleValue]+[b[2] doubleValue])*.5,([b[1] doubleValue]+[b[3] doubleValue])*.5);CGPoint p=[self project:c];
        if(CGRectContainsPoint(_pane,p))[canvas text:d[@"name"] at:CGPointMake(p.x-34,p.y+5) size:12 color:0x173B3DCC];}
    for(int i=0;i<_last.targetCount&&i<3;i++)HPolygonSymbol(canvas,i?HMapAlternative:HMapObjective,[self project:_last.targets[i]],0,1.15);
    if(_last.hasParked)HPolygonSymbol(canvas,HMapParked,[self project:_last.parked],0,1.15);
    HPolygonSymbol(canvas,HMapPlayer,[self project:_last.position],-_last.yaw,1.5);
    if(_waypoint)HPolygonSymbol(canvas,HMapWaypoint,[self project:UnboxPoint(_waypoint)],0,1.35);
    CGPoint cur=[self project:_cursor];[canvas line:CGPointMake(cur.x-8,cur.y) to:CGPointMake(cur.x+8,cur.y) width:2 color:PM_PAPER];[canvas line:CGPointMake(cur.x,cur.y-8) to:CGPointMake(cur.x,cur.y+8) width:2 color:PM_PAPER];[canvas resetClip];
    [canvas line:_pane.origin to:CGPointMake(CGRectGetMaxX(_pane),CGRectGetMinY(_pane)) width:2 color:PM_PAPER];
    [canvas text:L10n(@"harbor.map.title") at:CGPointMake(_safe.origin.x+24,CGRectGetMaxY(_safe)-18) size:27 color:PM_PAPER];
    CGFloat creditSize=MIN(13,13*(_safe.size.width-205)/MAX(1,[canvas widthOf:_credit size:13]));
    [canvas text:_credit at:CGPointMake(_safe.origin.x+24,CGRectGetMaxY(_safe)-54) size:creditSize color:PM_MUTED];
    CGFloat x=_panel.origin.x+16,y=_panel.origin.y,w=_panel.size.width-32,top=CGRectGetMaxY(_panel);
    [canvas fill:_panel color:0x153539FF];
    [canvas text:L10n(@"harbor.map.brief") at:CGPointMake(x,top-18) size:17 color:PM_GOLD];
    [canvas paragraph:_brief in:CGRectMake(x,y+385,w,top-y-434) size:16 color:PM_PAPER];
    NSArray *legend=@[@"harbor.map.you",@"harbor.map.objective",@"harbor.map.alternative",@"harbor.map.last_car",@"harbor.map.waypoint"];
    for(NSUInteger i=0;i<legend.count;i++){
        CGFloat row=y+261-i*26;
        HPolygonSymbol(canvas,(HMapSymbol)i,CGPointMake(x+9,row),0,1);
        [canvas text:L10n(legend[i]) at:CGPointMake(x+28,row+7) size:14 color:PM_PAPER];
    }
    NSString *status;if(_route){status=[NSString stringWithFormat:L10n(@"harbor.map.route_estimate"),HMapDistance(_route.metres),(int)lroundf(_route.seconds)/60,(int)lroundf(_route.seconds)%60];
        if(fabsf(_route.goalLevelDelta)>2.25f)status=[NSString stringWithFormat:@"%@ · %@",_route.goalLevelDelta>0?L10n(@"harbor.map.upper_road"):L10n(@"harbor.map.lower_road"),status];
        if(_route.goalAccess>9)status=[NSString stringWithFormat:L10n(@"harbor.map.road_access"),HMapDistance(_route.goalAccess),status];}
    else if(_routeRequested)status=L10n(@"harbor.map.no_road_route");else status=_waypoint?[NSString stringWithFormat:L10n(@"harbor.map.distance"),(int)lround(PointDistance(_last.position,UnboxPoint(_waypoint)))]:L10n(@"harbor.map.no_waypoint");
    [canvas paragraph:status in:CGRectMake(x,y+321,w,50) size:15 color:_routePersonal?PM_BLUE:PM_GOLD];
    NSString *destination=_district.length&&_route.road.length?[NSString stringWithFormat:@"%@ · %@",_district,_route.road]:(_district.length?_district:_route.road);
    [canvas paragraph:destination in:CGRectMake(x,y+284,w,35) size:13 color:PM_MUTED];
    MapControl(canvas,_resume,L10n(@"harbor.map.resume"),15,YES);
    MapControl(canvas,_clear,L10n(@"harbor.map.clear"),14,NO);
    if(_restartAvailable){
        NSString *key=_restartDone?@"harbor.map.restart_next":_restartArmed?@"harbor.map.restart_confirm":
                      _restartFailed?@"harbor.map.restart_failed":@"harbor.map.restart";
        MapControl(canvas,_restart,L10n(key),13,NO);
    }
    NSString *help=L10n(_restartAvailable?@"harbor.map.controls_save":@"harbor.map.controls");
    [canvas paragraph:help in:CGRectMake(x,y+64,w,64) size:12 color:PM_MUTED];
    MapControl(canvas,_plus,@"+",20,NO);
    MapControl(canvas,_minus,@"-",20,NO);
    CGFloat metres=80/fmax(.0001,[self mapScale]),power=pow(10,floor(log10(metres))),rounded=metres/power;metres=power*(rounded>=5?5:rounded>=2?2:1);
    CGFloat bar=metres*[self mapScale],sx=CGRectGetMinX(_pane)+12,sy=CGRectGetMinY(_pane)+18;
    [canvas line:CGPointMake(sx,sy) to:CGPointMake(sx+bar,sy) width:2 color:PM_INK];[canvas text:[NSString stringWithFormat:L10n(@"harbor.map.scale"),(int)lround(metres)] at:CGPointMake(sx,sy+22) size:12 color:PM_INK];
    [canvas text:L10n(@"harbor.hud.north") at:CGPointMake(CGRectGetMinX(_pane)+12,CGRectGetMaxY(_pane)-100) size:14 color:PM_INK];
}
@end

#endif
