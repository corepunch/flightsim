#import "Checks.h"

// A flat, dry west half and a wet east half in each test tile. No proprietary
// map data, shaders or display are needed to exercise actual VTP4 tile decode.
// A smooth, sub-five-metre trough, crossing the 100 m tile seam.
static uint8_t TestSky(int z) { return MIN(255,60+abs(z-52)*45); }
static NSData *CoastalFixture(int extent,BOOL lightTrough) {
    NSInteger tiles = extent/100, samples = extent/5+1;
    NSMutableData *heights = [NSMutableData dataWithLength:samples*samples*sizeof(int16_t)];
    int16_t *h = heights.mutableBytes;
    for (NSInteger i=0;i<samples*samples;++i) h[i]=270; // sea must ignore relief
    NSData *field = [heights compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    NSMutableData *bytes = [NSMutableData dataWithLength:13+400+101*101];
    uint8_t *b = bytes.mutableBytes;
    b[0]=5; // grid step, zero contours, axes, markings, signs, arcades, ramps
    for (NSInteger i=0;i<400;++i) b[13+i]=i%20<10 ? LCMeshSand : LCMeshWater;
    for (int z=0;z<=100;++z) memset(b+13+400+101*z,lightTrough ? TestSky(z) : 255,101);
    NSData *packet = [bytes compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    HCheck(field && packet);
    uint32_t header[]={0x34505456,(uint32_t)(-extent/2),(uint32_t)(-extent/2),(uint32_t)field.length};
    NSMutableData *plan = [NSMutableData dataWithBytes:header length:sizeof(header)];
    uint32_t length=(uint32_t)packet.length;
    for (NSInteger k=0;k<tiles*tiles;++k) [plan appendBytes:&length length:sizeof(length)];
    [plan appendData:field];
    for (NSInteger k=0;k<tiles*tiles;++k) [plan appendData:packet];
    return plan;
}

// Wide contours exercise many spatial bins with one canonical face.
// Overlapping contours are intentional here: preserve first-hit collision,
// explicit rejection of water/cuts, and the original exclusive max boundary.
static void FixtureContour(NSMutableData *packet,uint8_t slot,const uint16_t points[][2],uint16_t count){
    [packet appendBytes:&slot length:1];[packet appendBytes:&count length:sizeof(count)];
    [packet appendBytes:points length:count*2*sizeof(uint16_t)];
}
static void CheckPackedGroundBins(void) {
    NSMutableData *heights=[NSMutableData dataWithLength:21*21*sizeof(int16_t)];
    int16_t *h=heights.mutableBytes;for(int i=0;i<21*21;++i)h[i]=270;
    NSData *field=[heights compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    NSMutableData *packet=[NSMutableData dataWithLength:13+400];
    uint8_t *b=packet.mutableBytes;b[0]=5;b[1]=4;
    memset(b+13,255,400); // all coverage comes from the four contours
    const uint16_t dry[][2]={{10*256,10*256},{90*256,10*256},{90*256,90*256},{10*256,90*256}};
    const uint16_t wet[][2]={{20*256,20*256},{30*256,20*256},{30*256,40*256},{20*256,40*256}};
    const uint16_t cut[][2]={{50*256,50*256},{60*256,50*256},{60*256,60*256},{50*256,60*256}};
    const uint16_t isolated[][2]={{2*256,2*256},{8*256,2*256},{2*256,8*256}};
    FixtureContour(packet,LCMeshSand,dry,4);FixtureContour(packet,LCMeshWater,wet,4);
    FixtureContour(packet,250,cut,4);FixtureContour(packet,LCMeshWater,isolated,3);
    uint8_t sky[101*101];memset(sky,255,sizeof(sky));[packet appendBytes:sky length:sizeof(sky)];
    NSData *tile=[packet compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    uint32_t header[]={0x34505456,(uint32_t)-50,(uint32_t)-50,(uint32_t)field.length,(uint32_t)tile.length};
    NSMutableData *plan=[NSMutableData dataWithBytes:header length:sizeof(header)];
    [plan appendData:field];[plan appendData:tile];
    NSError *error=nil;LCTerrainPlan *p=[[LCTerrainPlan alloc]initWithData:plan error:&error];
    HCheck(p && !error);
    for(int z=2;z<18;++z) for(int x=2;x<18;++x){
        simd_float2 q=(simd_float2){x*5+2.5f,z*5+2.5f};
        BOOL excluded=(q.x>=20 && q.x<=30 && q.y>=20 && q.y<=40) ||
                      (q.x>=50 && q.x<=60 && q.y>=50 && q.y<=60);
        q+=p.low;
        // The earlier dry contour always wins the bed query. Neither
        // later water nor the hidden survey cut is playable.
        HCheck(fabsf([p bed:q]-2.7f)<.001f);
        NSNumber *ground=[p playableGroundAt:q];
        HCheck(excluded ? !ground : (ground && fabsf(ground.floatValue-2.7f)<.001f));
    }
    HCheck([p playableGroundAt:p.low+(simd_float2){10,45}]);
    HCheck([p playableGroundAt:p.low+(simd_float2){89.99f,45}]);
    HCheck(![p playableGroundAt:p.low+(simd_float2){90,45}]);
    HCheck(![p playableGroundAt:p.low+(simd_float2){95,45}]);
    HCheck(![p playableGroundAt:p.low+(simd_float2){30,25}]);
    simd_float2 sea=p.low+(simd_float2){3,3},nearSea=p.low+(simd_float2){7.5f,7.5f};
    HCheck([p bed:sea]<0 && ![p playableGroundAt:sea]);
    HCheck([p bed:nearSea]<0 && ![p playableGroundAt:nearSea]); // nearest-edge fallback
    puts("PASS: packed ground bins retain multi-bin contours, overlapping layer order, exact boundaries and negative support.");
}

static void CheckGroundLightSeam(void) {
    NSError *error=nil;
    LCTerrainPlan *p=[[LCTerrainPlan alloc] initWithData:CoastalFixture(200,YES) error:&error];
    NSMutableDictionary *border[2] = {[NSMutableDictionary new],[NSMutableDictionary new]};
    for (int k=0;k<2;++k) {
        LCMesh *mesh=[p mesh:k detail:NO error:&error];
        HCheck(mesh && !error);
        const float *v=mesh.vertices.bytes;
        const simd_float4 *colors=mesh.colors.bytes;
        BOOL fractional=NO;
        for (LCMeshGroup *g in mesh.groups) {
            if (g.slot!=LCMeshSand && g.slot!=LCMeshWater) continue;
            const uint32_t *idx=g.indices.bytes;
            for (NSUInteger j=0;j<g.indices.length/sizeof(*idx);++j) {
                unsigned i=idx[j]; float x=v[i*8], z=v[i*8+2]+100;
                int row=floorf(z);
                float t=z-row, want=(TestSky(row)*(1-t)+TestSky(row+1)*t)/255.f;
                HCheck(fabsf(colors[i].x-want)<.0001f);
                fractional |= t>.1f && t<.9f && want<.99f;
                if (fabsf(x)<.0001f) border[k][@(z)]=@(colors[i].x);
            }
        }
        HCheck(fractional && border[k].count>21);
        HCheck(fabsf([p bed:(simd_float2){k ? 1.f : -1.f,-48.f}]-(k ? 2.7f : -.06f))<.001f);
    }
    HCheck([border[0] isEqualToDictionary:border[1]]);
}

// Render-only requests must not displace contact data. Conversely, a
// contact must not keep lighting, signs or road markings alive.
static void CheckContactOwnership(void) {
    NSError *error=nil;
    LCTerrainPlan *p=[[LCTerrainPlan alloc] initWithData:CoastalFixture(1000,NO) error:&error];
    NSCache *decode=[p valueForKey:@"tiles"];
    NSDictionary *contacts=[p valueForKey:@"patches"];
    HCheck(p && !error && decode && contacts);
    simd_float2 point=p.low+(simd_float2){25,25};
    __weak id visual;
    @autoreleasepool {
        HCheck([p mesh:0 detail:NO error:&error] && !error && !contacts.count);
        HCheck(fabsf([p bed:point]-2.7f)<.001f && contacts.count==1);
        visual=[decode objectForKey:@0];
        [decode removeAllObjects];
    }
    HCheck(!visual);
    HCheck(fabsf([p playableGroundAt:point].floatValue-2.7f)<.001f && ![decode objectForKey:@0]);
    for (int i=1;i<=64;++i) @autoreleasepool {
        simd_float2 q=point+(simd_float2){100*(i%10),100*(i/10)};
        HCheck(fabsf([p bed:q]-2.7f)<.001f);
        HCheck(contacts.count==(NSUInteger)MIN(i+1,32));
        if (i==31) HCheck(contacts[@0]);
        if (i==32) HCheck(!contacts[@0] && contacts[@1]);
    }
    HCheck(contacts.count==32 && !contacts[@0]);
    HCheck(fabsf([p bed:point]-2.7f)<.001f && contacts.count==32);
    puts("PASS: terrain contacts survive visual eviction and rebuild from the same survey.");
}

void HCheckTerrainFrames(void) {
    CheckContactOwnership();
    CheckGroundLightSeam();
    CheckPackedGroundBins();
    for (NSNumber *extent in @[@1000,@2000]) @autoreleasepool {
        int n=extent.intValue, edge=n/2, tiles=n/100;
        NSError *error=nil;
        LCTerrainPlan *p=[[LCTerrainPlan alloc] initWithData:CoastalFixture(n,NO) error:&error];
        HCheck(p && !error && p.grid.columns==tiles && p.grid.rows==tiles);
        simd_int2 last=[p cell:(simd_float2){edge-.01f,edge-.01f}];
        HCheck(simd_equal(last,(simd_int2){tiles-1,tiles-1}));
        NSInteger key=LCSurveyGridKey(p.grid,last.x,last.y);
        simd_float2 sandy={edge-75.f,edge-25.f}, water={edge-25.f,edge-25.f};
        HCheck(fabsf([p bed:sandy]-2.7f)<.001f);
        HCheck(fabsf([p relief:water]-2.7f)<.001f && [p bed:water]<0);
        LCMesh *mesh=[p mesh:key detail:NO error:&error];
        HCheck(mesh && !error);
        NSMutableIndexSet *seen=[NSMutableIndexSet indexSet];
        for (LCMeshGroup *g in mesh.groups) {
            [seen addIndex:g.slot];
            if (g.slot!=LCMeshWater) continue;
            const uint32_t *indices=g.indices.bytes;
            const float *v=mesh.vertices.bytes;
            for (NSUInteger i=0;i<g.indices.length/sizeof(*indices);++i)
                HCheck(fabsf(v[indices[i]*8+1]-[p bed:water])<.001f);
        }
        HCheck([seen containsIndex:LCMeshSand] && [seen containsIndex:LCMeshWater]);
        LCMesh *horizon=LCCoastHorizon(mesh,p.low,p.high);
        HCheck(horizon && horizon.groups.count==1 && horizon.groups.firstObject.slot==LCMeshWater);
        const float *v=horizon.vertices.bytes;
        BOOL diagonal=NO;
        for (NSUInteger i=0;i<horizon.vertices.length/(8*sizeof(float));++i) {
            simd_float2 q={v[i*8],v[i*8+2]};
            HCheck(q.x>=edge || q.y>=edge);
            diagonal |= q.x>edge && q.y>edge;
        }
        HCheck(diagonal && !LCCoastHorizon([p mesh:key-tiles-1 detail:NO error:&error],p.low,p.high));
        HCheck(![p mesh:tiles*tiles detail:NO error:&error] && error);
    }
    puts("PASS: 1 km/2 km coastal terrain: grid, last tile, material and water contact.");
}
