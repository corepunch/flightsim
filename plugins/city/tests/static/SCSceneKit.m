#import "StaticCity.h"
#import <SceneKit/SceneKit.h>

// MARK: - SceneKit control
// Keep offsets local to each mesh. A single city-wide vertex source with
// large attribute offsets was much costlier in SceneKit on the M1.
static NSUInteger HeapEnd(id<MTLDevice> device,NSUInteger offset,NSUInteger length) {
    MTLSizeAndAlign info=[device heapBufferSizeAndAlignWithLength:length options:MTLResourceStorageModeShared];
    return (offset+info.align-1)/info.align*info.align+info.size;
}

static id<MTLHeap> GeometryHeap(SCStaticCity *city) {
    NSUInteger bytes=0;
    for (uint32_t m=0;m<city->meshCount;m++) {
        const SCBounds *mesh=&city->meshes[m];
        for (uint32_t i=mesh->firstDraw;i<mesh->firstDraw+mesh->draws;i++) {
            const SCGroup *g=&city->draws[i].group;
            bytes=HeapEnd(city->device,bytes,g->indexCount*g->indexWidth);
        }
        bytes=HeapEnd(city->device,bytes,mesh->count*sizeof(SCVertex));
    }
    MTLHeapDescriptor *desc=[MTLHeapDescriptor new];
    desc.storageMode=MTLStorageModeShared;
    desc.size=bytes;
    id<MTLHeap> heap=[city->device newHeapWithDescriptor:desc];
    SCRequire(heap!=nil,@"SceneKit geometry heap allocation failed");
    return heap;
}

static NSArray *Sources(id<MTLBuffer> vertices,const SCBounds *mesh) {
    SCNGeometrySource *(^source)(SCNGeometrySourceSemantic,MTLVertexFormat,NSUInteger)=
    ^(SCNGeometrySourceSemantic semantic,MTLVertexFormat format,NSUInteger offset) {
        return [SCNGeometrySource geometrySourceWithBuffer:vertices vertexFormat:format semantic:semantic
            vertexCount:mesh->count dataOffset:offset dataStride:sizeof(SCVertex)];
    };
    return @[source(SCNGeometrySourceSemanticVertex,MTLVertexFormatFloat3,offsetof(SCVertex,position)),
             source(SCNGeometrySourceSemanticNormal,MTLVertexFormatChar3Normalized,offsetof(SCVertex,normal)),
             source(SCNGeometrySourceSemanticTexcoord,MTLVertexFormatFloat2,offsetof(SCVertex,uv)),
             source(SCNGeometrySourceSemanticColor,MTLVertexFormatUChar4Normalized,offsetof(SCVertex,color))];
}

static SCNProgram *Program(id<MTLLibrary> library,NSMutableData *current) {
    SCNProgram *program=[SCNProgram program];
    program.library=library;
    program.vertexFunctionName=@"cityVertex";
    program.fragmentFunctionName=@"cityPixel";
    program.opaque=YES;
    [program handleBindingOfBufferNamed:@"camera" frequency:SCNBufferFrequencyPerFrame
        usingBlock:^(id<SCNBufferStream> stream,SCNNode *node,id<SCNShadable> object,SCNRenderer *renderer) {
            [stream writeBytes:current.bytes length:current.length];
        }];
    [program handleBindingOfBufferNamed:@"surface" frequency:SCNBufferFrequencyPerShadable
        usingBlock:^(id<SCNBufferStream> stream,SCNNode *node,id<SCNShadable> object,SCNRenderer *renderer) {
            NSData *values=[(SCNMaterial *)object valueForKey:@"citySurface"];
            [stream writeBytes:values.bytes length:values.length];
        }];
    return program;
}

