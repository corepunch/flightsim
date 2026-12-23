#import "Checks.h"

// A flat, dry west half and a wet east half in each test tile. No proprietary
// map data, shaders or display are needed to exercise actual VTP4 tile decode.
static NSData *CoastalFixture(int extent) {
    NSInteger tiles = extent/100, samples = extent/5+1;
    NSMutableData *heights = [NSMutableData dataWithLength:samples*samples*sizeof(int16_t)];
    int16_t *h = heights.mutableBytes;
    for (NSInteger i=0;i<samples*samples;++i) h[i]=270; // sea must ignore relief
    NSData *field = [heights compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    NSMutableData *bytes = [NSMutableData dataWithLength:13+400+101*101];
    uint8_t *b = bytes.mutableBytes;
    b[0]=5; // grid step, zero contours, axes, markings, signs, arcades, ramps
    for (NSInteger i=0;i<400;++i) b[13+i]=i%20<10 ? LCMeshSand : LCMeshWater;
    memset(b+13+400,255,101*101);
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

void HCheckTerrainFrames(void) {
    for (NSNumber *extent in @[@1000,@2000]) @autoreleasepool {
        int n=extent.intValue, edge=n/2, tiles=n/100;
        NSError *error=nil;
        LCTerrainPlan *p=[[LCTerrainPlan alloc] initWithData:CoastalFixture(n) error:&error];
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
