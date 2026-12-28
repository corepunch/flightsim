#import "../Mesh.h"
#import <assert.h>

static void CheckWheelProfile(void) {
    simd_float3 direction = MeshWheelRingDirection(0);
    assert(simd_equal(MeshWheelRingPoint(-0.2f, 0.4f, direction),
                      simd_make_float3(-0.2f, 0.4f, 0)));
    float angle = 2 * M_PI * (7 + .5f) / 16;
    direction = MeshWheelRingDirection(angle);
    simd_float3 point = MeshWheelRingPoint(0.2f, 0.3f, -direction);
    assert(simd_equal(point, simd_make_float3(0.2f, -cosf(angle) * 0.3f, -sinf(angle) * 0.3f)));

    __block NSUInteger edges = 0;
    MeshRingStrip(16, ^(NSUInteger i, NSUInteger j) {
        assert(i == edges && j == (i == 15 ? 0 : i + 1));
        edges++;
    });
    assert(edges == 16);
    const uint16_t triangle[] = {0, 1, 2};
    SCNGeometryElement *element = MeshTriangleElement16([NSData dataWithBytes:triangle length:sizeof triangle]);
    assert(element.primitiveCount == 1 && element.bytesPerIndex == 2);
}

static void CheckInterleavedSources(void) {
    // Includes non-unit and negative values. A layout change must be lossless.
    const float p[]={1,2,-3, 4,-5,6}, n[]={0,1,0, -1,0,0};
    const float uv[]={-1.25f,3, .5f,.25f}, c[]={1,.5f,-1,7, 0,1,2,3};
    NSArray<SCNGeometrySource *> *planes=@[
        MeshFloatSource([NSData dataWithBytes:p length:sizeof(p)],SCNGeometrySourceSemanticVertex,3,0,12),
        MeshFloatSource([NSData dataWithBytes:n length:sizeof(n)],SCNGeometrySourceSemanticNormal,3,0,12),
        MeshFloatSource([NSData dataWithBytes:uv length:sizeof(uv)],SCNGeometrySourceSemanticTexcoord,2,0,8),
        MeshFloatSource([NSData dataWithBytes:c length:sizeof(c)],SCNGeometrySourceSemanticColor,4,0,16)];
    NSArray<SCNGeometrySource *> *packed=MeshInterleaveFloatSources(planes);
    assert(packed.count==planes.count && packed!=planes);
    NSData *stream=packed.firstObject.data;
    assert(stream.length==96);
    NSInteger offset=0;
    for (NSUInteger i=0;i<planes.count;i++) {
        SCNGeometrySource *src=planes[i], *dst=packed[i];
        assert(dst.data==stream && dst.dataOffset==offset && dst.dataStride==48 && dst.vectorCount==2);
        assert([dst.semantic isEqual:src.semantic] && dst.componentsPerVector==src.componentsPerVector);
        for (NSInteger row=0;row<2;row++)
            assert(!memcmp((const uint8_t *)stream.bytes+offset+row*48,
                           (const uint8_t *)src.data.bytes+row*src.dataStride,src.dataStride));
        offset+=src.dataStride;
    }
    assert(MeshInterleaveFloatSources(packed)==packed);
    NSArray *mismatched=@[planes[0], MeshFloatSource([NSData dataWithBytes:n length:12],
                                                     SCNGeometrySourceSemanticNormal,3,0,12)];
    assert(MeshInterleaveFloatSources(mismatched)==mismatched);
}

static void CheckIndexPacking(void) {
    const uint32_t indices[]={0,65535,1};
    NSData *wide=[NSData dataWithBytes:indices length:sizeof indices];
    SCNGeometryElement *compact=MeshCompactTriangleElement(wide,65536);
    assert(compact.bytesPerIndex==2 && compact.data.length==6 && compact.primitiveCount==1);
    uint32_t value=UINT32_MAX;
    for(NSUInteger i=0;i<3;i++) assert(MeshReadIndex(compact,i,&value) && value==indices[i]);
    assert(!MeshReadIndex(compact,3,&value));
    assert(!MeshReadIndex(compact,0,NULL));
    SCNGeometryElement *low = MeshCompactTriangleElement(wide,70000);
    assert(low.bytesPerIndex==2 && [low.data isEqual:compact.data]);
    // The boundary is inclusive (65,536 vertices), but a real 65,537th
    // vertex selects the full-width stream without truncation.
    const uint32_t large[]={0,65536,1};
    wide=[NSData dataWithBytes:large length:sizeof large];
    SCNGeometryElement *full=MeshCompactTriangleElement(wide,65537);
    assert(full.bytesPerIndex==4 && full.data.length==12);
    for(NSUInteger i=0;i<3;i++) assert(MeshReadIndex(full,i,&value) && value==large[i]);
    assert(!MeshReadIndex(full,3,&value));
    assert(!MeshCompactTriangleElement(wide,65536)); // invalid index, not truncation
    assert(!MeshCompactTriangleElement([NSMutableData dataWithLength:4],3));
    assert(!MeshCompactTriangleElement(NSData.data,3));
}

