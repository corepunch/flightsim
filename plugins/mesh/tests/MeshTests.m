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

int main(void) {
    @autoreleasepool {
        CheckWheelProfile();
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
