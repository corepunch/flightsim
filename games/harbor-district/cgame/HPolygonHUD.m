#import "Harbor.h"
#import "Common.h"
#import "../../../sources/input/Input.h"

#if TARGET_OS_OSX
#import <AppKit/AppKit.h>


static const uint32_t PH_IVORY=0xF9EFD5FF,PH_MINT=0x74F5C4FF,PH_GOLD=0xFFC262FF,PH_INK=0x09252AFF;

@implementation HPolygonHUD {
    CGSize _size;
    CGRect _safe;
    HPolygonChart *_chart;
    HPolygonMap *_map;
    HarborHUDFrame _frame;
    NSString *_credit,*_currentDistrict,*_message,*_prompt;
    NSImage *_evidence;
    HNavigationRoute *_route;
    BOOL _personalRoute,_mapOpen,_panning;
    CGFloat _flashTime;
}

- (instancetype)initWithCity:(id<HCity>)city low:(CGPoint)low high:(CGPoint)high credit:(NSString *)credit {
    if(!(self=[super init]))return nil;
    _size=CGSizeMake(1280,720);_safe=(CGRect){.size=_size};_credit=[credit copy];
    _chart=[[HPolygonChart alloc]initWithCity:city low:low high:high];
    if(!_chart)return nil;
    _map=[[HPolygonMap alloc]initWithLow:low high:high credit:credit];
    return self;
}
- (CGSize)size { return _size; }
- (CGRect)pane { return _map.pane; }
- (BOOL)mapOpen { return _mapOpen; }
- (void)setMapOpen:(BOOL)open {
    if(_mapOpen==open)return;_mapOpen=open;_panning=NO;[_map endPan];
    if(open){[_map openAt:_frame.position];_flashTime=0;}else [_map cancelCheckpointRestart];
}
- (NSValue *)waypoint { return _map.waypoint; }
- (void)setNavigationDistricts:(NSArray<NSDictionary *> *)districts { [_map setDistricts:districts]; }
- (void)setRoadRoute:(HNavigationRoute *)route personal:(BOOL)personal requested:(BOOL)requested district:(NSString *)district currentDistrict:(NSString *)currentDistrict {
    _route=route;_personalRoute=personal;_currentDistrict=[currentDistrict copy];
    [_map setRoadRoute:route personal:personal requested:requested district:district];
}
- (void)setCheckpointResetAvailable:(BOOL)available { [_map setCheckpointResetAvailable:available]; }
- (void)confirmCheckpointRestart { if(_mapOpen)[_map confirmCheckpointRestart]; }
- (BOOL)consumeCheckpointRestart { return _mapOpen&&[_map consumeCheckpointRestart]; }
- (void)checkpointResetFinished:(BOOL)success { [_map checkpointResetFinished:success]; }
- (void)moveMapCursor:(CGPoint)delta { if(_mapOpen){[_map cancelCheckpointRestart];[_map moveCursor:delta];} }
- (void)confirmMapWaypoint { if(_mapOpen){[_map cancelCheckpointRestart];[_map confirmWaypoint];} }
- (void)clearMapWaypoint { if(_mapOpen){[_map cancelCheckpointRestart];[_map clearWaypoint];} }
- (void)zoomMap:(CGFloat)logScale { if(_mapOpen){[_map cancelCheckpointRestart];[_map zoom:logScale at:CGPointZero];} }
- (void)shutter { _flashTime=_frame.elapsed+.23; }

