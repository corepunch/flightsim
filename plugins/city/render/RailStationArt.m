#import "CityRender.h"
#import "../../buildings/src/LCBuilding.h"

typedef struct { simd_float2 center; simd_float3 along,across; float height; } StationFrame;
static const float Mezzanine = 4.66f;

static simd_float3 StationPoint(StationFrame f,float x,float y,float z) {
    return LCAtHeight(f.center,y)+f.across*x+f.along*z;
}

static void StationBox(LCRailSteelwork *steel,simd_float3 p,simd_float3 axis,simd_float3 size,
                       LCRailFinish slot,simd_int3 divisions,BOOL overhead) {
    [steel box:p along:axis size:size slot:slot divisions:divisions capped:YES overhead:overhead];
}

static void StationPlate(LCRailSteelwork *steel,LCMeshBatch *batch,simd_float3 first,simd_float3 right,
                         float width,int count,simd_float3 translation) {
    simd_float3 up = {0,1,0}, forward = simd_cross(right,up);
    [steel repeat:count translation:translation build:^{
        StationBox(steel,first,forward,(simd_float3){width+.06f,width/4+.06f,.22f},LCRailGreen,(simd_int3){1,1,1},NO);
    }];
    for (int side=-1;side<=1;side+=2) {
        simd_float3 n = forward*side, start = first+n*.117f;
        simd_float3 w = right*(side*width/2), h = up*(width/8);
        for (int i=0;i<count;++i) {
            simd_float3 p = start+translation*i;
            [batch vertex:p-w-h normal:n uv:(simd_float2){0,1} light:1];
            [batch vertex:p+w-h normal:n uv:(simd_float2){1,1} light:1];
            [batch vertex:p+w+h normal:n uv:(simd_float2){1,0} light:1];
            [batch vertex:p-w+h normal:n uv:(simd_float2){0,0} light:1];
            [batch quad:0];
        }
    }
}

