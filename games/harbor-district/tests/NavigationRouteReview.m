#import "Checks.h"
static NSArray *P(int x,int z,int y){return @[@(x),@(z),@(y)];}
static NSDictionary *E(NSString *name,float speed,NSArray *points,NSArray *next){return @{@"name":name,@"speed":@(speed),@"points":points,@"next":next};}
static LCCityNavigation *Map(NSArray *edges){return [[LCCityNavigation alloc]initWithJSON:@{@"version":@1,@"edges":edges,@"districts":@[@{@"name":@"Harbor",@"bounds":@[@-100,@-100,@100,@100]}]} limit:(simd_float2){1000,1000} error:nil];}
static HNavigationRoute *Route(LCCityNavigation *map,simd_float3 a,simd_float3 b){return [map routeFrom:a yaw:nil to:b allowOtherDestinationLevel:NO];}
static void IndexLimits(void) {
    // The first edge can reach the last representable edge in this survey.
    // The intermediate edges are too far from both projections.
    NSMutableArray *edges=[NSMutableArray arrayWithObject:E(@"start",10,@[P(-80,0,0),P(-1,0,0)],@[@[@15999,@0]])];
    NSDictionary *other=E(@"other",10,@[P(0,600,0),P(10,600,0)],@[]);
    while (edges.count<15999) [edges addObject:other];
    [edges addObject:E(@"end",10,@[P(1,0,0),P(80,0,0)],@[])];
    HNavigationRoute *route=Route(Map(edges),(simd_float3){-75,0,0},(simd_float3){75,0,0});
    HCheck([route.road isEqual:@"end"] && fabsf(route.metres-150)<.001f);
    [edges addObject:other];
    HCheck(!Map(edges));
}

static void Grade(void){
    // Unrelated perpendicular roads overlap in X/Z, but never share a node.
    LCCityNavigation *map=Map(@[E(@"ground",10,@[P(-80,0,0),P(0,0,0),P(80,0,0)],@[]),
                               E(@"deck",20,@[P(0,-80,10),P(0,0,10),P(0,80,10)],@[])]);
    HCheck(map);HCheck([[map districtAt:(simd_float2){0,0}] isEqual:@"Harbor"]);
    HCheck(!Route(map,(simd_float3){-50,0,0},(simd_float3){0,10,50}));
    HNavigationRoute *ground=Route(map,(simd_float3){0,0,0},(simd_float3){60,0,0});HCheck(ground&&fabsf(ground.metres-60)<.01f);
    HNavigationRoute *deck=Route(map,(simd_float3){0,10,0},(simd_float3){0,10,60});HCheck(deck&&fabsf(deck.metres-60)<.01f);
    HCheck(!Route(map,(simd_float3){0,5,0},(simd_float3){60,0,0}));
    HCheck(!Route(map,(simd_float3){0,10,-55},(simd_float3){0,0,55}));
    // A personal pin can choose the only overhead road when there is no
    // ground road there. An objective's explicit ground level cannot.
    HNavigationRoute *flexible=[map routeFrom:(simd_float3){0,10,-55} yaw:nil to:(simd_float3){0,0,55} allowOtherDestinationLevel:YES];
    HCheck(flexible&&fabsf(flexible.goalLevelDelta-10)<.01f);
    HCheck(!Route(map,(simd_float3){0,0,0},(simd_float3){-300,0,200}));
    HCheck(!Map(@[E(@"ground",10,@[P(-80,0,0),P(0,0,0)],@[@[@1,@0]]),E(@"deck",20,@[P(0,0,10),P(0,80,10)],@[])]));
}
static void DirectionAndTime(void){
    // A slightly longer fast route is less time than the direct slow lane.
    LCCityNavigation *map=Map(@[E(@"entry",10,@[P(-90,0,0),P(-40,0,0)],@[@[@1,@2],@[@2,@2]]),
        E(@"slow",3,@[P(-40,0,0),P(40,0,0)],@[@[@3,@2]]),
        E(@"express",20,@[P(-40,0,0),P(-40,60,0),P(40,60,0),P(40,0,0)],@[@[@3,@2]]),
        E(@"destination",10,@[P(40,0,0),P(90,0,0)],@[])]);
    HCheck(map);HNavigationRoute *route=Route(map,(simd_float3){-88,0,0},(simd_float3){88,0,0});
    HCheck(route&&route.metres>280&&route.seconds<30);
    const simd_float3 *p=route.points.bytes;BOOL highway=NO;for(NSUInteger i=0;i<route.points.length/sizeof(*p);i++)highway|=p[i].z>50;
    HCheck(highway&&!Route(map,(simd_float3){88,0,0},(simd_float3){-88,0,0}));
    // No false route through a missing index or zero-length segment.
    HCheck(!Map(@[E(@"bad",10,@[P(0,0,0),P(0,0,0)],@[])]));
    HCheck(!Map(@[E(@"bad",10,@[P(0,0,0),P(30,0,0)],@[@[@42,@0]])]));
}

