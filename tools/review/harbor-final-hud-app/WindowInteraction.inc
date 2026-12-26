// Isolated hosted QA: exercise the application's public Cocoa event routing and real window,
// never synthetic HSession input or a replacement sim/render loop. Only the owner's window is used.
#import <AppKit/AppKit.h>
#import "../../../plugins/city/tests/Review.h"
#import "../../../plugins/city/render/CityRender.h"
static NSUInteger HXStage,HXPoll;static BOOL HXAction;static NSString *HXLast;
static double HXPaused;static NSString *HXClock;static NSValue *HXPin;
static CGFloat HXChartWidth;static CGSize HXOriginal;
static NSWindow *HXWindow(void){return NSApp.keyWindow?:NSApp.mainWindow;}
static SKNode *HXNode(SKScene*h,NSString*n){return[h childNodeWithName:[@"//" stringByAppendingString:n]];}
static void HXKey(NSString*key,unsigned short code){dispatch_async(dispatch_get_main_queue(),^{
 NSWindow*w=HXWindow();ReviewRequire(w.windowNumber>0&&w.visible,@"owned input window");
 for(NSNumber*down in @[@YES,@NO]){
   NSEvent*e=[NSEvent keyEventWithType:down.boolValue?NSEventTypeKeyDown:NSEventTypeKeyUp
    location:NSZeroPoint modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber
    context:nil characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:code];[NSApp postEvent:e atStart:NO];
 }
});}
static void HXTap(CGPoint p,CGSize canvas){ReviewRequire(canvas.width>0&&canvas.height>0,@"native logical size");
 CGPoint f=CGPointMake(p.x/canvas.width,p.y/canvas.height);ReviewRequire(f.x>0&&f.x<1&&f.y>0&&f.y<1,@"real input is in the pane");
 dispatch_async(dispatch_get_main_queue(),^{NSWindow*w=HXWindow();NSView*v=w.contentView;NSPoint inView=NSMakePoint(f.x*v.bounds.size.width,(v.isFlipped?1-f.y:f.y)*v.bounds.size.height);
 NSPoint q=[v convertPoint:inView toView:nil];
 for(NSNumber*down in @[@YES,@NO]){NSEvent*e=[NSEvent mouseEventWithType:down.boolValue?NSEventTypeLeftMouseDown:NSEventTypeLeftMouseUp
    location:q modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:1 pressure:down.boolValue?1:0];
    [NSApp postEvent:e atStart:NO];}
 });}
static CGPoint HXBeforeDrag;
static void HXDrag(void){dispatch_async(dispatch_get_main_queue(),^{
 NSWindow*w=HXWindow();NSView*v=w.contentView;
 NSPoint start=[v convertPoint:NSMakePoint(v.bounds.size.width*.52,v.bounds.size.height*.52) toView:nil];
 NSPoint end=NSMakePoint(start.x+44,start.y+28);
 NSEventType types[]={NSEventTypeLeftMouseDown,NSEventTypeLeftMouseDragged,NSEventTypeLeftMouseUp};
 for(NSUInteger i=0;i<3;i++){
  NSEvent*e=[NSEvent mouseEventWithType:types[i] location:i?end:start modifierFlags:0
   timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber
   context:nil eventNumber:0 clickCount:1 pressure:i<2?1:0];
  [NSApp postEvent:e atStart:NO];
 }
});}
static void HXResize(CGSize size){dispatch_async(dispatch_get_main_queue(),^{[HXWindow() setContentSize:size];});}
static CGPoint HXMapPoint(SKSpriteNode*chart,id<HCity>city,CGPoint target){simd_float2 lo=city.low,hi=city.high;
 return CGPointMake(CGRectGetMinX(chart.frame)+(target.x-lo.x)/(hi.x-lo.x)*chart.size.width,CGRectGetMaxY(chart.frame)-(target.y-lo.y)/(hi.y-lo.y)*chart.size.height);}