static void StationPlatform(StationFrame f,NSDictionary *deck,NSDictionary *access,LCRailSteelwork *steel,LCMeshBatch *signs) {
    float start = [deck[@"start"] floatValue], end = [deck[@"end"] floatValue], x = [deck[@"offset"] floatValue];
    float width = [deck[@"width"] floatValue], side = x>0 ? 1 : -1;
    float y = f.height+1.02f, edge = x+side*(width/2-.02f), middle = (start+end)/2;
    simd_float3 (^point)(float,float,float) = ^simd_float3(float a,float b,float c) { return StationPoint(f,a,b,c); };
    StationBox(steel,point(x,y-.19f,middle),f.along,(simd_float3){width,.38f,end-start},LCRailBoards,(simd_int3){2,1,22},YES);
    if ([deck[@"tactile"] boolValue]) {
        StationBox(steel,point(x-side*(width/2-.23f),y+.012f,middle),f.along,
                   (simd_float3){.46f,.03f,end-start},LCRailTactile,(simd_int3){1,1,18},NO);
    }
    StationBox(steel,point(x-side*(width/2-.02f),y-.23f,middle),f.along,
               (simd_float3){.055f,.34f,end-start},LCRailCream,(simd_int3){1,1,18},NO);
    float gapStart=[access[@"upperEnd"] floatValue],gapEnd=[access[@"landingEnd"] floatValue];
    if(access){
        // Keep the actual outer guardrail continuous except at the fitted
        // new landing opening, terminating on real posts on both sides.
        [steel repeat:2 translation:(simd_float3){0,.91f,0} build:^{
            [steel beam:point(edge,y+.23f,start) to:point(edge,y+.23f,gapStart) width:.07f depth:.08f
                    slot:LCRailGreen segments:1 capped:YES overhead:NO];
            [steel beam:point(edge,y+.23f,gapEnd) to:point(edge,y+.23f,end) width:.07f depth:.08f
                    slot:LCRailGreen segments:1 capped:YES overhead:NO];
        }];
    }else{
        [steel repeat:2 translation:(simd_float3){0,.91f,0} build:^{
            [steel beam:point(edge,y+.23f,start) to:point(edge,y+.23f,end) width:.07f depth:.08f
                    slot:LCRailGreen segments:1 capped:YES overhead:NO];
        }];
    }
    int bays = MAX(1,(int)ceilf((end-start)/5));
    float pitch = (end-start)/bays;
    simd_float3 spacing = f.along*pitch;
    BOOL sheltered = [deck[@"shelter"] boolValue] && bays>2;
    int shortPosts = sheltered ? 2 : bays+1;
    float postSpacing = (end-start)/(shortPosts-1);
    void (^post)(float,float) = ^(float z,float h) {
        StationBox(steel,point(edge,y+h/2,z),f.along,(simd_float3){.15f,h,.15f},LCRailCream,(simd_int3){1,3,1},NO);
    };
    [steel repeat:shortPosts translation:f.along*postSpacing build:^{ post(start,1.16f); }];
    if(access){
        for(int i=0;i<bays;i++){
            float z=start+(i+.5f)*pitch;
            if(z>gapStart-.08f&&z<gapEnd+.08f)continue;
            StationBox(steel,point(edge,y+.58f,z),f.along,
                       (simd_float3){.07f,1.16f,.07f},LCRailGreen,(simd_int3){1,1,1},NO);
        }
        post(gapStart,1.16f);post(gapEnd,1.16f);
    }else{
        [steel repeat:bays translation:spacing build:^{
            StationBox(steel,point(edge,y+.58f,start+pitch/2),f.along,
                       (simd_float3){.07f,1.16f,.07f},LCRailGreen,(simd_int3){1,1,1},NO);
        }];
    }
    if (sheltered) {
        float z = start+pitch;
        [steel repeat:bays-1 translation:spacing build:^{
            float inner = x-side*(width/2+.18f);
            post(z,2.86f);
            [steel beam:point(edge,y+2.01f,z) to:point(x,y+2.78f,z) width:.11f depth:.14f
                    slot:LCRailCream segments:1 capped:YES overhead:NO];
            [steel beam:point(edge+side*.25f,y+2.78f,z) to:point(inner,y+2.78f,z) width:.13f depth:.16f
                    slot:LCRailCream segments:1 capped:NO overhead:NO];
            simd_float3 lamp = point(x,y+2.65f,z);
            StationBox(steel,lamp,f.along,(simd_float3){.24f,.12f,1.63f},LCRailGreen,(simd_int3){1,1,1},NO);
            StationBox(steel,lamp-(simd_float3){0,.075f,0},f.along,
                       (simd_float3){.17f,.05f,1.48f},LCRailDiffuser,(simd_int3){1,1,1},NO);
        }];
        [steel repeat:bays/3 translation:spacing*3 build:^{
            StationBox(steel,point(edge+side*.095f,y+1.18f,z+pitch/2),f.along,
                       (simd_float3){.08f,2.24f,pitch},LCRailTile,(simd_int3){1,2,2},NO);
        }];
        float half = width/2+.25f, length = end-start-2*pitch+.42f, bottom = y+2.87f;
        [steel repeat:2 translation:f.across*(2*half) build:^{
            StationBox(steel,point(x-half,bottom-.05f,middle),f.along,
                       (simd_float3){.13f,.21f,length},LCRailGreen,(simd_int3){1,1,bays},NO);
        }];
        for (int sign=-1;sign<=1;sign+=2) {
            [steel beam:point(x+sign*half,bottom,middle) to:point(x,bottom+.23f,middle) width:length depth:.10f
                    slot:LCRailRoof segments:2 capped:YES overhead:NO];
        }
        StationBox(steel,point(x,bottom+.20f,middle),f.along,
                   (simd_float3){.16f,.17f,length},LCRailCream,(simd_int3){1,1,1},NO);
    }
    int count = MAX(1,(int)((end-start)/22));
    float interval = (end-start)/count, plateWidth = fminf(3.2f,interval);
    simd_float3 bracket = f.along*(plateWidth*.41f);
    simd_float3 first = point(edge+side*.045f,y+1.87f,start+interval/2);
    simd_float3 signSpacing = f.along*interval;
    [steel repeat:count translation:signSpacing build:^{
        [steel repeat:2 translation:bracket*2 build:^{
            StationBox(steel,first-bracket-(simd_float3){0,.40f,0},f.along,
                       (simd_float3){.066f,.88f,.07f},LCRailGreen,(simd_int3){1,1,1},NO);
        }];
    }];
    StationPlate(steel,signs,first,f.along*side,plateWidth,count,signSpacing);
}