@implementation SCCityRenderer {
    SCNRenderer *_renderer;
    NSMutableData *_current;
    SCNNode *_camera;
    id<MTLHeap> _heap;
}
- (instancetype)initWithCity:(SCStaticCity *)city {
    if (!(self=[super init])) return nil;
    _renderer=[SCNRenderer rendererWithDevice:city->device options:nil];
    _renderer.usesReverseZ=YES;
    _renderer.scene=[SCNScene scene];
    _camera=[SCNNode node];
    _camera.camera=[SCNCamera camera];
    _camera.camera.zNear=.1;
    _camera.camera.zFar=525;
    _camera.camera.projectionDirection=SCNCameraProjectionDirectionVertical;
    _camera.camera.fieldOfView=60;
    _camera.simdPosition=SCView(0).eye.xyz;
    [_renderer.scene.rootNode addChildNode:_camera];
    _renderer.pointOfView=_camera;
    _current=[NSMutableData dataWithLength:sizeof(SCFrame)];
    SCNProgram *program=Program(city->library,_current);
    NSMutableDictionary *cache=[NSMutableDictionary dictionary];
    SCNMaterialProperty *sun=[SCNMaterialProperty materialPropertyWithContents:city->shadow];
    NSMutableArray *albedos=[NSMutableArray arrayWithCapacity:city->textures.count];
    for (id<MTLTexture> tex in city->textures)
        [albedos addObject:[SCNMaterialProperty materialPropertyWithContents:tex]];
    _heap=GeometryHeap(city);
    for (uint32_t m=0;m<city->meshCount;m++) @autoreleasepool {
        const SCBounds *mesh=&city->meshes[m];
        NSMutableArray *elements=[NSMutableArray arrayWithCapacity:mesh->draws];
        NSMutableArray *materials=[NSMutableArray arrayWithCapacity:mesh->draws];
        for (uint32_t i=mesh->firstDraw;i<mesh->firstDraw+mesh->draws;i++) {
            const SCDraw *draw=&city->draws[i];
            const SCGroup *g=&draw->group;
            size_t bytes=g->indexCount*g->indexWidth;
            id<MTLBuffer> buffer=[_heap newBufferWithLength:bytes options:MTLResourceStorageModeShared];
            SCRequire(buffer!=nil,@"SceneKit index heap exhausted");
            memcpy(buffer.contents,(const uint8_t *)city->indices.contents+draw->offset,bytes);
            [elements addObject:[SCNGeometryElement geometryElementWithBuffer:buffer
                primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:g->indexCount/3 bytesPerIndex:g->indexWidth]];
            NSData *key=[NSData dataWithBytes:&g->texture length:sizeof(*g)-offsetof(SCGroup,texture)];
            SCNMaterial *material=cache[key];
            if (!material) {
                material=[SCNMaterial material];
                material.program=program;
                material.blendMode=SCNBlendModeReplace;
                // cityVertex emits Metal clip coordinates directly. Match the
                // CCW front face used by the direct pass and its sun map.
                material.cullMode=SCNCullModeFront;
                material.doubleSided=(g->flags&SCDoubleSided)!=0;
                material.readsFromDepthBuffer=YES;
                material.writesToDepthBuffer=YES;
                [material setValue:[NSData dataWithBytes:&g->flags length:sizeof(*g)-offsetof(SCGroup,flags)]
                            forKey:@"citySurface"];
                [material setValue:albedos[g->texture] forKey:@"albedo"];
                [material setValue:sun forKey:@"sunMap"];
                cache[key]=material;
            }
            [materials addObject:material];
        }
        NSUInteger size=mesh->count*sizeof(SCVertex);
        id<MTLBuffer> local=[_heap newBufferWithLength:size options:MTLResourceStorageModeShared];
        SCRequire(local!=nil,@"SceneKit vertex heap exhausted");
        memcpy(local.contents,(const SCVertex *)city->vertices.contents+mesh->firstVertex,size);
        SCNGeometry *geometry=[SCNGeometry geometryWithSources:Sources(local,mesh) elements:elements];
        geometry.materials=materials;
        SCNVector3 low=SCNVector3FromFloat3(mesh->low),high=SCNVector3FromFloat3(mesh->high);
        [geometry setBoundingBoxMin:&low max:&high];
        SCNNode *node=[SCNNode nodeWithGeometry:geometry];

        [_renderer.scene.rootNode addChildNode:node];
    }
    city->vertices=nil; city->indices=nil;
    free(city->meshes); city->meshes=NULL;
    free(city->draws); city->draws=NULL;
    [SCNTransaction flush];
    return self;
}
- (void)encode:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass
         angle:(float)angle time:(double)time {
    SCFrame camera=SCView(angle);
    memcpy(_current.mutableBytes,&camera,sizeof(camera));
    [_camera simdLookAt:camera.eye.xyz+(simd_float3){-sinf(angle),3.f/65.f,-cosf(angle)}];
    [_renderer renderAtTime:time viewport:CGRectMake(0,0,SCWidth,SCHeight) commandBuffer:command passDescriptor:pass];
}
@end