static void CheckIndexOwnership(void) {
    NSHashTable<NSData *> *pool=MeshCreateIndexPool16();
    // Exercise the real cache, not a surrogate weak table. SceneKit transactions
    // are a separate owner of geometry when primitiveRange changes.
    __weak NSData *firstRetired=nil;
    @autoreleasepool {
        NSMutableArray<NSData *> *keep=[NSMutableArray new];
        for (unsigned i=0;i<MeshIndex16MaxEntries+64;i++) {
            NSMutableData *source=[NSMutableData dataWithLength:120];
            ((uint16_t *)source.mutableBytes)[0]=(uint16_t)i;
            NSData *frozen=MeshCanonicalIndexData16(pool,source);
            [keep addObject:frozen];
            if (i==0) firstRetired=frozen;
            if (i<MeshIndex16MaxEntries) assert([pool member:source]==frozen);
            else assert(![pool member:source]);
        }
        assert(keep.count==320 && pool.allObjects.count==MeshIndex16MaxEntries);
    }
    assert(!firstRetired && pool.allObjects.count==0); // Zero payloads retained after retirement.
    @autoreleasepool {
        NSMutableData *source=[NSMutableData dataWithLength:240];
        for (uint16_t i=0;i<120;i++) ((uint16_t *)source.mutableBytes)[i]=i;
        NSData *bytes=MeshCanonicalIndexData16(pool,source);
        assert(bytes==MeshCanonicalIndexData16(pool,[source mutableCopy]));
        assert(pool.allObjects.count==1 && bytes.length==240);
        [SCNTransaction begin];[SCNTransaction setDisableActions:YES];
        SCNGeometryElement *a=MeshPooledTriangleElement16(pool,source);
        SCNGeometryElement *b=MeshPooledTriangleElement16(pool,[source mutableCopy]);
        assert(a!=b);
        assert(a.data==b.data);
        assert(a.data==bytes);
        assert(a.bytesPerIndex==2 && a.primitiveCount==40);
        a.primitiveRange=NSMakeRange(1,2);
        assert(!NSEqualRanges(a.primitiveRange,b.primitiveRange));
        ((uint16_t *)source.mutableBytes)[0]=17;
        uint32_t first=99;
        assert(MeshReadIndex(b,0,&first) && first==0);
        SCNGeometryElement *c=MeshPooledTriangleElement16(pool,source);
        assert(c.data!=a.data && MeshReadIndex(c,0,&first) && first==17);
        [SCNTransaction commit];[SCNTransaction flush];
    }
    NSHashTable *fresh=MeshCreateIndexPool16();
    NSMutableData *large=[NSMutableData dataWithLength:(MeshIndex16MaxBytes/6+1)*6];
    NSData *copy=MeshCanonicalIndexData16(fresh,large);
    assert(copy.length==large.length && !fresh.allObjects.count && copy!=large);
}

int main(void) {
    @autoreleasepool {
        CheckWheelProfile();
        CheckInterleavedSources();
        CheckIndexPacking();
        CheckIndexOwnership();
        MeshBuilder *mesh = [[MeshBuilder alloc] initWithMaterialCount:2 colors:YES secondUV:YES];
        assert(mesh.isEmpty);
        [mesh box:0 origin:simd_make_float3(1, 2, 3) basis:matrix_identity_float3x3
             size:simd_make_float3(2, 4, 6) color:simd_make_float3(1, 0, 0)
              top:YES topSlot:@1 vOffset:5];
        assert(!mesh.isEmpty);
        assert(mesh.positions.length == 20 * sizeof(simd_float3));
        assert(mesh.indices[0].length == 24 * sizeof(uint32_t));
        assert(mesh.indices[1].length == 6 * sizeof(uint32_t));
        const uint32_t *top = mesh.indices[1].bytes;
        const uint32_t expectedTop[] = {16, 17, 18, 16, 18, 19};
        assert(memcmp(top, expectedTop, sizeof(expectedTop)) == 0);
        const simd_float3 *positions = mesh.positions.bytes;
        const simd_float2 *uvs = mesh.uvs.bytes;
        assert(simd_equal(positions[16], simd_make_float3(0, 6, 6)));
        assert(simd_equal(uvs[0], simd_make_float2(0, 5)));
        assert(simd_equal(uvs[16], simd_make_float2(0, 0)));

        SCNMaterial *sides = [SCNMaterial material], *roof = [SCNMaterial material];
        SCNGeometry *visible = [mesh geometryMaterials:@[sides, roof] skipping:[NSSet setWithObject:@0]];
        assert(visible.geometryElementCount == 1 && visible.materials.firstObject == roof);
        assert([visible geometryElementAtIndex:0].primitiveCount == 2);
        NSArray<SCNGeometrySource *> *vertices = [visible geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex];
        assert(vertices.firstObject.vectorCount == 20 && vertices.firstObject.dataStride == sizeof(simd_float3));
        assert([visible geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count == 2);
        assert([visible geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject.vectorCount == 20);

        SCNGeometry *collision = mesh.collisionGeometry;
        assert(collision.geometryElementCount == 1);
        assert([collision geometryElementAtIndex:0].primitiveCount == 10);
        assert([collision geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].count == 0);

        MeshBuilder *smoothed = [mesh copy];
        [smoothed smoothNormalsCreaseCosine:0.5f];
        const simd_float3 *sharp = smoothed.normals.bytes;
        assert(simd_equal(sharp[16], simd_make_float3(0, 1, 0)));
        [smoothed smoothNormalsCreaseCosine:0];
        const simd_float3 *soft = smoothed.normals.bytes;
        simd_float3 expected = simd_normalize(simd_make_float3(-1, 1, 1));
        assert(simd_distance(soft[16], expected) < 1e-5f);
        const simd_float3 *original = mesh.normals.bytes;
        assert(simd_equal(original[16], simd_make_float3(0, 1, 0)));
    }
    return 0;
}