@interface SpyNavigation : NSObject<HNavigation>
@property(nonatomic) NSInteger calls;
@end
@implementation SpyNavigation
- (NSArray *)districts{return @[];}
- (NSString *)districtAt:(simd_float2)p{return @"Market";}
- (HNavigationRoute *)routeFrom:(simd_float3)a yaw:(NSNumber *)yaw to:(simd_float3)b allowOtherDestinationLevel:(BOOL)allowOtherLevel {
    _calls++;return [HNavigationRoute new];
}
@end
static void Guide(void){
    SpyNavigation *nav=[SpyNavigation new];HNavigationGuide *guide=[[HNavigationGuide alloc]initWithNavigation:nav];
    simd_float3 start={0,0,0},end={100,0,200};
    [guide updateFrom:start yaw:0 driving:NO to:end active:YES personal:NO];HNavigationRoute *original=guide.route;HCheck(nav.calls==1&&original&&guide.hasDestination);
    [guide updateFrom:start+(simd_float3){7,0,0} yaw:0 driving:NO to:end+(simd_float3){3,0,0} active:YES personal:NO];HCheck(nav.calls==1&&guide.route==original);
    [guide updateFrom:start+(simd_float3){8,0,0} yaw:0 driving:NO to:end active:YES personal:NO];HCheck(nav.calls==2);
    [guide updateFrom:start+(simd_float3){8,1.3,0} yaw:0 driving:NO to:end active:YES personal:NO];HCheck(nav.calls==3);
    [guide updateFrom:start+(simd_float3){8,1.3,0} yaw:0 driving:YES to:end active:YES personal:NO];HCheck(nav.calls==4);
    [guide updateFrom:start+(simd_float3){8,1.3,0} yaw:M_PI_2 driving:YES to:end active:YES personal:NO];HCheck(nav.calls==5);
    [guide updateFrom:start yaw:0 driving:NO to:end active:NO personal:NO];HCheck(!guide.hasDestination&&!guide.route&&!guide.district&&nav.calls==5);
    [guide updateFrom:start yaw:0 driving:NO to:end active:YES personal:YES];HCheck(guide.personal&&guide.route&&nav.calls==6);
    [guide updateFrom:start yaw:0 driving:NO to:end+(simd_float3){.5,0,0} active:YES personal:YES];HCheck(nav.calls==7);
    [guide updateFrom:start yaw:0 driving:NO to:(simd_float3){150,NAN,200} active:YES personal:YES];
    HCheck(guide.hasDestination&&guide.personal&&!guide.route&&nav.calls==7);
    puts("PASS: route cache, grade/heading resnap, instant hidden-goal invalidation and personal pin changes.");
}