static void StationFlight(NSDictionary *stair,LCRailSteelwork *steel,LCMeshBatch *signs) {
    simd_float2 low = LCJSONRenderPoint(stair[@"low"]), delta = LCJSONRenderPoint(stair[@"high"])-low;
    float run = simd_length(delta), width = [stair[@"width"] floatValue];
    simd_float2 u = delta/run;
    simd_float3 forward = LCAtHeight(u,0), side = {u.y,0,-u.x};
    simd_float3 origin = LCAtHeight(low,.13f);
    float rise = Mezzanine-origin.y;
    const int steps = 24;
    simd_float3 (^step)(float,float,float) = ^simd_float3(float x,float t,float clearance) {
        return origin+forward*(run*t)+side*x+(simd_float3){0,rise*t+clearance,0};
    };
    float tread = run/steps, riser = rise/steps;
    simd_float3 advance = forward*tread+(simd_float3){0,riser,0};
    [steel repeat:steps translation:advance build:^{
        StationBox(steel,origin+advance/2,forward,(simd_float3){width,riser,tread},LCRailTread,(simd_int3){1,1,1},NO);
    }];
    float wallLength = fminf(4.4f,run*.48f);
    simd_float3 wall = origin+forward*(run-wallLength/2);
    StationBox(steel,wall+(simd_float3){0,1.04f,0},forward,
               (simd_float3){width-.08f,1.94f,wallLength},LCRailWall,(simd_int3){1,3,4},NO);
    const float base = .05f, cap = 2.04f;
    [steel repeat:2 translation:(simd_float3){0,cap-base,0} build:^{
        StationBox(steel,wall+(simd_float3){0,base,0},forward,
                   (simd_float3){width,.16f,wallLength},LCRailGreen,(simd_int3){1,1,1},NO);
    }];
    [steel repeat:2 translation:side*width build:^{
        float edge = -width/2, column = Mezzanine-cap-origin.y;
        StationBox(steel,step(edge,1,-column/2)-forward*.09f,forward,
                   (simd_float3){.17f,column,.18f},LCRailGreen,(simd_int3){1,3,1},NO);
        [steel beam:step(edge,0,-.09f) to:step(edge,1,-.09f) width:.16f depth:.35f slot:LCRailGreen segments:6 capped:YES overhead:NO];
        [steel beam:step(edge,0,1.04f) to:step(edge,1,1.04f) width:.09f depth:.09f slot:LCRailCream segments:6 capped:YES overhead:NO];
        [steel beam:step(edge,.01f,.47f) to:step(edge,.99f,.47f) width:.05f depth:.79f slot:LCRailRoof segments:5 capped:YES overhead:NO];
        [steel beam:step(edge,0,2.88f) to:step(edge,1,2.88f) width:.14f depth:.18f slot:LCRailGreen segments:5 capped:YES overhead:NO];
        simd_float3 first = step(edge,.035f,1.44f), last = step(edge,.99f,1.44f);
        [steel repeat:4 translation:(last-first)/3 build:^{
            StationBox(steel,first,forward,(simd_float3){.12f,2.88f,.12f},LCRailGreen,(simd_int3){1,3,1},NO);
        }];
    }];
    [steel beam:step(0,0,2.96f) to:step(0,1,2.96f) width:width+.45f depth:.095f slot:LCRailRoof segments:5 capped:YES overhead:NO];
    float plateWidth = width+.27f;
    StationPlate(steel,signs,step(0,0,2.91f-plateWidth/8)-forward*.14f,-side,plateWidth,1,(simd_float3){0});
}

// Only the explicitly cooked, portal-fitted side landings use this geometry.
// This does not register player navigation, collision decks or new rail stops.
static NSDictionary *StationAccess(NSDictionary *station,float height) {
    id data=station[@"sideAccess"];
    if(![data isKindOfClass:NSDictionary.class])return nil;
    NSDictionary *a=data;
    for(NSString *key in @[@"outerInner",@"outerEdge",@"lowerStart",@"lowerEnd",@"innerEdge",@"entry",
        @"upperStart",@"upperEnd",@"landingEnd",@"stairCenter",@"stairWidth",@"rises"])
        if(![a[key] isKindOfClass:NSNumber.class]||!isfinite([a[key] floatValue]))return nil;
    float outerInner=[a[@"outerInner"] floatValue],outerEdge=[a[@"outerEdge"] floatValue],
          low=[a[@"lowerStart"] floatValue],high=[a[@"lowerEnd"] floatValue],
          edge=[a[@"innerEdge"] floatValue],entry=[a[@"entry"] floatValue],start=[a[@"upperStart"] floatValue],
          end=[a[@"upperEnd"] floatValue],land=[a[@"landingEnd"] floatValue],
          center=[a[@"stairCenter"] floatValue],width=[a[@"stairWidth"] floatValue],
          rise=height+1.02f-Mezzanine;
    int count=[a[@"rises"] intValue];
    if(!(width>=1.5f&&width<=1.8f&&outerEdge-outerInner>=1.9f&&
         center-width/2>=edge+.15f&&center+width/2<=outerInner-.15f&&
         low<entry&&entry<start&&start<=high-.5f&&start-entry>=1.2f&&
         end>start&&land-end>=1.75f&&count>=13&&count<=22&&[a[@"rises"] floatValue]==count&&
         rise/count>=.15f&&rise/count<=.19f&&(end-start)/count>=.30f&&(end-start)/count<=.42f))return nil;
    return a;
}

