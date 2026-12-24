#import "DHullGridLight.h"
#import <math.h>

// A real imported hull has separate vertex/normal streams with matched row
// indices. Never guess a face normal or replace missing geometry with a box.
static BOOL HasRows(SCNGeometrySource *s,NSUInteger count,NSUInteger components) {
    if(!s||s.vectorCount!=count||s.componentsPerVector<components||!count||s.bytesPerComponent<=0)return NO;
    NSUInteger width=(NSUInteger)s.componentsPerVector*s.bytesPerComponent;
    return s.dataStride>=width&&s.dataOffset<=s.data.length&&width<=s.data.length-s.dataOffset
        &&count-1<=(s.data.length-s.dataOffset-width)/s.dataStride;
}
static simd_float3 ReadFloat3(SCNGeometrySource *source,NSUInteger i) {
    float p[3];memcpy(p,(const uint8_t *)source.data.bytes+source.dataOffset+i*source.dataStride,sizeof(p));
    return (simd_float3){p[0],p[1],p[2]};
}
static simd_float4 ReadColour(SCNGeometrySource *source,NSUInteger i) {
    if(!source)return (simd_float4){1,1,1,1};
    simd_float4 c={1,1,1,1};const uint8_t *base=(const uint8_t *)source.data.bytes+source.dataOffset+i*source.dataStride;
    for(NSUInteger j=0;j<MIN((NSUInteger)4,source.componentsPerVector);j++){
        if(source.floatComponents){float f;memcpy(&f,base+j*sizeof(float),sizeof(f));c[j]=f;}else c[j]=base[j]/255.f;
    }
    return c;
}
static BOOL Finite3(simd_float3 x){return isfinite(x.x)&&isfinite(x.y)&&isfinite(x.z);}
static simd_float3 Reflect(WorldLightSample s,simd_float3 normal) {
    // Same byte-normalized ambient/directional convention as the existing Q3
    // world vertex-light stream, without a camera lamp, ambient boost, or AO
    // baked into the texture a second time. Direction is toward the light.
    return simd_clamp(s.ambient+s.directed*fmaxf(0,simd_dot(normal,s.direction)),(simd_float3){0},(simd_float3){1,1,1});
}
static simd_float3 TransformPoint(simd_float4x4 m,simd_float3 p){simd_float4 q=simd_mul(m,(simd_float4){p.x,p.y,p.z,1});return (simd_float3){q.x,q.y,q.z};}
static simd_float3 RotateNormal(simd_float3x3 m,simd_float3 p){return simd_normalize(simd_mul(m,p));}