static BOOL NearRoute(HNavigationRoute *route,simd_float2 point,float radius) {
    const simd_float3 *p=route.points.bytes;
    for(NSUInteger i=0;i<route.points.length/sizeof(*p);i++)if(simd_distance((simd_float2){p[i].x,p[i].z},point)<radius)return YES;
    return NO;
}
static void RouteSurface(LCCityMap *city,HNavigationRoute *route,BOOL highway) {
    HCheck(route&&route.seconds>0&&route.metres>0&&route.points.length>=2*sizeof(simd_float3));
    const simd_float3 *p=route.points.bytes;NSUInteger count=route.points.length/sizeof(*p);
    float length=0,covered=0,elevated=0,heightError=0;
    for(NSUInteger i=0;i<count;i++){
        simd_float2 q={p[i].x,p[i].z};float bed=[city bed:q],surface=[city surface:q from:@(p[i].y)];
        heightError=fmaxf(heightError,fabsf(surface-p[i].y));
        if(i){float step=simd_distance(p[i-1],p[i]);length+=step;HCheck(step<15);if(bed-p[i].y>5)covered+=step;if(p[i].y-bed>4)elevated+=step;}
    }
    HCheck(fabsf(length-route.metres)<.5f&&heightError<2.25f);
    if(highway)HCheck(covered>500&&elevated>200);
    printf("road=%s distance=%.1fm estimate=%.1fs covered=%.1fm elevated=%.1fm height_error=%.2fm access=%.1f/%.1fm\n",
           route.road.UTF8String,length,route.seconds,covered,elevated,heightError,route.startAccess,route.goalAccess);
}
static void RealCity(void) {
    LCCityMap *city=HTestCity();id<HNavigation> map=city.navigation;
    HCheck(map&&map.districts.count>=10);
    const simd_float2 west={-788.1,-900.94},east={828.25,-391.03};
    simd_float3 a={west.x,[city surface:west from:nil],west.y},b={east.x,[city surface:east from:nil],east.y};
    CFAbsoluteTime before=CFAbsoluteTimeGetCurrent();
    HNavigationRoute *out=[map routeFrom:a yaw:@0 to:b allowOtherDestinationLevel:NO];
    double milliseconds=(CFAbsoluteTimeGetCurrent()-before)*1000;
    HCheck(out.metres>2200&&out.metres<2500&&out.seconds<180&&out.startAccess<8&&out.goalAccess<8);
    RouteSurface(city,out,YES);
    HNavigationRoute *back=[map routeFrom:b yaw:@0 to:a allowOtherDestinationLevel:NO];RouteSurface(city,back,YES);
    HCheck(back.metres>2200&&back.metres<2550);
    // Enter and leave by the actual one-way East Local ramp directions.
    simd_float2 ridge={500,-968},local={650,-820},merge={810,-968};
    HCheck([city deck:ridge]&&[city deck:merge]);
    simd_float3 c={ridge.x,[city deck:ridge].floatValue,ridge.y},d={local.x,[city surface:local from:nil],local.y},e={merge.x,[city deck:merge].floatValue,merge.y};
    HNavigationRoute *exit=[map routeFrom:c yaw:@(M_PI_2) to:d allowOtherDestinationLevel:NO];
    HNavigationRoute *enter=[map routeFrom:d yaw:@0 to:e allowOtherDestinationLevel:NO];
    HCheck(exit&&NearRoute(exit,(simd_float2){600,-950},12));RouteSurface(city,exit,NO);
    HCheck(enter&&NearRoute(enter,(simd_float2){698,-947},12));RouteSurface(city,enter,NO);
    HCheck(![map routeFrom:a yaw:nil to:(simd_float3){980,0,360} allowOtherDestinationLevel:YES]);
    HCheck(![map routeFrom:(simd_float3){a.x,a.y+40,a.z} yaw:nil to:b allowOtherDestinationLevel:NO]);
    printf("PASS: actual Port Fortune source layers/ramp directions and both highway routes, %.3fms route query.\n",milliseconds);
}
static void VisibleTargetHeight(void) {
    HWorld *world=HTestWorld();
    NSData *pack=[@"[{\"id\":\"grade-nav\",\"title\":\"Grade\",\"steps\":[{\"kind\":\"drive\",\"target\":\"parked-0\",\"objective\":\"Marked car\"}]}]" dataUsingEncoding:NSUTF8StringEncoding];
    HCheck([world installQuestPack:pack error:nil]);
    HCar *car=nil;
    for(HCar *c in world.cars)if([c.identifier isEqual:@"parked-0"]){car=c;break;}
    HCheck(car);car.position=(simd_float2){918,-700};car.travelHeight=@10.5;
    HCheck(world.targets.count==1&&fabsf([world heightForVisibleTarget:car.position]-10.5f)<.1f);
    HCheck(isnan(([world heightForVisibleTarget:(simd_float2){918,-685}])));
    world=HTestWorld();
    NSData *search=[@"[{\"id\":\"hidden-nav\",\"title\":\"Search\",\"steps\":[{\"kind\":\"drive\",\"target\":\"parked-192\",\"search\":[-60,-124.7],\"objective\":\"Search\"}]}]" dataUsingEncoding:NSUTF8StringEncoding];
    HCheck([world installQuestPack:search error:nil]&&world.targets.count==0);
    HCheck(isnan(([world heightForVisibleTarget:(simd_float2){-60,-124.7}])));
    puts("PASS: visible objective car uses its actual deck; hidden search provides no navigation altitude.");
}
int main(void){@autoreleasepool{IndexLimits();Grade();DirectionAndTime();Guide();RealCity();VisibleTargetHeight();}return 0;}