- (void)setEvidenceImage:(id)image {
    if(![image isKindOfClass:NSImage.class]){_evidence=nil;return;}
    NSImage *source=image;NSRect proposed=NSMakeRect(0,0,144,81);
    CGImageRef cg=[source CGImageForProposedRect:&proposed context:nil hints:nil];if(!cg){_evidence=nil;return;}
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,144,81,8,144*4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if(!ctx){_evidence=nil;return;}
    CGContextSetRGBFillColor(ctx,0,0,0,1);CGContextFillRect(ctx,CGRectMake(0,0,144,81));
    CGFloat scale=fmin(144.0/CGImageGetWidth(cg),81.0/CGImageGetHeight(cg));CGFloat w=CGImageGetWidth(cg)*scale,h=CGImageGetHeight(cg)*scale;
    CGContextDrawImage(ctx,CGRectMake((144-w)/2,(81-h)/2,w,h),cg);CGImageRef thumb=CGBitmapContextCreateImage(ctx);CGContextRelease(ctx);
    if(thumb){_evidence=[[NSImage alloc]initWithCGImage:thumb size:NSMakeSize(144,81)];CGImageRelease(thumb);}else _evidence=nil;
}
- (void)updateFrame:(HarborHUDFrame)frame message:(NSString *)message prompt:(NSString *)prompt {
    _frame=frame;CGFloat h=720,w=frame.viewport.height>0?720*frame.viewport.width/frame.viewport.height:1280;
    if(w<640)w=640;if(!CGSizeEqualToSize(_size,CGSizeMake(w,h))){_size=CGSizeMake(w,h);_safe=(CGRect){.size=_size};}
    _message=[message copy];_prompt=[prompt copy];
    if(_mapOpen)[_map updateFrame:frame safe:_safe brief:prompt];
}
- (CGPoint)viewPoint:(CGPoint)p { return CGPointMake(p.x*_size.width,p.y*_size.height); }
- (BOOL)pointerDefersClickUntilRelease { return YES; }
- (void)pointerClick:(CGPoint)at {
    CGPoint p=[self viewPoint:at];if(_mapOpen){if([_map click:p])self.mapOpen=NO;return;}
    CGRect radar=CGRectMake(26,36,132,132),button=CGRectMake(_size.width-144,_size.height-96,118,32);
    if(CGRectContainsPoint(radar,p)||CGRectContainsPoint(button,p))self.mapOpen=YES;
}
- (void)pointerDown:(CGPoint)at { if(_mapOpen){_panning=YES;[_map beginPan:[self viewPoint:at]];} }
- (void)pointerDrag:(CGPoint)at { if(_panning)[_map pan:[self viewPoint:at]]; }
- (void)pointerUp:(CGPoint)at { [self pointerCancel]; }
- (void)pointerCancel { _panning=NO;[_map endPan]; }
- (void)pointerMagnify:(CGFloat)delta at:(CGPoint)at { if(_mapOpen)[_map zoom:delta at:[self viewPoint:at]]; }
- (void)pointerScroll:(CGFloat)delta at:(CGPoint)at {
#if TARGET_OS_OSX
    if(_mapOpen&&!_panning)[_map zoom:-delta*.012 at:[self viewPoint:at]];
#endif
}