// Sloped or level guardrail with fixed physical 90mm rail/post dimensions.
// Avoid duplicate end posts at joined sections; continuous members meet
// at real landings, not model-space positions that stop in midair.
static void AccessGuard(LCRailSteelwork *steel,simd_float3 a,simd_float3 b,float h0,float h1,BOOL middle,BOOL first,BOOL last) {
    float run=simd_distance(a.xz,b.xz);
    if(run<.08f)return;
    const simd_float3 up={0,1,0};
    const float lowerRails[]={.23f,.55f};
    for(int i=0;i<(middle?2:1);i++)
        [steel beam:a+up*lowerRails[i] to:b+up*lowerRails[i] width:.07f depth:.07f slot:LCRailGreen segments:1 capped:YES overhead:NO];
    [steel beam:a+up*h0 to:b+up*h1 width:.09f depth:.09f slot:LCRailCream segments:1 capped:YES overhead:NO];
    int divisions=MAX(1,(int)ceilf(run/1.5f));
    simd_float3 axis={b.x-a.x,0,b.z-a.z};
    for(int i=0;i<=divisions;i++){
        if((!i&&!first)||(i==divisions&&!last))continue;
        float t=(float)i/divisions,h=h0+(h1-h0)*t+.02f;
        StationBox(steel,a+(b-a)*t+up*h/2,axis,(simd_float3){.09f,h,.09f},LCRailGreen,(simd_int3){1,1,1},YES);
    }
}
static void StationSideAccess(StationFrame f,NSDictionary *deck,NSDictionary *a,LCRailSteelwork *steel) {
    float side=[deck[@"offset"] floatValue]>0?1:-1;
    float platform=fabsf([deck[@"offset"] floatValue])+[deck[@"width"] floatValue]/2;
    float outer=[a[@"outerEdge"] floatValue],corridor=[a[@"outerInner"] floatValue],
          low=[a[@"lowerStart"] floatValue],high=[a[@"lowerEnd"] floatValue],
          inner=[a[@"innerEdge"] floatValue],entry=[a[@"entry"] floatValue],
          start=[a[@"upperStart"] floatValue],end=[a[@"upperEnd"] floatValue],
          landing=[a[@"landingEnd"] floatValue],x=[a[@"stairCenter"] floatValue],
          width=[a[@"stairWidth"] floatValue],top=f.height+1.02f;
    float in=x-width/2,out=x+width/2;
    simd_float3 (^point)(float,float,float)=^simd_float3(float xx,float y,float z){return StationPoint(f,side*xx,y,z);};
    void (^accessSlab)(float,float,float,float,float)=^(float u,float v,float l,float r,float y){
        StationBox(steel,point((u+v)/2,y-.16f,(l+r)/2),f.along,
                   (simd_float3){v-u,.32f,r-l},LCRailBoards,(simd_int3){2,1,2},YES);
    };
    void (^guard)(float,float,float,float,float,float)=^(float u,float z,float v,float q,float y,float h){
        AccessGuard(steel,point(u,y,z),point(v,y,q),h,h,y>Mezzanine+.01f,YES,NO);
    };
    // Two separated side landings, no floor under the track crossbeam.
    // The full 2m outer corridor bypasses the real center portal. The inner
    // turning landing exists only beyond that portal, ending at first tread.
    accessSlab(corridor,outer,low,high,Mezzanine);
    accessSlab(inner,corridor,entry,start,Mezzanine);
    StationBox(steel,point((corridor+outer)/2,Mezzanine-.22f,(low+high)/2),f.along,
               (simd_float3){.22f,.26f,high-low},LCRailGreen,(simd_int3){1,1,2},NO);
    StationBox(steel,point((inner+corridor)/2,Mezzanine-.21f,(entry+start)/2),f.across,
               (simd_float3){.20f,.23f,corridor-inner},LCRailGreen,(simd_int3){1,1,1},NO);
    guard(outer,low,outer,high,Mezzanine,1.04f);
    guard(corridor,low,corridor,entry,Mezzanine,1.04f);
    guard(corridor,start,corridor,high,Mezzanine,1.04f);
    guard(corridor,entry,inner,entry,Mezzanine,1.04f);
    guard(inner,entry,inner,start,Mezzanine,1.04f);
    guard(inner,start,in,start,Mezzanine,1.04f);
    guard(out,start,corridor,start,Mezzanine,1.04f);
    // Upper flight is real tread geometry and side stringers. Its underside
    // starts above 4.34m; no extra post obstructs the ground carriageway.
    int steps=[a[@"rises"] intValue];float tread=(end-start)/steps,riser=(top-Mezzanine)/steps;
    simd_float3 advance=f.along*tread+(simd_float3){0,riser,0};
    [steel repeat:steps translation:advance build:^{
        StationBox(steel,point(x,Mezzanine,start)+advance/2,f.along,
                   (simd_float3){width,riser,tread},LCRailTread,(simd_int3){1,1,1},YES);
    }];
    for(int i=0;i<2;i++){
        float edge=i?out:in;
        [steel beam:point(edge+(i?-.085f:.085f),Mezzanine-.15f,start) to:point(edge+(i?-.085f:.085f),top-.15f,end)
                width:.16f depth:.22f slot:LCRailGreen segments:4 capped:YES overhead:NO];
        [steel beam:point(edge,Mezzanine+1.04f,start-.25f) to:point(edge,Mezzanine+1.04f,start)
                width:.09f depth:.09f slot:LCRailCream segments:1 capped:YES overhead:NO];
        AccessGuard(steel,point(edge,Mezzanine,start),point(edge,top,end),1.04f,1.14f,YES,YES,NO);
    }
    // Genuine flat turn onto the actual existing platform deck. The rail
    // opening above uses this exact longitudinal interval, only where the
    // cooker fitted a clear canopy bay and no windscreen.
    accessSlab(platform,out,end,landing,top);
    guard(out,end,out,landing,top,1.14f);
    guard(out,landing,platform-.02f,landing,top,1.14f);
    guard(platform-.02f,end,in,end,top,1.14f);
}