@implementation DHullGridLight {
    __weak SCNNode *_model;
    SCNGeometry *_exterior;
    NSArray<SCNGeometrySource *> *_streams;
    NSArray<SCNMaterial *> *_materials;
    NSArray<NSString *> *_lightingNames;
    NSArray *_modifiers;
    NSData *_probePoints,*_probeIndex,*_normals,*_albedo;
    NSMutableData *_samples;
    simd_float3 _centre;
    __weak id<WorldIlluminationV1> _world;
    simd_float4x4 _prior;
    float _elapsed;
    BOOL _active;
    NSUInteger _vertexCount,_probeCount,_revision;
}
- (instancetype)initWithModel:(SCNNode *)model {
    if(!(self=[super init]))return nil;
    _model=model;_exterior=model.geometry;
    SCNGeometrySource *p=[_exterior geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    SCNGeometrySource *n=[_exterior geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
    SCNGeometrySource *c=[_exterior geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    NSUInteger count=p.vectorCount;
    if(!HasRows(p,count,3)||!HasRows(n,count,3)||!p.floatComponents||!n.floatComponents
        ||p.bytesPerComponent!=4||n.bytesPerComponent!=4||
        (c&&(!HasRows(c,count,3)||(c.floatComponents?c.bytesPerComponent!=4:c.bytesPerComponent!=1)))){
        NSLog(@"Driftline hull lightgrid: unsupported exact imported vertex/normal/colour streams");return self;
    }
    // OBJ-derived native meshes split many corners for UVs and hard normals.
    // Lightgrid itself depends only on the exact position. Deduplicate those
    // positions once, retaining the original per-corner normal and paint.
    if(count>UINT32_MAX)return self;
    NSMutableData *points=[NSMutableData data],*indexes=[NSMutableData dataWithLength:count*sizeof(uint32_t)];
    NSMutableDictionary<NSData *,NSNumber *> *unique=[NSMutableDictionary dictionary];
    uint32_t *probeIndex=indexes.mutableBytes;
    NSMutableData *nd=[NSMutableData dataWithLength:count*sizeof(simd_float3)],*cd=[NSMutableData dataWithLength:count*sizeof(simd_float4)];
    simd_float3 *nv=nd.mutableBytes;simd_float4 *cv=cd.mutableBytes;
    simd_float3 lo={INFINITY,INFINITY,INFINITY},hi=-lo;
    for(NSUInteger i=0;i<count;i++){
        simd_float3 vp=ReadFloat3(p,i),vn=ReadFloat3(n,i);simd_float4 vc=ReadColour(c,i);
        if(!Finite3(vp)||!Finite3(vn)||simd_length_squared(vn)<1.e-10f||!isfinite(vc.x)||!isfinite(vc.y)||!isfinite(vc.z)||!isfinite(vc.w))return self;
        NSData *key=[NSData dataWithBytes:&vp length:3*sizeof(float)];NSNumber *index=unique[key];
        if(!index){index=@(points.length/sizeof(simd_float3));unique[key]=index;[points appendBytes:&vp length:sizeof(simd_float3)];}
        probeIndex[i]=index.unsignedIntValue;
        nv[i]=simd_normalize(vn);cv[i]=simd_clamp(vc,(simd_float4){0},(simd_float4){1,1,1,1});lo=simd_min(lo,vp);hi=simd_max(hi,vp);
    }
    _vertexCount=count;_probeCount=points.length/sizeof(simd_float3);_probePoints=points;_probeIndex=indexes;
    _samples=[NSMutableData dataWithLength:_probeCount*sizeof(WorldLightSample)];
    _normals=nd;_albedo=cd;_centre=(lo+hi)*.5f;
    NSMutableArray *streams=[NSMutableArray array];for(SCNGeometrySource *s in _exterior.geometrySources)if(![s.semantic isEqual:SCNGeometrySourceSemanticColor])[streams addObject:s];_streams=[streams copy];
    _materials=_exterior.materials;NSMutableArray *names=[NSMutableArray array],*mods=[NSMutableArray array];
    for(SCNMaterial *m in _materials){[names addObject:m.lightingModelName];[mods addObject:m.shaderModifiers?:NSNull.null];}
    _lightingNames=[names copy];_modifiers=[mods copy];
    return self;
}
- (void)restoreExterior {
    if(!_active)return;
    for(NSUInteger i=0;i<_materials.count;i++){
        SCNMaterial *m=_materials[i];m.lightingModelName=_lightingNames[i];
        m.shaderModifiers=_modifiers[i]==NSNull.null?nil:_modifiers[i];
    }
    _model.geometry=_exterior;_active=NO;_world=nil;_elapsed=0;
}
- (void)updateWithWorld:(id<WorldIlluminationV1>)world localTransform:(simd_float4x4)transform dt:(float)dt {
    if(!world||!_vertexCount){[self restoreExterior];return;}
    _elapsed+=MAX(0,dt);
    if(_active&&_world==world){
        // Static berth occupants never allocate or resample in subsequent
        // frames. One moving hull updates only when it moves by a meaningful
        // fraction of the existing 2m Q3 grid, at most 12.5 times per second.
        float turn=0;for(int j=0;j<3;j++)turn=fmaxf(turn,simd_length(transform.columns[j]-_prior.columns[j]));
        float shift=simd_length(transform.columns[3]-_prior.columns[3]);
        if(_elapsed<.08f||(shift<.16f&&turn<.045f))return;
    }
    simd_float3x3 matrix={ (simd_float3){transform.columns[0].x,transform.columns[0].y,transform.columns[0].z},
                           (simd_float3){transform.columns[1].x,transform.columns[1].y,transform.columns[1].z},
                           (simd_float3){transform.columns[2].x,transform.columns[2].y,transform.columns[2].z} };
    if(!isfinite(simd_determinant(matrix))||fabsf(simd_determinant(matrix))<1.e-8f){[self restoreExterior];return;}
    simd_float3x3 normalMatrix=simd_transpose(simd_inverse(matrix));
    WorldLightSample centre;
    // Once the hull's centre leaves the map's genuine probe domain, restore
    // its actual exterior material rather than projecting the station onto
    // unrelated sector space. Missing edge/embedded corners use centre.
    if(![world sampleLightAt:TransformPoint(transform,_centre) result:&centre]){[self restoreExterior];return;}
    const simd_float3 *points=_probePoints.bytes,*n=_normals.bytes;const simd_float4 *a=_albedo.bytes;const uint32_t *indexes=_probeIndex.bytes;
    WorldLightSample *samples=_samples.mutableBytes;
    for(NSUInteger i=0;i<_probeCount;i++)if(![world sampleLightAt:TransformPoint(transform,points[i]) result:&samples[i]])samples[i]=centre;
    NSMutableData *body=[NSMutableData dataWithLength:_vertexCount*sizeof(simd_float4)];simd_float4 *col=body.mutableBytes;
    for(NSUInteger i=0;i<_vertexCount;i++){
        simd_float3 light=Reflect(samples[indexes[i]],RotateNormal(normalMatrix,n[i]));
        col[i]=(simd_float4){a[i].x*light.x,a[i].y*light.y,a[i].z*light.z,a[i].w};
    }
    SCNGeometrySource *colour=[SCNGeometrySource geometrySourceWithData:body semantic:SCNGeometrySourceSemanticColor vectorCount:_vertexCount floatComponents:YES componentsPerVector:4 bytesPerComponent:sizeof(float) dataOffset:0 dataStride:sizeof(simd_float4)];
    SCNGeometry *g=[SCNGeometry geometryWithSources:[_streams arrayByAddingObject:colour] elements:_exterior.geometryElements];
    g.name=_exterior.name;g.materials=_materials;
    if(!_active){
        for(NSUInteger i=0;i<_materials.count;i++){
            SCNMaterial *m=_materials[i];m.lightingModelName=SCNLightingModelConstant;
            // Vertex irradiance lights the reflecting surface; the existing
            // livery Multiply belongs to reflection too, never to the powered
            // navigation/engine emissive lens. Retain the original fragment
            // rolloff and any existing independent material modifiers.
            NSMutableDictionary *mods=[m.shaderModifiers mutableCopy]?:[NSMutableDictionary dictionary];
            NSString *surface=mods[SCNShaderModifierEntryPointSurface]?:@"#pragma body\n";
            mods[SCNShaderModifierEntryPointSurface]=[surface stringByAppendingString:@"\n_surface.diffuse.rgb *= _surface.multiply.rgb;\n_surface.multiply.rgb = 1.0;\n"];
            m.shaderModifiers=mods;
        }
    }
    _model.geometry=g;_world=world;_prior=transform;_elapsed=0;_active=YES;_revision++;
}
@end