- (void)drawRadar:(FXHUDCanvas *)canvas {
    CGFloat radius=66,scale=_frame.driving?.32:.57;CGPoint center=CGPointMake(92,102);
    [canvas fill:CGRectMake(center.x-radius,center.y-radius,radius*2,radius*2) color:0x174A60FF];
    CGRect bounds=CGRectMake(center.x-radius,center.y-radius,radius*2,radius*2);
    [canvas clip:bounds];
    [_chart drawOn:canvas center:_frame.position origin:center scale:scale yaw:_frame.cameraYaw bounds:bounds];
    CGFloat c=cosf(_frame.cameraYaw),s=sinf(_frame.cameraYaw);
    CGPoint (^project)(CGPoint)=^CGPoint(CGPoint d){return CGPointMake(center.x+(d.x*c+d.y*s)*scale,center.y+(d.x*s-d.y*c)*scale);};
    if(_route&&_route.points.length>=sizeof(simd_float3)*2){const simd_float3 *v=_route.points.bytes;NSUInteger n=_route.points.length/sizeof(*v);
        for(NSUInteger i=1;i<n;i++){CGPoint a=project(CGPointMake(v[i-1].x-_frame.position.x,v[i-1].z-_frame.position.y)),b=project(CGPointMake(v[i].x-_frame.position.x,v[i].z-_frame.position.y));[canvas line:a to:b width:2 color:_personalRoute?0x91B8FFFF:PH_GOLD];}}
    CGFloat edge=radius-10;
    for(int i=0;i<_frame.targetCount&&i<3;i++){CGPoint p=project(PointSub(_frame.targets[i],_frame.position));CGPoint d=PointSub(p,center);CGFloat len=PointLength(d);if(len>edge)p=PointAdd(center,PointScale(d,edge/len));HPolygonSymbol(canvas,i?HMapAlternative:HMapObjective,p,0,.8);}
    if(_frame.hasParked) {
        CGPoint p=project(PointSub(_frame.parked,_frame.position));
        if(PointDistance(p,center)<=edge)HPolygonSymbol(canvas,HMapParked,p,0,.8);
    }
    if(_map.waypoint){CGPoint p=project(PointSub(UnboxPoint(_map.waypoint),_frame.position));CGPoint d=PointSub(p,center);CGFloat len=PointLength(d);if(len>edge)p=PointAdd(center,PointScale(d,edge/len));HPolygonSymbol(canvas,HMapWaypoint,p,0,.8);}
    [canvas resetClip];HPolygonSymbol(canvas,HMapPlayer,center,_frame.cameraYaw-_frame.yaw,1.05);
    CGPoint north=project(CGPointMake(0,-(radius-9)/scale));
    [canvas disc:north radius:8 color:PH_INK];
    [canvas text:L10n(@"harbor.hud.north") at:CGPointMake(north.x-4,north.y+6) size:12 color:PH_IVORY];
    [canvas line:CGPointMake(center.x-radius,center.y-radius) to:CGPointMake(center.x+radius,center.y-radius) width:2 color:PH_INK];
    NSString *distance=nil;
    if(_map.waypoint)distance=_route&&_personalRoute?[NSString stringWithFormat:L10n(@"harbor.map.radar_route_pin"),HMapDistance(_route.metres)]:[NSString stringWithFormat:L10n(@"harbor.map.radar_waypoint"),(int)lround(PointDistance(_frame.position,UnboxPoint(_map.waypoint)))];
    else if(_route)distance=[NSString stringWithFormat:L10n(@"harbor.map.radar_route_goal"),HMapDistance(_route.metres)];
    else if(_frame.targetCount>0){CGFloat nearest=INFINITY;for(int i=0;i<_frame.targetCount&&i<3;i++)nearest=fmin(nearest,PointDistance(_frame.position,_frame.targets[i]));distance=[NSString stringWithFormat:L10n(@"harbor.map.radar_objective"),(int)lround(nearest)];}
    if(distance.length)[canvas text:distance at:CGPointMake(center.x-radius,center.y+radius+18) size:12 color:_personalRoute?0x91B8FFFF:PH_GOLD];
}
- (void)drawOn:(FXHUDCanvas *)canvas {
    if(_mapOpen){[_map drawOn:canvas chart:_chart];return;}
    [canvas fill:CGRectMake(0,0,_size.width,30) color:0x09252ABB];
    NSString *credit=_currentDistrict.length?[NSString stringWithFormat:@"%@ · %@",_credit,_currentDistrict]:_credit;
    CGFloat fontSize=MIN(13,13*(_size.width-52)/MAX(1,[canvas widthOf:credit size:13]));
    [canvas text:credit at:CGPointMake(26,22) size:fontSize color:PH_IVORY];
    int seconds=(int)_frame.elapsed;
    NSString *clock=[NSString stringWithFormat:@"%02d:%02d",seconds/60,seconds%60];
    CGFloat clockRight=_size.width-26-(_frame.photoMode?54:0);
    [canvas fill:CGRectMake(clockRight-94,_size.height-58,98,38) color:0x09252ACC];
    [canvas text:clock at:CGPointMake(clockRight-86,_size.height-27) size:25 color:PH_GOLD];
    if(_frame.civicAlert){
        NSArray *alerts=@[@"",@"harbor.civic.one",@"harbor.civic.two",@"harbor.civic.three"];
        [canvas text:L10n(alerts[MIN(3,_frame.civicAlert)]) at:CGPointMake(_size.width-155,_size.height-107) size:14 color:PH_GOLD];
    }
    [self drawRadar:canvas];
    [canvas fill:CGRectMake(_size.width-144,_size.height-96,118,32) color:0x09252ADE];
    [canvas text:L10n(@"harbor.map.button") at:CGPointMake(_size.width-104,_size.height-72) size:16 color:PH_IVORY];
    if(_message.length)[canvas paragraph:_message in:CGRectMake(220,82,_size.width-440,52) size:20 color:PH_IVORY];
    if(_prompt.length){
        BOOL inset=(_evidence && _frame.frontPage)||_frame.carClue;
        CGFloat width=MIN(390,_size.width*.42),height=inset?234:140;
        CGRect box=CGRectMake(26,_size.height-26-height,width,height);
        [canvas fill:box color:0x09252AE8];
        CGRect promptBox=CGRectMake(box.origin.x+14,CGRectGetMaxY(box)-126,width-28,112);
        [canvas paragraph:_prompt in:promptBox size:18 color:PH_IVORY];
        if(_evidence && _frame.frontPage)[canvas image:_evidence in:CGRectMake(box.origin.x+14,box.origin.y+14,144,81)];
        else if(_frame.carClue){
            CGFloat x=box.origin.x+20,y=box.origin.y+32;
            [canvas fill:CGRectMake(x,y,82,20) color:PH_GOLD];
            [canvas fill:CGRectMake(x+19,y+16,42,13) color:PH_GOLD];
            [canvas disc:CGPointMake(x+20,y+4) radius:7 color:PH_INK];
            [canvas disc:CGPointMake(x+64,y+4) radius:7 color:PH_INK];
        }
    }
    if(_frame.photoMode){
        CGPoint center=RectCenter(_safe);
        uint32_t color=_frame.shotReady?PH_MINT:PH_IVORY;
        for(int x=-104;x<=104;x+=208)for(int y=-62;y<=62;y+=124){
            CGPoint corner=PointAdd(center,CGPointMake(x,y));
            [canvas line:PointAdd(center,CGPointMake(.78*x,y)) to:corner width:2 color:color];
            [canvas line:corner to:PointAdd(center,CGPointMake(x,.65*y)) width:2 color:color];
        }
        [canvas line:PointAdd(center,CGPointMake(-5,0)) to:PointAdd(center,CGPointMake(5,0)) width:2 color:color];
        [canvas line:PointAdd(center,CGPointMake(0,-5)) to:PointAdd(center,CGPointMake(0,5)) width:2 color:color];
        [canvas fill:CGRectMake(_size.width-68,_size.height-50,34,23) color:color];
        [canvas disc:CGPointMake(_size.width-51,_size.height-38) radius:6 color:PH_INK];
    }
    if(_flashTime>_frame.elapsed)[canvas fill:CGRectMake(0,0,_size.width,_size.height) color:0xFFFFFFA8];
}
@end

#endif
