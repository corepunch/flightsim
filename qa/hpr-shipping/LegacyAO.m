#import "CityRender.h"
SCNGeometrySource *LCVertexAO(NSData *visibility) {
    NSUInteger count = visibility.length;
    NSMutableData *colors = [NSMutableData dataWithLength:count*sizeof(simd_float4)];
    simd_float4 *out = colors.mutableBytes;
    const uint8_t *in = visibility.bytes;
    for (NSUInteger i=0;i<count;++i) {
        float v = in[i]/255.f;
        out[i] = (simd_float4){v,v,v,1};
    }
    return [SCNGeometrySource geometrySourceWithData:colors semantic:SCNGeometrySourceSemanticColor
                                        vectorCount:count floatComponents:YES componentsPerVector:4
                                  bytesPerComponent:4 dataOffset:0 dataStride:sizeof(simd_float4)];
}
