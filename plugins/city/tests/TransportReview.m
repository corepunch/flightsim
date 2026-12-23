#import "Review.h"

typedef struct { simd_float2 p,right; float y,scale; BOOL landing; } ReviewStation;
static float ReadSample(LCCityReader *r) { return LCCityFloat(r); }
static ReviewStation Station(LCCityReader *r) {
    ReviewStation s={0};
    s.p=LCCityPoint(r);s.y=ReadSample(r);s.right=LCCityPoint(r);
    ReadSample(r);s.scale=ReadSample(r);s.landing=(LCCityByte(r)&8)!=0;return s;
}
static void CheckDriveProfile(LCCityMap *city,NSData *stations,float width,int lanes,int layer) {
    const ReviewStation *s=stations.bytes;
    NSUInteger n=stations.length/sizeof(*s);
    float maxGrade=0;
    for (int direction=-1;direction<=1;direction+=2) for (int l=0;l<MAX(1,lanes/2);l++) {
        float lane=lanes==1?0:(width-2.f)*((l+.5f)/lanes)*direction;
        float previous=direction>0?s[0].y:s[n-1].y;
        for (NSUInteger k=0;k+1<n;k++) {
            NSUInteger i=direction>0?k:n-1-k,j=direction>0?k+1:n-2-k;
            float distance=simd_distance(s[i].p,s[j].p);
            maxGrade=fmaxf(maxGrade,fabsf(s[i].y-s[j].y)/distance);
            int steps=MAX(2,(int)ceilf(distance/.6f));
            for (int t=0;t<=steps;t++) {
                float f=(float)t/steps;
                float scale=simd_mix(s[i].scale,s[j].scale,f);
                if (scale*width<3.2f) continue; // taper nose: vehicle enters via adjacent main lane
                simd_float2 a=s[i].p+s[i].right*(lane*s[i].scale), b=s[j].p+s[j].right*(lane*s[j].scale);
                simd_float2 p=simd_mix(a,b,f);
                float y=simd_mix(s[i].y,s[j].y,f), actual=[city surface:p from:@(previous)];
                ReviewRequire(fabsf(actual-y)<.46f,[NSString stringWithFormat:@"Discontinuous driving surface at %.2f %.2f expected %.2f got %.2f",p.x,p.y,y,actual]);
                ReviewRequire(![city blocks:p radius:1.f altitude:-INFINITY travelHeight:@(actual)],
                              [NSString stringWithFormat:@"Blocked lane at %.2f %.2f y %.2f mode %d",p.x,p.y,actual,layer]);
                previous=actual;
            }
        }
    }
    printf("span mode=%d stations=%lu grade=%.2f%% both directions\n",layer,(unsigned long)n,maxGrade*100);
}
static BOOL TerrainDrawsAt(LCCityMap *city,simd_float2 p) {
    simd_int2 ij=[city cell:p];NSError *error=nil;
    LCMesh *mesh=[city terrainMesh:LCSurveyGridKey(city.grid,ij.x,ij.y) detail:NO error:&error];
    ReviewRequire(mesh && !error,@"Missing terrain tile");const float *v=mesh.vertices.bytes;
    for(LCMeshGroup *g in mesh.groups){
        const uint32_t *idx=g.indices.bytes;
        for(NSUInteger i=0;i<g.indices.length/sizeof(*idx);i+=3){
            simd_float3 points[3];
            for(int j=0;j<3;j++){const float *q=v+idx[i+j]*(LCMeshStride/sizeof(float));points[j]=(simd_float3){q[0],q[1],q[2]};}
            if(isfinite(LCTriangleHeight((LCCityTriangle){points[0],points[1],points[2]},p)))return YES;
        }
    }
    return NO;
}
static void CheckLandings(LCCityMap *city,NSData *stations,float width,int layer) {
    if(layer!=3)return;
    const ReviewStation *s=stations.bytes;NSUInteger count=0;
    for(NSUInteger i=0;i+1<stations.length/sizeof(*s);++i){
        if(!s[i].landing)continue;
        for(int side=-1;side<=1;side++){
            float offset=width*.38f*side;
            simd_float2 p=(s[i].p+s[i+1].p+(s[i].right*s[i].scale+s[i+1].right*s[i+1].scale)*offset)*.5f;
            ReviewRequire([city deck:p]!=nil && isfinite([city bed:p]),@"Landing lost actual deck or surveyed collision bed");
            ReviewRequire(!TerrainDrawsAt(city,p),@"Terrain still renders across the near-grade viaduct landing");
        }
        ++count;
    }
    if(count)printf("PASS: %lu near-grade landing quads have continuous deck, retained bed and no overlapping terrain.\n",(unsigned long)count);
}
static void CheckLayers(LCCityMap *city) {
    // At Summit, surface road and deep tunnel occupy identical XZ. A car
    // remains on its incoming road; the camera must not pop to the hillside.
    simd_float2 summit={-120,-972};
    float ground=[city bed:summit],lower=[city surface:summit from:@15];
    ReviewRequire(ground-lower>12,@"Ridge tunnel does not pass below the hill");
    ReviewRequire(fabsf([city surface:summit from:@(ground)]-ground)<.01f,@"Surface road fell into tunnel");
    ReviewRequire(![city blocks:summit radius:1.0f altitude:-INFINITY travelHeight:@(lower)],@"Underground collision false positive");
    simd_float3 focus={summit.x,lower+1.6f,summit.y};
    ReviewRequire([city tunnelLightsNear:focus].length==4*sizeof(simd_float3),@"Missing real local tunnel emitters");
    ReviewRequire([city tunnelLightsNear:(simd_float3){summit.x,ground+1.6f,summit.y}].length==0,@"Tunnel light leaked above terrain");
    float follow=[city cameraScale:focus boom:(simd_float3){-8,2,0}];
    float side=[city cameraScale:focus boom:(simd_float3){0,0,15}];
    float roof=[city cameraScale:focus boom:(simd_float3){0,8,0}];
    simd_float3 endpointBoom={0,0,8.8f};
    float endpoint=[city cameraScale:focus boom:endpointBoom];
    simd_float3 shortened=focus+endpointBoom*endpoint;
    ReviewRequire(endpoint<1 && ![city blocks:LCXZ(shortened) radius:.28f altitude:shortened.y travelHeight:nil],@"Last boom sample missed a wall");
    ReviewRequire(follow>.98f && side<.7f && roof<.6f,
                  [NSString stringWithFormat:@"Tunnel camera clipping follow %.2f side %.2f roof %.2f",follow,side,roof]);
    ReviewRequire([city blocks:summit radius:.1f altitude:lower+5.45f travelHeight:nil],@"No tunnel ceiling collision");
    ReviewRequire(![city blocks:summit radius:.1f altitude:lower+4.9f travelHeight:nil],@"Tunnel ceiling obstructs traffic");
    simd_float2 channel={920,-700};
    float water=[city bed:channel],bridge=[city surface:channel from:@10.5];
    ReviewRequire(water<0 && fabsf(bridge-10.5f)<.01f,@"Bridge is not an elevated water crossing");
    ReviewRequire([city surface:channel from:@(water)]<0,@"Water mistakenly teleports to bridge deck");
    ReviewRequire(![city blocks:channel radius:1.1f altitude:-INFINITY travelHeight:@(bridge)],@"Bridge center blocked");
    printf("PASS: terrain %.2fm and tunnel %.2fm independent; camera follow %.2f side %.2f roof %.2f; water %.2fm and deck %.2fm.\n",
           ground,lower,follow,side,roof,water,bridge);
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        if (argc!=2) return 2;
        LCCityMap *city=(LCCityMap *)ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]).city;
        NSData *bytes=[NSData dataWithContentsOfURL:[city.directory URLByAppendingPathComponent:@"world.bin"]];
        LCCityReader r=LCCityRead(bytes);
        ReviewRequire(LCCityWord(&r)==0x384c4956,@"No layered transport pack");
        unsigned count=LCCityWord(&r);LCCityWord(&r);
        ReviewRequire(count>=6,@"Incomplete transport pack");
        for (unsigned i=0;i<count;i++) {
            unsigned n=LCCityShort(&r);float width=LCCityFloat(&r);int lanes=LCCityByte(&r);
            LCCityByte(&r);int layer=LCCityByte(&r);
            NSMutableData *points=[NSMutableData data];
            for (unsigned j=0;j<n;j++) { ReviewStation s=Station(&r);[points appendBytes:&s length:sizeof(s)]; }
            ReviewRequire(!r.failed,@"Truncated station pack");
            CheckDriveProfile(city,points,width,lanes,layer);
            CheckLandings(city,points,width,layer);
        }
        CheckLayers(city);
    }
}