void LCRailStationBuild(NSDictionary *station,float height,LCRailSteelwork *steel,LCMeshBatch *signs) {
    simd_float2 axis = LCJSONRenderPoint(station[@"along"]);
    StationFrame f = {LCJSONRenderPoint(station[@"center"]),LCAtHeight(axis,0),{axis.y,0,-axis.x},height};
    NSArray *stairs = station[@"stairs"];
    simd_float2 low = {INFINITY,INFINITY}, high = {-INFINITY,-INFINITY};
    float width = 0;
    for (NSDictionary *stair in stairs) {
        simd_float2 delta = LCJSONRenderPoint(stair[@"high"])-f.center;
        simd_float2 landing = {simd_dot(delta,f.across.xz),simd_dot(delta,f.along.xz)};
        low = simd_min(low,landing);
        high = simd_max(high,landing);
        width = fmaxf(width,[stair[@"width"] floatValue]);
    }
    NSDictionary *access=StationAccess(station,height);
    if(access){
        for(NSDictionary *deck in station[@"platforms"])StationSideAccess(f,deck,access,steel);
    }else{
        simd_float2 middle = (low+high)*.5f, span = high-low+width;
        StationBox(steel,StationPoint(f,middle.x,Mezzanine-.16f,middle.y),f.along,
                   (simd_float3){span.x,.32f,span.y},LCRailGreen,(simd_int3){8,1,4},YES);
        [steel repeat:2 translation:f.along*span.y build:^{
            StationBox(steel,StationPoint(f,middle.x,Mezzanine-.26f,middle.y-span.y/2),f.along,
                       (simd_float3){span.x,.78f,.23f},LCRailGreen,(simd_int3){8,2,1},YES);
        }];
    }
    for (NSDictionary *deck in station[@"platforms"]) StationPlatform(f,deck,access,steel,signs);
    for (NSDictionary *stair in stairs) StationFlight(stair,steel,signs);
}
