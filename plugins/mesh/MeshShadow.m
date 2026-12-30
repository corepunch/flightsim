#import "Mesh.h"

typedef struct { simd_float4x4 clip; } MeshShadowUniform;

// Use the original Blinn lighting, including SceneKit's spot cones and
// attenuation. Subtract the occluded part of the directional light before
// applying an existing coat or chrome finish. Ambient and emission survive.
static NSString *const Body = @"#pragma body\n";
static NSString *const ActorSun =
    @"#pragma arguments\n"
    "texture2d<float> actorCoverage;\n"
    "float4x4 actorClip;\n"
    "#pragma body\n"
    "{\n"
    "float3 ray=(scn_frame.viewTransform*float4(actorClip[1].xyz,0.f)).xyz;\n"
    "float direct=max(0.f,dot(_surface.normal,ray));\n"
    "float3 sunlight=actorClip[2].xyz;\n"
    "float depth=-_surface.position.z;\n"
    "float range=actorClip[1].w;\n"
    "if (sunlight.x>0.f && direct>0.f && depth>0.f && depth<range) {\n"
    "    float2 tc=_surface.position.xy*(actorClip[0].xy/depth)+.5f;\n"
    "    constexpr sampler pixel(coord::normalized,address::clamp_to_edge,filter::nearest);\n"
    "    float cover=actorCoverage.sample(pixel,tc).r*(1.f-smoothstep(.9f*range,range,depth));\n"
    "    float highlight=saturate(dot(_surface.normal,normalize(ray+_surface.view)));\n"
    "    float3 sun=_surface.diffuse.rgb*direct+_surface.specular.rgb*pow(highlight,_surface.shininess);\n"
    "    _output.color.rgb=max(float3(0.f),_output.color.rgb-sun*sunlight*cover*_output.color.a);\n"
    "}\n"
    "}\n";

