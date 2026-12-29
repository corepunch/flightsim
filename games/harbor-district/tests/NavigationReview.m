#import "Checks.h"
#include <float.h>
#import "Common.h"
#import "../../../sources/input/Input.h"
#import <Metal/Metal.h>
#import <ImageIO/ImageIO.h>

static SKNode *Named(SKScene *hud,NSString *name) {
    SKNode *node=[hud childNodeWithName:[@"//" stringByAppendingString:name]];
    HCheck(node);return node;
}
static CGPoint Fraction(SKScene *hud,CGPoint point) {return PointFractionInRect(point,(CGRect){.size=hud.size});}
static CGPoint MapPoint(SKSpriteNode *chart,CGPoint low,CGPoint high,CGPoint world) {
    return CGPointMake(CGRectGetMinX(chart.frame)+(world.x-low.x)/(high.x-low.x)*chart.size.width,
                       CGRectGetMaxY(chart.frame)-(world.y-low.y)/(high.y-low.y)*chart.size.height);
}
static void Tap(HHUD *hud,CGPoint point) {
    CGPoint fraction=Fraction(hud,point);
    id<ScreenInput> screen=(id<ScreenInput>)hud;
    [screen pointerDown:fraction];[screen pointerUp:fraction];[screen pointerClick:fraction];
}
static NSString *Label(SKScene *hud,NSString *name) {
    SKLabelNode *node=(SKLabelNode *)Named(hud,name);
    return node.attributedText.string?:node.text;
}
static void Save(SCNRenderer *renderer,NSURL *directory,NSString *name,CGSize size) {
    [SCNTransaction flush];
    NSImage *image=[renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    HCheck(bitmap && bitmap.pixelsWide==(NSInteger)size.width && bitmap.pixelsHigh==(NSInteger)size.height);NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck([png writeToURL:[directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]] atomically:YES]);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc>=2);FSSetGame(@"HarborDistrict");
        HCheck([L10n(@"harbor.map.title") isEqual:@"CITY MAP"]);
        ControlState b={.controllerAvailable=YES,.buttonEdges=InputButtonEdgeB};
        ControlState r1={.controllerAvailable=YES,.buttonEdges=InputButtonEdgeRightShoulder};
        HCheck(!HInputToggleMap(b,InputActionBack,NO)&&!HInputToggleMap(b,0,NO));
        HCheck(HInputToggleMap(b,InputActionBack,YES)&&HInputToggleMap(b,0,YES));
        HCheck(HInputToggleMap(r1,0,NO)&&HInputToggleMap(r1,0,YES));
        HCheck(HInputToggleMap((ControlState){0},InputActionBack,NO));
        NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        NSURL *directory=argc>2?[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES]:nil;
        HSurvey *survey=[[HSurvey alloc]initWithDirectory:directory error:nil];HCheck(survey);
        CGPoint low=CGPointMake(survey.city.low.x,survey.city.low.y),high=CGPointMake(survey.city.high.x,survey.city.high.y);
        BOOL gps=[survey.city respondsToSelector:@selector(navigation)]&&survey.city.navigation!=nil;
        SCNScene *scene=[SCNScene scene];SCNNode *camera=[SCNNode node];[scene.rootNode addChildNode:camera];
        WorldScene *worldScene=[[WorldScene alloc]initWithParent:scene.rootNode];
        HSession *session=[[HSession alloc]initWithMapDirectory:directory scene:scene camera:camera parent:scene.rootNode worldScene:worldScene];
        HCheck(session);HHUD *hud=(HHUD *)session.hud;
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];HCheck(renderer.device);
        renderer.scene=scene;renderer.pointOfView=camera;renderer.overlaySKScene=hud;
        const CGSize wide={1280,720},compact={960,720};
        // Let the authored four-second opening hint expire before opening
        // the map. The map brief must recall it without advancing the clock.
        for(int i=0;i<305;i++)@autoreleasepool{[session tick:1.f/60 input:(HarborInput){0} viewport:wide];}
        HCheck(Named(hud,@"HarborHUD:prompt").hidden);
        NSString *clock=[Label(hud,@"HarborHUD:clock") copy];
        simd_float4x4 pose=camera.simdTransform;
        Save(renderer,out,@"street-before-map",wide);
        HCheck(Named(hud,@"HarborMap").children.count==0);
        SKNode *polygons=Named(hud,@"HarborChart:polygons");
        SKNode *radarRoot=polygons.parent;
        HCheck(polygons.children.count>1);
        NSArray<SKShapeNode *> *layers=polygons.children;
        CGPoint center=CGPointMake(session.world.player.position.x-radarRoot.position.x,
                                   -session.world.player.position.y-radarRoot.position.y);
        __block NSUInteger checked=0;
        BOOL decoded=HCityReadChart(survey.city,^(uint32_t rgb,CGPathRef path) {
            HCheck(checked<layers.count);
            SKShapeNode *layer=layers[checked++];
            HCheck([layer isKindOfClass:SKShapeNode.class] && !layer.fillTexture);
            HCheck(layer.hidden == (!layer.path || CGPathIsEmpty(layer.path)));
            if(layer.path) {
                CGRect bounds=CGPathGetBoundingBox(layer.path);
                HCheck(bounds.size.width<546 && bounds.size.height<546);
            }
            // Sample the driving disk in chart metres, including its edge.
            for(int y=-206;y<=206;y+=20)for(int x=-206;x<=206;x+=20) {
                if(x*x+y*y>206*206)continue;
                CGPoint point=CGPointMake(center.x+x,center.y+y);
                HCheck(CGPathContainsPoint(path,NULL,point,NO)==
                       (layer.path && CGPathContainsPoint(layer.path,NULL,point,NO)));
            }
        });
        HCheck(decoded && checked==layers.count);
        Tap(hud,Named(hud,@"HarborRadar").position);HCheck(hud.mapOpen);
        HarborInput disruptive={.move={1,1},.look={1,1},.gas=1,.interact=YES,.togglePhoto=YES,.shutter=YES,.jump=YES};
        [session tick:.1f input:disruptive viewport:wide];HCheck(scene.paused);
        HCheck([Label(hud,@"HarborMap:brief") containsString:@"Talk to Nell"]);
        SKSpriteNode *chart=(SKSpriteNode *)Named(hud,@"HarborMap:chart");
        HCheck(!chart.texture && polygons.parent.parent==chart);
        BOOL fullWidth=NO;
        for(SKShapeNode *layer in layers) {
            HCheck(!layer.hidden && layer.path && !layer.fillTexture);
            fullWidth|=CGPathGetBoundingBox(layer.path).size.width>1000;
        }
        HCheck(fullWidth);
        CGPoint target=CGPointMake(830,360);CGPoint screen=MapPoint(chart,low,high,target);
        Tap(hud,screen);
        HCheck(hud.waypoint&&PointDistance(UnboxPoint(hud.waypoint),target)<.01);
        HCheck(PointDistance(Named(hud,@"HarborMap:waypoint").position,screen)<.01);
        HCheck(!Named(hud,@"HarborMap:objective0").hidden);
        if(gps){
            // No private target comes from a click; this is a real road plan
            // to a personal pin, built after the pointer event on the pause tick.
            [session tick:0 input:(HarborInput){0} viewport:wide];
            HCheck(!Named(hud,@"HarborMap:route").hidden&&[Label(hud,@"HarborMap:route-distance") containsString:@"Road"]);
            __block NSInteger visible=0;[hud enumerateChildNodesWithName:@"//HarborMap:district" usingBlock:^(SKNode *node,BOOL *stop){if(!node.hidden)visible++;}];
            HCheck(visible>=4);
        }
        Save(renderer,out,@"city-map",wide);
        if(gps){
            Tap(hud,MapPoint(chart,low,high,CGPointMake(980,360)));[session tick:0 input:(HarborInput){0} viewport:wide];
            HCheck(Named(hud,@"HarborMap:route").hidden&&[Label(hud,@"HarborMap:route-distance") isEqual:@"No road route"]);
            Save(renderer,out,@"city-map-no-road-route",wide);
            Tap(hud,screen);[session tick:0 input:(HarborInput){0} viewport:wide];HCheck(!Named(hud,@"HarborMap:route").hidden);
        }
        // A magnify keeps the exact position under the pointer. Panning is
        // separate from pin placement, and cursor placement is metre-accurate.
        [(id<ScreenInput>)hud pointerMagnify:log(2) at:Fraction(hud,screen)];
        CGPoint zoomed=MapPoint(chart,low,high,target);
        HCheck(PointDistance(screen,zoomed)<.01||CGRectGetMaxX(chart.frame)>wide.width); // edge clamp is allowed
        Tap(hud,zoomed);HCheck(PointDistance(UnboxPoint(hud.waypoint),target)<.01);
        CGPoint before=UnboxPoint(hud.waypoint),p=chart.position;
        CGPoint at=CGPointMake(CGRectGetMidX(chart.frame),CGRectGetMidY(chart.frame));
        // Use the visible pane centre, not the enlarged chart's off-screen centre.
        at=CGPointMake(fmin(wide.width*.49,fmax(100,at.x)),fmin(wide.height*.7,fmax(100,at.y)));
        id<ScreenInput> input=(id<ScreenInput>)hud;
        [input pointerDown:Fraction(hud,at)];[input pointerDrag:Fraction(hud,PointAdd(at,CGPointMake(-25,15)))];[input pointerUp:Fraction(hud,at)];
        HCheck(PointDistance(UnboxPoint(hud.waypoint),before)<.01);
        HCheck(PointDistance(chart.position,p)>.1);
        [hud moveMapCursor:CGPointMake(-18,10)];[hud confirmMapWaypoint];
        [session tick:0 input:(HarborInput){0} viewport:wide];
        HCheck(PointDistance(UnboxPoint(hud.waypoint),before)>1);
        Save(renderer,out,@"city-map-zoom",wide);
        [session tick:.1f input:disruptive viewport:compact];
        HCheck(scene.paused&&hud.mapOpen&&CGSizeEqualToSize(hud.size,compact));
        // The text must reflow at the new width rather than drawing beyond
        // the safe area with a cached wide attributed/plain layout.
        HCheck(CGRectGetMaxX(Named(hud,@"HarborMap:brief").frame)<=compact.width-12);
        Save(renderer,out,@"city-map-compact",compact);
        for(int i=0;i<60;i++)[session tick:.1f input:disruptive viewport:compact];
        HCheck([Label(hud,@"HarborHUD:clock") isEqual:clock]&&simd_equal(camera.simdTransform.columns[3],pose.columns[3]));
        Tap(hud,Named(hud,@"HarborMap:resume").position);HCheck(!hud.mapOpen);
        [session tick:.1f input:disruptive viewport:wide];
        HCheck(!scene.paused&&[Label(hud,@"HarborHUD:clock") isEqual:clock]&&simd_equal(camera.simdTransform.columns[3],pose.columns[3]));
        HCheck(polygons.parent==radarRoot);
        for(SKShapeNode *layer in layers)if(layer.path)HCheck(CGPathGetBoundingBox(layer.path).size.width<546);
        HCheck(!Named(hud,@"HarborRadar:waypoint").hidden);
        if(gps){
            // Pick an on-road destination again if the cursor pan moved the
            // pin inside a footprint. The radar must use the same path.
            Tap(hud,Named(hud,@"HarborHUD:map-button").position);[session tick:0 input:(HarborInput){0} viewport:wide];
            SKSpriteNode *roadChart=(SKSpriteNode *)Named(hud,@"HarborMap:chart");
            Tap(hud,MapPoint(roadChart,low,high,target));[session tick:0 input:(HarborInput){0} viewport:wide];
            Tap(hud,Named(hud,@"HarborMap:resume").position);[session tick:0 input:(HarborInput){0} viewport:wide];
            HCheck(!Named(hud,@"HarborRadar:route").hidden);
        }
        Save(renderer,out,@"street-with-waypoint",wide);
        // Even a resize between fixed physics ticks must use the new viewport.
        // Leave the waypoint, mission clock and world simulation untouched.
        const CGSize odd={997,713};NSValue *beforeOddPin=[hud.waypoint copy];
        NSString *beforeOddClock=[Label(hud,@"HarborHUD:clock") copy];
        double beforeOddElapsed=session.world.elapsed;
        [session tick:0 input:(HarborInput){0} viewport:odd];
        double expectedWidth=odd.width*720/odd.height;
        HCheck(fabs(hud.size.width-expectedWidth)<=FLT_EPSILON*expectedWidth && hud.size.height==720);
        HCheck(beforeOddPin&&[hud.waypoint isEqual:beforeOddPin]);
        HCheck([Label(hud,@"HarborHUD:clock") isEqual:beforeOddClock] && session.world.elapsed==beforeOddElapsed);
        Save(renderer,out,@"street-odd-resize",odd);
        [session tick:0 input:(HarborInput){0} viewport:wide];
        HCheck(CGSizeEqualToSize(hud.size,wide)&&[hud.waypoint isEqual:beforeOddPin]);
        // Personal pins are separate from the authored objective. Search packs
        // deliberately hide the destination until clues reveal it.
        NSData *pack=[@"[{\"id\":\"nav-search\",\"title\":\"Find the car\",\"steps\":[{\"kind\":\"drive\",\"target\":\"parked-192\",\"search\":[-60,-124.7],\"objective\":\"Search the north curb.\",\"moved\":\"Follow the mark.\"}]}]" dataUsingEncoding:NSUTF8StringEncoding];
        // Quest packs are intentionally startup-only. Use a cold independent
        // session rather than altering the live mission state under test.
        renderer.scene=nil;renderer.overlaySKScene=nil;session=nil;worldScene=nil;scene=nil;camera=nil;hud=nil;
        scene=[SCNScene scene];camera=[SCNNode node];[scene.rootNode addChildNode:camera];
        worldScene=[[WorldScene alloc]initWithParent:scene.rootNode];
        session=[[HSession alloc]initWithMapDirectory:directory scene:scene camera:camera parent:scene.rootNode worldScene:worldScene];
        HCheck(session&&[session loadQuestPack:pack]);hud=(HHUD *)session.hud;
        renderer.scene=scene;renderer.pointOfView=camera;renderer.overlaySKScene=hud;
        Tap(hud,Named(hud,@"HarborHUD:map-button").position);[session tick:0 input:(HarborInput){0} viewport:wide];
        HCheck(hud.mapOpen&&scene.paused&&[Label(hud,@"HarborMap:brief") containsString:@"Search the north curb"]);
        for(int i=0;i<3;i++)HCheck(Named(hud,[NSString stringWithFormat:@"HarborMap:objective%d",i]).hidden);
        if(gps)HCheck(Named(hud,@"HarborMap:route").hidden);
        [hud clearMapWaypoint];HCheck(!hud.waypoint&&Named(hud,@"HarborMap:waypoint").hidden);
        Save(renderer,out,@"city-map-hidden-search",wide);
        if(argc>3){
            // Optional #66 authoring fixture. Show a genuine quest marker on
            // the actual city chart, not an illustrative line or overlay.
            NSData *relay=[NSData dataWithContentsOfFile:@(argv[3])];
            HCheck(relay.length);
            NSArray *missions=[NSJSONSerialization JSONObjectWithData:relay options:0 error:nil];
            simd_float2 pickup;HCheck([missions[0][@"id"] isEqual:@"ridge-relay"]&&HPoint(missions[0][@"steps"][0][@"zone"],&pickup));
            renderer.scene=nil;renderer.overlaySKScene=nil;session=nil;worldScene=nil;scene=nil;camera=nil;hud=nil;
            scene=[SCNScene scene];camera=[SCNNode node];[scene.rootNode addChildNode:camera];
            worldScene=[[WorldScene alloc]initWithParent:scene.rootNode];
            session=[[HSession alloc]initWithMapDirectory:directory scene:scene camera:camera parent:scene.rootNode worldScene:worldScene];
            HCheck(session&&[session loadQuestPack:relay]);hud=(HHUD *)session.hud;
            renderer.scene=scene;renderer.pointOfView=camera;renderer.overlaySKScene=hud;
            Tap(hud,Named(hud,@"HarborHUD:map-button").position);[session tick:0 input:(HarborInput){0} viewport:wide];
            HCheck(Label(hud,@"HarborMap:brief").length&&[Label(hud,@"HarborMap:brief") containsString:@"THE RIDGE RELAY"]);
            SKSpriteNode *relayChart=(SKSpriteNode *)Named(hud,@"HarborMap:chart");
            SKNode *marker=Named(hud,@"HarborMap:objective0");
            HCheck(!marker.hidden&&PointDistance(marker.position,MapPoint(relayChart,low,high,CGPointMake(pickup.x,pickup.y)))<.01);
            if(gps)HCheck(!Named(hud,@"HarborMap:route").hidden&&[Label(hud,@"HarborMap:route-distance") containsString:@"Road"]);
            Save(renderer,out,@"city-map-ridge-relay",wide);
            if(gps){
                // Initialize the review vehicle at the authored pickup, then
                // let the production world start the timed delivery on a real
                // stationary arrival. This capture is the actual game HUD,
                // not an illustration or a route line authored for the test.
                Tap(hud,Named(hud,@"HarborMap:resume").position);[session tick:0 input:(HarborInput){0} viewport:wide];
                HWorld *world=[session valueForKey:@"game"];
                HCar *car=[[HCar alloc]initWithID:@"relay-map-review" position:pickup yaw:0 style:0 model:[HCarModel sedan]];
                car.travelHeight=@([world.city surface:pickup from:nil]);world.cars=@[car];world.npcs=@[];
                [[world valueForKey:@"persistent"] addObject:car.identifier];
                [world.player enter:HActivityDriving vehicle:car.identifier at:pickup];world.cameraYaw=0;
                [session tick:1.f/60 input:(HarborInput){0} viewport:wide];HCheck(world.missions.stepIndex==1&&world.currentCar==car);
                Tap(hud,Named(hud,@"HarborHUD:map-button").position);[session tick:0 input:(HarborInput){0} viewport:wide];
                HCheck(scene.paused&&!Named(hud,@"HarborMap:route").hidden);
                HCheck([Label(hud,@"HarborMap:route-distance") containsString:@"2.3 km"]);
                simd_float2 delivery;HCheck(HPoint(missions[0][@"steps"][1][@"zone"],&delivery));
                HCheck(PointDistance(Named(hud,@"HarborMap:objective0").position,MapPoint(relayChart,low,high,CGPointMake(delivery.x,delivery.y)))<.01);
                Save(renderer,out,@"city-map-ridge-relay-route",wide);
                puts("PASS: actual timed delivery GPS across the ridge highway and suspension bridge.");
            }
            puts("PASS: actual Ridge Relay pickup marker and quest brief on the native city chart.");
        }
        puts("PASS: native pause map recalls expired briefing, accurate point/zoom/drag/cursor, stable waypoint, no clock/input leakage, responsive compact layout and hidden-search target privacy.");
    }
}
