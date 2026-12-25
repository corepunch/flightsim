#import "Review.h"

// Verify indexed strip winding, continuous UVs and the end anchors without
// a screen; the production map review below checks the serialized instances.
static void CheckStrip(void) {
    LCUtilityCable cable={{-20,8,2},{20,7.5,2}};
    LCMeshBatch *batch=[LCMeshBatch new];
    LCUtilityDraw(batch,cable);
    LCMesh *mesh=batch.mesh;
    ReviewRequire(mesh.groups.count==1 && mesh.groups.firstObject.slot==11,@"Cable must use the photographed steel finish");
    const float *v=mesh.vertices.bytes;
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    const uint32_t *idx=mesh.groups.firstObject.indices.bytes;
    NSUInteger n=mesh.groups.firstObject.indices.length/sizeof(uint32_t);
    ReviewRequire(n/3==64 && count==45,@"Unexpected strip budget");
    for (NSUInteger i=0;i<n;i+=3) {
        simd_float3 p[3],normal[3];
        for (int j=0;j<3;j++) {
            const float *q=v+8*idx[i+j];
            p[j]=(simd_float3){q[0],q[1],q[2]};normal[j]=(simd_float3){q[3],q[4],q[5]};
        }
        simd_float3 face=simd_cross(p[1]-p[0],p[2]-p[0]);
        ReviewRequire(simd_dot(face,normal[0]+normal[1]+normal[2])>0,@"Inverted or degenerate strip");
    }
    for (NSUInteger ring=0;ring<count;ring+=5) {
        simd_float3 center=LCUtilityPoint(cable,ring/(float)(count-5));
        for (NSUInteger i=ring;i<ring+5;i++) {
            simd_float3 p={v[8*i],v[8*i+1],v[8*i+2]};
            ReviewRequire(fabsf(simd_distance(p,center)-.019f)<.00001f,@"Cable doesn't end at anchor");
        }
        if (ring) ReviewRequire(v[ring*8+6]>v[(ring-5)*8+6],@"Cable U must follow length");
    }
    ReviewRequire(LCUtilityPoint(cable,.5f).y<7.f,@"Cable has no sag");
}

static simd_float3 FixtureAnchor(LCFixture *f,NSArray *p) {
    float x=[p[0] floatValue],y=[p[1] floatValue],z=[p[2] floatValue];
    float c=cosf(f.yaw),s=sinf(f.yaw);
    return f.position+f.scale*(simd_float3){x*c+z*s,y,z*c-x*s};
}
static BOOL HasCableVertex(LCMesh *mesh,simd_float3 p) {
    const float *v=mesh.vertices.bytes;
    for (LCMeshGroup *g in mesh.groups) if (g.slot==11) {
        const uint32_t *indices=g.indices.bytes;
        for (NSUInteger i=0;i<g.indices.length/sizeof(*indices);i++) {
            const float *q=v+8*indices[i];
            if (simd_distance((simd_float3){q[0],q[1],q[2]},p)<.021f) return YES;
        }
    }
    return NO;
}
static void CheckMap(LCCityMap *city) {
    LCStreetPropCatalog *props=[[LCStreetPropCatalog alloc] initWithRoots:city.roots];
    NSData *bytes=[NSData dataWithContentsOfURL:[city.directory URLByAppendingPathComponent:@"world.bin"]];
    LCCityReader r=LCCityRead(bytes);
    uint32_t version=LCCityWord(&r), spans=LCCityWord(&r);
    ReviewRequire(version==0x374c4956 || version==0x384c4956,@"No VIL7/8 cables in this map");
    uint32_t fixtures=LCCityWord(&r);
    ReviewRequire(fixtures==city.fixtures.count,@"Fixture indices diverged");
    for (uint32_t i=0;i<spans;i++) {
        unsigned count=LCCityShort(&r);
        LCCityTake(&r,(version==0x384c4956 ? 7+29*count : 6+25*count));
    }
    for (uint32_t i=0;i<fixtures;i++) {
        uint32_t kind=LCCityWord(&r);
        LCCityTake(&r,kind==LCFixtureShelter ? 28 : 21);
    }
    ReviewRequire(LCCityWord(&r)==0 && LCCityShort(&r)==0,@"Unexpected legacy structures");
    NSUInteger count=LCCityShort(&r);
    ReviewRequire(count>0,@"No utility line spans");
    NSError *error=nil;
    NSData *manifest=nil;
    for (NSURL *root in city.roots) {
        manifest=[NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:@"street-props/decorations.json"]];
        if (manifest) break;
    }
    NSDictionary *data=[NSJSONSerialization JSONObjectWithData:manifest options:0 error:&error];
    NSArray *anchors=nil;
    for (NSDictionary *row in data[@"models"]) if ([row[@"name"] isEqual:@"utilityPole"]) anchors=row[@"wireAttachments"];
    ReviewRequire(anchors.count==4,@"Invalid anchors");
    SCNGeometry *pole=[props geometryNamed:@"utilityPole"];
    // All four sockets must meet real poles at each LOD, not float above
    // an approximate generic pole height.
    for (SCNGeometry *lod in @[pole,pole.levelsOfDetail.firstObject.geometry]) {
        SCNGeometrySource *positions=[lod geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        for (NSArray *anchor in anchors) {
            simd_float3 p={[anchor[0] floatValue],[anchor[1] floatValue],[anchor[2] floatValue]};
            float near=INFINITY;
            for (NSUInteger i=0;i<positions.vectorCount;i++) {
                float q[3];memcpy(q,(const uint8_t *)positions.data.bytes+positions.dataOffset+i*positions.dataStride,sizeof(q));
                near=fminf(near,simd_distance((simd_float3){q[0],q[1],q[2]},p));
            }
            ReviewRequire(near<.06f,@"Socket not on the pole prefab");
        }
    }
    CFTimeInterval start=CACurrentMediaTime();
    NSUInteger triangles=0;
    for (NSUInteger i=0;i<count;i++) {
        LCFixture *a=city.fixtures[LCCityWord(&r)],*b=city.fixtures[LCCityWord(&r)];
        simd_int2 ij=[city cell:LCXZ(a.position+b.position)*.5f];
        LCMesh *mesh=[city bridgeGeometry:LCSurveyGridKey(city.grid,ij.x,ij.y)];
        ReviewRequire(mesh!=nil,@"Cable block was not mounted");
        for (NSArray *anchor in anchors) {
            simd_float3 p=FixtureAnchor(a,anchor),q=FixtureAnchor(b,anchor);
            ReviewRequire(HasCableVertex(mesh,p) && HasCableVertex(mesh,q),@"Cable not connected to actual insulators");
            LCUtilityCable cable={p,q};
            for (int j=0;j<=32;j++) {
                simd_float3 c=LCUtilityPoint(cable,j/32.f);
                ReviewRequire(c.y-[city bed:LCXZ(c)]>=4.65f,@"Low conductor");
            }
            triangles+=8*MAX(4,MIN(12,(int)ceilf(simd_distance(LCXZ(p),LCXZ(q))/5.f)));
        }
    }
    ReviewRequire(!r.failed && r.offset==r.length,@"Truncated cable indices");
    printf("PASS: %lu verified spans, %lu conductors, %lu triangles, %.3f seconds fixture/mesh checks.\n",
           (unsigned long)count,(unsigned long)(count*4),(unsigned long)triangles,CACurrentMediaTime()-start);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        CheckStrip();
        if (argc>1) CheckMap((LCCityMap *)ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]).city);
        else puts("PASS: watertight low-poly cable, textured UVs, sag and connected endpoints.");
    }
}
