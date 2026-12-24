#import "LCBuilding.h"

SCNNode *LCSurfaceNode(NSData *vertices, NSData *indices, SCNMaterial *material, BOOL roofDetail) {
    NSUInteger count = vertices.length / sizeof(LCSurfaceVertex);
    NSArray *sources = @[
        [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticVertex
            vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(LCSurfaceVertex, position) dataStride:sizeof(LCSurfaceVertex)],
        [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticNormal
            vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(LCSurfaceVertex, normal) dataStride:sizeof(LCSurfaceVertex)],
        [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticTexcoord
            vectorCount:count floatComponents:YES componentsPerVector:2 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(LCSurfaceVertex, uv) dataStride:sizeof(LCSurfaceVertex)],
    ];
    if (roofDetail) {
        SCNGeometrySource *detail = [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticTexcoord
            vectorCount:count floatComponents:YES componentsPerVector:2 bytesPerComponent:sizeof(float)
            dataOffset:offsetof(LCSurfaceVertex, detailUV) dataStride:sizeof(LCSurfaceVertex)];
        sources = [sources arrayByAddingObject:detail];
    }
    SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
        primitiveCount:indices.length / (3 * sizeof(uint32_t)) bytesPerIndex:sizeof(uint32_t)];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:@[element]];
    geometry.materials = @[material];
    return [SCNNode nodeWithGeometry:geometry];
}
