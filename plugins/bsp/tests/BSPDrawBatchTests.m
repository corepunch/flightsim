#import "../render/BSPGeometry.h"
#import "../../mesh/Mesh.h"
#import <assert.h>

static void EqualFloats(SCNGeometrySource *stream, NSUInteger row, const float *expected) {
    const void *actual=(const uint8_t *)stream.data.bytes+stream.dataOffset+row*stream.dataStride;
    assert(stream.floatComponents && stream.bytesPerComponent==sizeof(float));
    assert(!memcmp(actual,expected,stream.componentsPerVector*sizeof(float)));
}

static void CheckLayout(BOOL authored, BOOL colors, NSUInteger vertices) {
    @autoreleasepool {
        BSPDrawBatch *batch=[[BSPDrawBatch alloc] initWithAuthoredUVs:authored vertexColors:colors];
        BSPLightmapPage *page=[BSPLightmapPage new];simd_float2 unused;
        assert([page placeRGB:NULL width:1 height:1 origin:&unused]);
        CGImageRef image=[page newImage]; assert(image);
        for(NSUInteger i=0;i<vertices;i++) {
            float x=(float)i*.03125f;
            BSPVertex v={{x,2,3},{-.25f,.75f,.5f},{.125f,-.5f},{.25f,1},{.2f,.7f},{.3f,.6f,.9f,.8f}};
            [batch appendVertex:v];
        }
        assert(batch.vertexCount==vertices);
        const uint32_t tri[]={0,(uint32_t)vertices-1,1};
        [batch.indices appendBytes:tri length:sizeof tri];
        batch.name=@"Fixture";batch.material=[SCNMaterial material];
        SCNGeometry *g=[batch nodeWithImage:image].geometry;
        NSUInteger stride=(10+(authored?2:0)+(colors?4:0))*sizeof(float);
        assert(g.geometrySources.count==4+authored+colors);
        for(SCNGeometrySource *source in g.geometrySources) {
            assert((NSUInteger)source.vectorCount==vertices && (NSUInteger)source.dataStride==stride);
            assert(source.data.length==vertices*stride);
            assert(source.data==g.geometrySources.firstObject.data);
        }
        assert(!batch.indices && !batch.vertexCount); // cooking buffers no longer owned
        NSUInteger row=vertices-1;
        const float pos[]={row*.03125f,2,3},norm[]={-.25f,.75f,.5f},uv[]={.125f,-.5f},
            lm[]={.25f/(float)CGImageGetWidth(image),1.f/(float)CGImageGetHeight(image)},
            detail[]={.2f,.7f},rgba[]={.3f,.6f,.9f,.8f};
        EqualFloats([g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject,row,pos);
        EqualFloats([g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject,row,norm);
        NSArray *tex=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord];
        assert(tex.count==(authored?3:2));EqualFloats(tex[0],row,uv);EqualFloats(tex[1],row,lm);
        if(authored)EqualFloats(tex[2],row,detail);
        if(colors)EqualFloats([g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject,row,rgba);
        assert(g.firstMaterial.multiply.mappingChannel==1 && g.firstMaterial.multiply.contents);
        SCNGeometryElement *element=g.geometryElements.firstObject;
        assert(element.primitiveCount==1 && element.bytesPerIndex==(vertices<=65536?2:4));
        for(NSUInteger j=0;j<3;j++){uint32_t x;assert(MeshReadIndex(element,j,&x)&&x==tri[j]);}
        CGImageRelease(image);
    }
}

static void CheckWinding(void) {
    BSPDrawBatch *batch=[[BSPDrawBatch alloc] initWithAuthoredUVs:NO vertexColors:YES];
    for(int i=0;i<3;i++) {
        const simd_float3 xyz[]={{0,0,0},{1,0,0},{0,1,0}};
        [batch appendVertex:(BSPVertex){.position=xyz[i],.normal={0,0,1}}];
    }
    const uint32_t input[]={0,2,1,0,1,2};
    [batch.indices appendBytes:input length:sizeof input];
    [batch orientTrianglesToNormals];
    const uint32_t expected[]={0,1,2,0,1,2};
    assert(!memcmp(batch.indices.bytes,expected,sizeof expected));
}

int main(void) {
    @autoreleasepool { CheckWinding(); }
    CheckLayout(NO,NO,3);CheckLayout(YES,NO,3);
    CheckLayout(NO,YES,3);CheckLayout(YES,YES,3);
    // Precision/large batch boundary, including the 65,537th vertex.
    CheckLayout(NO,YES,65536);CheckLayout(NO,YES,65537);
    puts("PASS lossless BSP layouts, lightmap UVs and 16/32-bit index boundaries.");
    return 0;
}