static NSString *HXLabel(SKScene*h,NSString*n){SKLabelNode *l=(id)HXNode(h,n);return l.attributedText.string?:l.text;}
static BOOL HXCapture(NSString*name,HSession*s,SceneKitRefresh*r){
 NSString*folder=@(getenv("HARBOR_WINDOW_INTERACTION"));NSString*p=[folder stringByAppendingPathComponent:name];
 if(![HXLast isEqual:name]){HXLast=[name copy];
   HHUD*h=(id)s.hud;SKNode*route=HXNode(h,@"HarborMap:route");NSValue*pin=h.waypoint; CGPoint q=pin?UnboxPoint(pin):CGPointZero;
   NSDictionary*d=@{@"name":name,@"renderWidth":@(r.viewSize.width),@"renderHeight":@(r.viewSize.height),@"hudWidth":@(h.size.width),@"hudHeight":@(h.size.height),
    @"mapOpen":@(h.mapOpen),@"hasPin":@(pin!=nil),@"pinX":@(q.x),@"pinY":@(q.y),@"route":@(route&&!route.hidden),@"clock":HXLabel(h,@"HarborHUD:clock")?:@"",
    @"elapsed":@(s.world.elapsed),@"activeCars":@(s.world.cars.count),@"activeNPCs":@(s.world.npcs.count)};
   ReviewRequire([[NSJSONSerialization dataWithJSONObject:d options:0 error:NULL] writeToFile:[p stringByAppendingString:@".json"] atomically:YES],@"save input result");
   dispatch_async(dispatch_get_main_queue(),^{NSWindow*w=HXWindow();ReviewRequire(w.visible&&w.windowNumber>0,@"real selected window");NSDictionary *win=@{@"id":@(w.windowNumber),@"outerW":@(w.frame.size.width),@"outerH":@(w.frame.size.height),@"scale":@(w.backingScaleFactor),@"contentW":@(w.contentView.bounds.size.width),@"contentH":@(w.contentView.bounds.size.height)}; ReviewRequire([[NSJSONSerialization dataWithJSONObject:win options:0 error:NULL] writeToFile:[p stringByAppendingString:@".want"] atomically:YES],@"write owned window witness");});
   return NO;
 }
 return [NSFileManager.defaultManager fileExistsAtPath:[p stringByAppendingString:@".seen"]];
}
static void HXNext(void){HXAction=NO;HXPoll=0;HXStage++;}
static void HQInteraction(HSession*s,SceneKitRefresh*r){
 if(!getenv("HARBOR_WINDOW_INTERACTION")||HXStage>10)return;
 HHUD*h=(id)s.hud;SKSpriteNode*chart=(id)HXNode(h,@"HarborMap:chart");const CGSize odd={837,547},compact={800,600};CGPoint target=CGPointMake(830,360);
 ReviewRequire(++HXPoll<1900,@"actual AppKit interaction or pixel capture timed out");
 switch(HXStage){
 case 0:
  if(HXPoll<120||!s.world.npcs.count||!s.world.cars.count||![(LCCityScenery*)r.worldScene.renderer buildingsReady])return;
  HXOriginal=r.viewSize;if(HXCapture(@"street-normal",s,r)){HXNext();HXKey(@"m",46);}return;
 case 1:
  if(!h.mapOpen||!chart||!r.scene.paused)return;
  if(!HXAction){HXAction=YES;HXPaused=s.world.elapsed;HXClock=[HXLabel(h,@"HarborHUD:clock") copy];}
  if(HXCapture(@"real-keyboard-map",s,r)){HXNext();HXTap(HXMapPoint(chart,s.world.city,target),h.size);}return;
 case 2:{
  SKNode*route=HXNode(h,@"HarborMap:route");if(!h.waypoint||!route||route.hidden)return;CGPoint q=UnboxPoint(h.waypoint);
  ReviewRequire(hypot(q.x-target.x,q.y-target.y)<3&&[HXLabel(h,@"HarborMap:route-distance") containsString:@"Road"],@"native pointer created the real road waypoint");
  ReviewRequire(s.world.elapsed==HXPaused&&[HXLabel(h,@"HarborHUD:clock") isEqual:HXClock],@"paused simulation untouched by pointer");
  HXPin=[h.waypoint copy];HXChartWidth=chart.size.width;if(HXCapture(@"real-pointer-waypoint",s,r)){HXNext();HXKey(@"\t",48);}return;}
 case 3:
  if(chart.size.width<=HXChartWidth+1)return;ReviewRequire([h.waypoint isEqual:HXPin]&&s.world.elapsed==HXPaused,@"live zoom keeps the pin and clock");
  if(HXCapture(@"native-map-zoom",s,r)){HXBeforeDrag=chart.position;HXNext();HXDrag();}return;
 case 4:
  if(!HXAction){
   if(hypot(chart.position.x-HXBeforeDrag.x,chart.position.y-HXBeforeDrag.y)<2)return;
   ReviewRequire([h.waypoint isEqual:HXPin]&&s.world.elapsed==HXPaused,@"map drag keeps pin and clock");
   if(HXCapture(@"native-map-drag",s,r)){HXAction=YES;HXResize(odd);}return;
  }
  if(!CGSizeEqualToSize(r.viewSize,odd))return;
  if(fabs(h.size.width-odd.width*720/odd.height)>.00025||h.size.height!=720)return;
  ReviewRequire([h.waypoint isEqual:HXPin]&&[HXLabel(h,@"HarborHUD:clock")isEqual:HXClock]&&s.world.elapsed==HXPaused,@"actual odd resize preserved route, pin and simulation");
  if(HXCapture(@"native-odd-map",s,r)){HXNext();HXResize(HXOriginal);}return;
 case 5:
  if(!CGSizeEqualToSize(r.viewSize,HXOriginal)||!h.mapOpen||!HXNode(h,@"HarborMap:resume"))return;
  // Before the existing paused game tick, the renderer may already have the new viewport
  // while the actual HUD still has the OLD 837:547 canvas. Require the real restored HUD,
  // as case 4 does for the reverse resize; no time advance or forced layout.
  if(fabs(h.size.width-HXOriginal.width*720/HXOriginal.height)>.00025||h.size.height!=720)return;
  ReviewRequire([h.waypoint isEqual:HXPin]&&s.world.elapsed==HXPaused&&[HXLabel(h,@"HarborHUD:clock")isEqual:HXClock],@"restored actual HUD keeps the real pin, clock and pause");
  if(HXCapture(@"native-map-restored",s,r)){HXNext();HXTap(HXNode(h,@"HarborMap:resume").position,h.size);}return;
 case 6:
  if(h.mapOpen||r.scene.paused||s.world.elapsed<=HXPaused)return;
  ReviewRequire([h.waypoint isEqual:HXPin]&&HXNode(h,@"HarborRadar:waypoint")&&!HXNode(h,@"HarborRadar:waypoint").hidden,@"real resume click and persisted radar waypoint");
  if(HXCapture(@"real-resume-street",s,r)){HXNext();HXResize(odd);}return;
 case 7:
  if(!CGSizeEqualToSize(r.viewSize,odd)||fabs(h.size.width-odd.width*720/odd.height)>.00025)return;
  ReviewRequire([h.waypoint isEqual:HXPin]&&!h.mapOpen,@"unpaused native resize preserves player pin");
  if(HXCapture(@"native-odd-street",s,r)){HXNext();HXResize(compact);}return;
 case 8:
  if(!CGSizeEqualToSize(r.viewSize,compact))return;
  HXNext();HXKey(@"m",46);return;
 case 9:
  if(!h.mapOpen||!r.scene.paused||fabs(h.size.width-960)>.00025)return;
  ReviewRequire([h.waypoint isEqual:HXPin]&&CGRectGetMaxX(HXNode(h,@"HarborMap:brief").frame)<=948,@"compact map keeps pin and fits briefing");
  if(HXCapture(@"native-compact-reopen",s,r)){HXNext();HXTap(HXNode(h,@"HarborMap:resume").position,h.size);}return;
 case 10:
  if(h.mapOpen||r.scene.paused)return;
  ReviewRequire([h.waypoint isEqual:HXPin],@"second map close preserves waypoint");
  if(HXCapture(@"native-compact-resume",s,r)){HXNext();printf("PASS actual Cocoa keyboard, button routing, road waypoint, zoom, drag, repeated map and compact resume\n");fflush(stdout);dispatch_async(dispatch_get_main_queue(),^{[NSApp terminate:nil];});}return;
 }
}