@implementation MeshShadow {
    id<MTLDevice> _device;
    NSHashTable<SCNMaterial *> *_receivers;
    SCNMaterialProperty *_sun;
    NSValue *_clip;
    BOOL _publish,_unlit;
    NSMutableDictionary<NSString *, NSString *> *_finishes;
    NSMapTable<NSArray *, id<MTLBuffer>> *_skinIndices;
    id<MTLRenderPipelineState> _pipeline;
    NSMapTable<SCNGeometrySource *, id<MTLBuffer>> *_positionBuffers;
    NSMapTable<SCNGeometryElement *, id<MTLBuffer>> *_indexBuffers;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library
                   attachments:(MTLRenderPipelineDescriptor *)d {
    if (!device || !library || !(self=[super init])) return nil;
    _device=device;
    _receivers=NSHashTable.weakObjectsHashTable;
    _finishes=[NSMutableDictionary dictionary];
    d.vertexFunction=[library newFunctionWithName:@"meshReceiverDepth"];
    d.fragmentFunction=[library newFunctionWithName:@"meshReceiverDistance"];
    NSError *error=nil;
    _pipeline=[device newRenderPipelineStateWithDescriptor:d error:&error];
    if (!_pipeline) { NSLog(@"Mesh shadow pipeline: %@",error); return nil; }
    _positionBuffers=[NSMapTable weakToStrongObjectsMapTable];
    _indexBuffers=[NSMapTable weakToStrongObjectsMapTable];
    _skinIndices=[NSMapTable weakToStrongObjectsMapTable];
    return self;
}
- (id<MTLBuffer>)positions:(SCNGeometry *)g {
    id<MTLBuffer> live=MeshSharedVertexBuffer(g);
    if (live) {
        NSUInteger stride=MeshSharedVertexStride(g),count=MeshSharedVertexCount(g);
        return stride>=12 && !(stride&3) && stride<=UINT32_MAX && count && count<=live.length/stride ? live : nil;
    }
    SCNGeometrySource *s=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    if (!s) return nil;
    id<MTLBuffer> cached=[_positionBuffers objectForKey:s];
    if (cached) return cached;
    if (!s.data.length || s.componentsPerVector<3 || !s.floatComponents || s.bytesPerComponent!=4) return nil;
    NSUInteger count=s.vectorCount, stride=s.dataStride ?: 12, offset=s.dataOffset;
    NSData *src=s.data;
    if (!count || offset>src.length || src.length-offset<12 || (count-1)>(src.length-offset-12)/stride) return nil;
    id<MTLBuffer> b=[_device newBufferWithLength:count*12 options:MTLResourceStorageModeShared];
    if (!b) return nil;
    uint8_t *out=b.contents; const uint8_t *bytes=src.bytes+offset;
    for (NSUInteger i=0;i<count;i++) memcpy(out+i*12,bytes+i*stride,12);
    [_positionBuffers setObject:b forKey:s];
    return b;
}
- (id<MTLBuffer>)indices:(SCNGeometryElement *)e {
    id<MTLBuffer> cached=[_indexBuffers objectForKey:e]; if(cached)return cached;
    NSData *data=e.data;
    if (e.primitiveType!=SCNGeometryPrimitiveTypeTriangles || (e.bytesPerIndex!=2 && e.bytesPerIndex!=4)
        || e.primitiveCount<=0 || (NSUInteger)e.primitiveCount>data.length/(3*e.bytesPerIndex)) return nil;
    id<MTLBuffer> b=[_device newBufferWithBytes:data.bytes length:data.length options:MTLResourceStorageModeShared];
    if (b) [_indexBuffers setObject:b forKey:e];
    return b;
}

// The character loader guarantees one immutable, validated UInt16 triangle
// layout per profile. Its opaque subsets share the same position-only shader.
// Keep one depth index buffer per layout, even when many people use that rig.
- (id<MTLBuffer>)skinIndices:(NSArray<SCNGeometryElement *> *)elements {
    id<MTLBuffer> cached=[_skinIndices objectForKey:elements];
    if (cached) return cached;
    NSUInteger bytes=0;
    for (SCNGeometryElement *e in elements) {
        if (e.bytesPerIndex!=2 || e.primitiveType!=SCNGeometryPrimitiveTypeTriangles ||
            e.primitiveRange.location!=NSNotFound || e.primitiveCount<=0 ||
            e.data.length!=(NSUInteger)e.primitiveCount*6) return nil;
        bytes+=e.data.length;
    }
    if (!bytes) return nil;
    id<MTLBuffer> buffer=[_device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    if (!buffer) return nil;
    uint8_t *dst=buffer.contents;
    for (SCNGeometryElement *e in elements) {
        NSData *data=e.data;
        memcpy(dst,data.bytes,data.length);
        dst+=data.length;
    }
    [_skinIndices setObject:buffer forKey:elements];
    return buffer;
}
- (void)dealloc {
    for (SCNMaterial *m in _receivers) {
        if ([m valueForKey:@"actorCoverage"]!=_sun) continue;
        NSMutableDictionary *mods=m.shaderModifiers.mutableCopy;
        NSString *current=mods[SCNShaderModifierEntryPointFragment];
        if ([current hasPrefix:ActorSun]) {
            NSString *finish=[current substringFromIndex:ActorSun.length];
            if (finish.length) mods[SCNShaderModifierEntryPointFragment]=[Body stringByAppendingString:finish];
            else [mods removeObjectForKey:SCNShaderModifierEntryPointFragment];
            m.shaderModifiers=mods;
        }
        [m setValue:nil forKey:@"actorCoverage"];
        [m setValue:nil forKey:@"actorClip"];
    }
}
- (void)receive:(SCNMaterial *)m {
    if ([_receivers containsObject:m] || [m.lightingModelName isEqual:SCNLightingModelConstant]) return;
    NSMutableDictionary *mods=m.shaderModifiers.mutableCopy ?: [NSMutableDictionary dictionary];
    // Damage and livery changes can copy an already bound material. The
    // copy needs subsequent camera transforms even if it has our shader.
    NSString *existing=mods[SCNShaderModifierEntryPointFragment];
    if (![existing hasPrefix:ActorSun]) {
        // A custom fragment with its own declarations is not a plain
        // finish. Leave it intact. Share each supported combination.
        if (existing && ![existing hasPrefix:Body]) return;
        NSString *shader=ActorSun;
        if (existing) {
            shader=_finishes[existing];
            if (!shader) {
                shader=[ActorSun stringByAppendingString:[existing substringFromIndex:Body.length]];
                _finishes[existing]=shader;
            }
        }
        mods[SCNShaderModifierEntryPointFragment]=shader;
        m.shaderModifiers=mods;
    }
    [m setValue:_sun forKey:@"actorCoverage"];
    [m setValue:_clip forKey:@"actorClip"];
    [_receivers addObject:m];
    _publish=YES;
}
- (void)encodeRoot:(SCNNode *)actorRoot encoder:(id<MTLRenderCommandEncoder>)encoder
            camera:(simd_float4x4)camera projection:(simd_float4x4)projection
          coverage:(id<MTLTexture>)coverage sun:(simd_float3)sun sunlight:(simd_float3)sunlight
          distance:(float)distance defaultReceiver:(uint32_t)receiver
             visit:(uint32_t (^)(SCNNode *))visit {
    _drawCalls=_triangles=0;
    BOOL lit=simd_any(sunlight>0);
    if (!actorRoot || (!lit && (!_sun || (_unlit && _sun.contents==coverage)))) return;
    _unlit=!lit;
    _publish=NO;
    if (!_sun) _sun=[SCNMaterialProperty materialPropertyWithContents:coverage];
    if (_sun.contents!=coverage) { _sun.contents=coverage; _publish=YES; }
    // A single screen-space coverage byte survives the stencil pass. Sample
    // it at the visible actor fragment, without projecting into light space.
    simd_float4x4 view=simd_inverse(camera);
    simd_float4x4 lighting={.columns={{projection.columns[0].x*.5f,-projection.columns[1].y*.5f,0,0},
        simd_make_float4(sun,distance),simd_make_float4(sunlight,0),{0,0,0,1}}};
    NSValue *clip=[NSValue valueWithSCNMatrix4:SCNMatrix4FromMat4(lighting)];
    if (![_clip isEqual:clip]) {
        _publish=YES;
        _clip=clip;
        for (SCNMaterial *m in _receivers) [m setValue:_clip forKey:@"actorClip"];
    }
    if (lit) {
        [encoder setRenderPipelineState:_pipeline];
        [self draw:actorRoot view:simd_mul(projection,view) eye:camera.columns[3].xyz encoder:encoder receiver:receiver visit:visit];
    }
    // Publish the receiver transform for this same scene draw. Otherwise the
    // first frame has no city shadows and a moving camera lags by a frame.
    if (_publish) [SCNTransaction flush];
}
- (SCNGeometry *)geometryForNode:(SCNNode *)node eye:(simd_float3)eye {
    SCNGeometry *base=node.geometry;
    if (!base.levelsOfDetail.count) return base;
    SCNVector3 center=SCNVector3Zero; SCNVector3 lo={0,0,0},hi={0,0,0};
    if (![base getBoundingBoxMin:&lo max:&hi]) return base;
    center=SCNVector3Make((lo.x+hi.x)*.5,(lo.y+hi.y)*.5,(lo.z+hi.z)*.5);
    simd_float3 world=simd_mul(node.simdWorldTransform,(simd_float4){center.x,center.y,center.z,1}).xyz;
    float distance=simd_distance(eye,world);
    SCNGeometry *selected=base;
    for (SCNLevelOfDetail *lod in base.levelsOfDetail) {
        if (lod.worldSpaceDistance>0 && distance>=lod.worldSpaceDistance && lod.geometry) selected=lod.geometry;
    }
    return selected;
}
// Homogeneous camera-frustum test. A caster outside the camera can still
// shade the street, so this rejects only its receiver depth submission.
static BOOL ReceiverIntersects(SCNGeometry *g,simd_float4x4 clip) {
    SCNVector3 lo,hi;
    if (![g getBoundingBoxMin:&lo max:&hi]) return YES;
    simd_float3 a=SCNVector3ToFloat3(lo),b=SCNVector3ToFloat3(hi);
    simd_float4 c=simd_mul(clip,simd_make_float4((a+b)*.5f,1));
    simd_float3 e=(b-a)*.5f;
    simd_float4 r=simd_abs(clip.columns[0])*e.x+simd_abs(clip.columns[1])*e.y+simd_abs(clip.columns[2])*e.z;
    return c.z+r.z>=0 && c.z-r.z<=c.w+r.w && !simd_any(simd_abs(c.xy)-r.xy>c.w+r.w);
}

- (void)drawGeometry:(SCNGeometry *)g clip:(simd_float4x4)clip encoder:(id<MTLRenderCommandEncoder>)encoder {
    NSArray<SCNMaterial *> *materials=g.materials;
    for (SCNMaterial *m in materials) [self receive:m];
    id<MTLBuffer> vertices=[self positions:g];
    if (!vertices) return;
    MeshShadowUniform u={clip};
    uint32_t stride=(uint32_t)(MeshSharedVertexBuffer(g) ? MeshSharedVertexStride(g) : 12);
    [encoder setVertexBuffer:vertices offset:0 atIndex:0];
    [encoder setVertexBytes:&u length:sizeof(u) atIndex:1];
    [encoder setVertexBytes:&stride length:sizeof(stride) atIndex:2];
    NSArray *skin=MeshOpaqueTriangles(g);
    if (skin) {
        id<MTLBuffer> indices=[self skinIndices:skin];
        if (indices) {
            [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:indices.length/2
                indexType:MTLIndexTypeUInt16 indexBuffer:indices indexBufferOffset:0];
            ++_drawCalls;
            _triangles+=indices.length/6;
            return;
        }
    }
    for (NSUInteger i=0;i<g.geometryElementCount;i++) {
        SCNMaterial *m=materials.count ? materials[i%materials.count] : nil;
        // Glass, decals and costume overlays receive lighting but do not
        // close the entire window or panel in the receiver surface.
        if (m && (!m.writesToDepthBuffer || m.transparency<=0)) continue;
        SCNGeometryElement *e=[g geometryElementAtIndex:i];
        id<MTLBuffer> indices=[self indices:e];
        if (!indices) continue;
        NSRange range=e.primitiveRange;
        // SceneKit encodes the whole element as {NSNotFound, 0}.
        if (range.location==NSNotFound) range=NSMakeRange(0,e.primitiveCount);
        NSUInteger first=range.location,count=range.length;
        if (!count || first>(NSUInteger)e.primitiveCount || count>(NSUInteger)e.primitiveCount-first) continue;
        [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:count*3
            indexType:e.bytesPerIndex==2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32
            indexBuffer:indices indexBufferOffset:first*3*e.bytesPerIndex];
        ++_drawCalls;
        _triangles+=count;
    }
}
- (void)draw:(SCNNode *)node view:(simd_float4x4)view eye:(simd_float3)eye
     encoder:(id<MTLRenderCommandEncoder>)encoder receiver:(uint32_t)receiver visit:(uint32_t (^)(SCNNode *))visit {
    if (node.hidden || node.opacity<=0) return;
    receiver=visit(node) ?: receiver;
    if (node.geometry && node.castsShadow) {
        SCNGeometry *g=[self geometryForNode:node eye:eye];
        simd_float4x4 clip=simd_mul(view,node.simdWorldTransform);
        if (g && ReceiverIntersects(g,clip)) {
            [encoder setStencilReferenceValue:receiver];
            [self drawGeometry:g clip:clip encoder:encoder];
        }
    }
    for (SCNNode *child in node.childNodes) [self draw:child view:view eye:eye encoder:encoder receiver:receiver visit:visit];
}
@end
