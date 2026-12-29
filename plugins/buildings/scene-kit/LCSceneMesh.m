#import "LCScene.h"
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import "../../mesh/MeshBuildingVertex.h"
#import "../../mesh/Mesh.h"

NSArray<SCNGeometrySource *> *LCSceneMeshSources(NSData *stream) {
    // The native City packet is 8 interleaved authored floats. Use the same
    // neutral SceneKit geometry adapter as BSP without changing that layout.
    return @[MeshFloatSource(stream,SCNGeometrySourceSemanticVertex,3,0,LCMeshStride),
             MeshFloatSource(stream,SCNGeometrySourceSemanticNormal,3,3*sizeof(float),LCMeshStride),
             MeshFloatSource(stream,SCNGeometrySourceSemanticTexcoord,2,6*sizeof(float),LCMeshStride)];
}

static NSArray<SCNGeometrySource *> *LCSceneAttributes(NSData *vertices, NSData *colors) {
    SCNGeometrySource *color=MeshFloatSource(colors,SCNGeometrySourceSemanticColor,4,0,4*sizeof(float));
    return [LCSceneMeshSources(vertices) arrayByAddingObject:color];
}
static NSArray<SCNGeometrySource *> *LCSceneSources(LCMesh *mesh) {
    return LCSceneAttributes(mesh.vertices, mesh.colors);
}

static SCNNode *LCSceneNode(NSArray<SCNGeometrySource *> *sources, NSArray<SCNGeometryElement *> *elements,
                            NSArray<SCNMaterial *> *materials) {
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:elements];
    geometry.materials = materials;
    return [SCNNode nodeWithGeometry:geometry];
}

@interface LCPreparedIndexGroup : NSObject
@property(nonatomic) NSInteger slot;
@property(nonatomic) NSUInteger width;
@property(nonatomic) NSUInteger uncompressedLength;
@property(nonatomic,strong) NSData *indices;
@end
@implementation LCPreparedIndexGroup
@end

// A prepared street cell can spend its entire lifetime outside the active
// window. Compress on its worker and expand only when publishing the cell.
static NSData *LCStoreStream(NSData *stream) {
    if (stream.length<4096) return stream;
    NSData *packed=[stream compressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZ4 error:NULL];
    return packed.length && packed.length<stream.length ? packed : stream;
}

static NSData *LCReadStream(NSData *stream,NSUInteger length) {
    if (stream.length==length) return stream;
    NSData *plain=[stream decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZ4 error:NULL];
    return plain.length==length ? plain : nil;
}

@implementation LCPreparedSceneMesh {
    NSData *_vertices, *_colors;
    NSUInteger _vertexBytes;
    NSArray<LCPreparedIndexGroup *> *_groups;
}
- (NSUInteger)storedAttributeBytes {
    return _vertices.length + _colors.length;
}
- (instancetype)initWithMesh:(LCMesh *)mesh {
    if (!(self = [super init])) return nil;
    _vertexBytes = mesh.vertices.length;
    _attributeBytes = _vertexBytes + mesh.colors.length;
    _vertices = LCStoreStream(mesh.vertices);
    _colors = LCStoreStream(mesh.colors);
    NSUInteger vertexCount = _vertexBytes / LCMeshStride;
    NSMutableArray *groups = [NSMutableArray arrayWithCapacity:mesh.groups.count];
    for (LCMeshGroup *source in mesh.groups) {
        NSUInteger width;
        NSData *data = MeshCompactTriangleIndices(source.indices, vertexCount, &width);
        if (!data) [NSException raise:NSInternalInconsistencyException format:@"Invalid city mesh group for material %ld", (long)source.slot];
        LCPreparedIndexGroup *group = [LCPreparedIndexGroup new];
        group.slot = source.slot;
        group.width = width;
        group.uncompressedLength = data.length;
        group.indices = LCStoreStream(data);
        _storedIndexBytes += group.indices.length;
        _indexBytes += data.length;
        _indexBytesSaved += source.indices.length - data.length;
        [groups addObject:group];
    }
    _groups = groups.copy;
    return self;
}
- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette {
    if (!_groups.count) return nil;
    NSData *vertices=LCReadStream(_vertices,_vertexBytes);
    NSData *colors=LCReadStream(_colors,_attributeBytes-_vertexBytes);
    if (!vertices || !colors) return nil;
    NSMutableArray *elements = [NSMutableArray arrayWithCapacity:_groups.count];
    NSMutableArray *materials = [NSMutableArray arrayWithCapacity:_groups.count];
    for (LCPreparedIndexGroup *group in _groups) {
        if (group.slot < 0 || (NSUInteger)group.slot >= palette.count)
            [NSException raise:NSInternalInconsistencyException format:@"Invalid city mesh group for material %ld", (long)group.slot];
        NSData *indices = LCReadStream(group.indices, group.uncompressedLength);
        if (!indices) return nil;
        [elements addObject:MeshTriangles(indices, group.width)];
        [materials addObject:palette[group.slot]];
    }
    return LCSceneNode(LCSceneAttributes(vertices, colors), elements, materials);
}
@end
static SCNNode *LCSceneGroups(NSArray<LCMeshGroup *> *groups,NSArray<SCNGeometrySource *> *sources,NSArray<SCNMaterial *> *palette,NSHashTable<NSData *> *pool) {
    if(!groups.count)return nil;
    NSUInteger vertexCount=sources.firstObject.vectorCount;
    NSMutableArray *elements=[NSMutableArray array],*materials=[NSMutableArray array];
    for(LCMeshGroup *group in groups) {
        SCNGeometryElement *element=MeshCompactTriangleElementInPool(group.indices,vertexCount,pool);
        if(!element || group.slot<0 || (NSUInteger)group.slot>=palette.count)
            [NSException raise:NSInternalInconsistencyException format:@"Invalid city mesh group for material %ld",(long)group.slot];
        [elements addObject:element];
        [materials addObject:palette[group.slot]];
    }
    return LCSceneNode(sources, elements, materials);
}
SCNNode *LCSceneMeshNode(LCMesh *mesh, NSArray<SCNMaterial *> *palette) {
    return LCSceneMeshNodeWithIndexPool(mesh,palette,nil);
}
SCNNode *LCSceneMeshNodeWithIndexPool(LCMesh *mesh, NSArray<SCNMaterial *> *palette, NSHashTable<NSData *> *pool) {
    if(!mesh)return nil;
    return LCSceneGroups(mesh.groups,LCSceneSources(mesh),palette,pool);
}

SCNMaterial *LCSceneTexture(NSString *file, BOOL tiled) {
    SCNMaterial *m = [SCNMaterial material];
    m.name = file;
    m.lightingModelName = SCNLightingModelLambert;
    m.locksAmbientWithDiffuse = YES;
    m.diffuse.contents = LCBuildingTextureFile(file);
    m.diffuse.wrapS = m.diffuse.wrapT = tiled ? SCNWrapModeRepeat : SCNWrapModeClamp;
    m.diffuse.mipFilter = SCNFilterModeLinear;
    m.diffuse.maxAnisotropy = tiled ? 4 : 8;
    return m;
}

NSArray<SCNMaterial *> *LCSceneBalconyMaterials(void) {
    static NSArray *materials;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SCNMaterial *concrete = LCSceneTexture(@"concrete_floor_02.jpg",YES);
        LCUseVertexVisibility(concrete,NO);
        concrete.diffuse.contentsTransform = SCNMatrix4MakeScale(.5,.5,1);
        materials = @[concrete];
    });
    return materials;
}

typedef SCNNode *(^LCMakePart)(LCMesh *,int,NSArray *,NSArray *);
static void LCInstallParts(LCBuildingOutput *output, SCNNode *root, NSArray *materials, LCMakePart make) {
    LCMesh *meshes[] = {output.shell,output.upper,output.street,output.balconies};
    NSArray *names = @[@"shell",@"features",@"street",@"balconies"];
    for (int i=0; i<4; i++) if (meshes[i]) {
        if(i==0) {
            // The opaque shell and both decal layers share the identical
            // interleaved geometry/colour backing. Different chart pages are
            // batched by material; signature overpaint stays after primary
            // alpha without extra depth displacement, shadows or per-mark nodes.
            NSMutableArray *opaque=[NSMutableArray array],*art=[NSMutableArray array],*overpaint=[NSMutableArray array];
            for(LCMeshGroup *g in meshes[i].groups) {
                if(LCMeshIsStreetArtOverpaint(g.slot))[overpaint addObject:g];
                else if(LCMeshIsStreetArt(g.slot))[art addObject:g];
                else [opaque addObject:g];
            }
            if(art.count || overpaint.count) {
                SCNNode *node=make(meshes[i],i,opaque,materials);
                if(node){node.name=names[i];[root addChildNode:node];}
                NSCAssert(art.count || !overpaint.count,@"Unowned graffiti overpaint");
                SCNNode *decal=make(meshes[i],i,art,materials);
                if(decal){decal.name=@"street-art";decal.renderingOrder=2;decal.castsShadow=NO;[root addChildNode:decal];}
                SCNNode *tag=make(meshes[i],i,overpaint,materials);
                if(tag){tag.name=@"street-art-overpaint";tag.renderingOrder=3;tag.castsShadow=NO;[root addChildNode:tag];}
                continue;
            }
        }
        SCNNode *node = make(meshes[i],i,meshes[i].groups,i==3 ? LCSceneBalconyMaterials() : materials);
        node.name = names[i];
        [root addChildNode:node];
    }
}

void LCSceneInstallBuilding(LCBuildingOutput *output, SCNNode *root, NSArray<SCNMaterial *> *materials) {
    __block NSArray *sources=nil;
    __block int previous=-1;
    LCInstallParts(output,root,materials,^(LCMesh *mesh,int i,NSArray *groups,NSArray *palette) {
        if (previous!=i) { sources=LCSceneSources(mesh); previous=i; }
        return LCSceneGroups(groups,sources,palette,nil);
    });
}

// MARK: - Compact static buildings

static char LCBufferKey;
id<MTLBuffer> LCBuildingVertexBuffer(SCNGeometry *geometry) {
    return objc_getAssociatedObject(geometry,&LCBufferKey);
}

typedef struct {
    NSUInteger count, offset, stride;
    float origin[3];
    simd_float3 low, high;
} LCStreamRange;

static BOOL LCMeasureStream(LCMesh *mesh, LCStreamRange *r) {
    const float *v=mesh.vertices.bytes;
    r->count=mesh.vertices.length/LCMeshStride;
    if (!r->count || mesh.vertices.length%LCMeshStride || mesh.colors.length!=r->count*16) return NO;
    simd_float3 low={INFINITY,INFINITY,INFINITY}, high=-low;
    BOOL tiled=NO;
    for (NSUInteger i=0;i<r->count;i++,v+=8) {
        simd_float3 p={v[0],v[1],v[2]};
        low=simd_min(low,p);
        high=simd_max(high,p);
        if (v[6]<0 || v[6]>1 || v[7]<0 || v[7]>1) tiled=YES;
    }
    for (int j=0;j<3;j++) r->origin[j]=roundf((low[j]+high[j])*.5f);
    r->stride=tiled ? sizeof(MeshTiledBuildingVertex) : sizeof(MeshBuildingVertex);
    return YES;
}

static const char *LCWriteStream(LCMesh *mesh, LCStreamRange *r, uint8_t *bytes) {
    const float *v=mesh.vertices.bytes, *c=mesh.colors.bytes;
    BOOL tiled=r->stride==sizeof(MeshTiledBuildingVertex);
    r->low=(simd_float3){INFINITY,INFINITY,INFINITY}; r->high=-r->low;
    for (NSUInteger i=0;i<r->count;i++,v+=8,c+=4) {
        uint8_t *row=bytes+r->offset+i*r->stride;
        MeshBuildingVertex *packed=(MeshBuildingVertex *)row;
        int16_t *tile=tiled ? ((MeshTiledBuildingVertex *)row)->tile : NULL;
        if (!MeshPackBuildingVertex(packed,tile,r->origin,v,c)) return "vertex range or UV precision";
        for (int j=0;j<3;j++) {
            float x=packed->xyz[j]/32767.f;
            r->low[j]=fminf(r->low[j],x);
            r->high[j]=fmaxf(r->high[j],x);
        }
    }
    // A very narrow trim can collapse on the section grid. Keep the
    // original part if any authored triangle loses its winding.
    const float *original=mesh.vertices.bytes;
    for (LCMeshGroup *group in mesh.groups) {
        const uint32_t *ids=group.indices.bytes;
        if (group.indices.length%(3*sizeof(uint32_t))) return "index length";
        for (NSUInteger t=0;t<group.indices.length/sizeof(uint32_t);t+=3) {
            simd_float3 p[3],q[3];
            for (int j=0;j<3;j++) {
                NSUInteger index=ids[t+j];
                if (index>=r->count) return "index range";
                const float *a=original+index*8;
                const MeshBuildingVertex *b=(const MeshBuildingVertex *)(bytes+r->offset+index*r->stride);
                p[j]=(simd_float3){a[0],a[1],a[2]};
                q[j]=(simd_float3){b->xyz[0],b->xyz[1],b->xyz[2]};
            }
            simd_float3 before=simd_cross(p[1]-p[0],p[2]-p[0]);
            simd_float3 after=simd_cross(q[1]-q[0],q[2]-q[0]);
            if (simd_length_squared(before)>0 ? simd_dot(before,after)<=0 : simd_length_squared(after)>0)
                return "triangle winding";
        }
    }
    return NULL;
}

static NSArray *LCStreamSources(id<MTLBuffer> buffer, LCStreamRange r) {
    SCNGeometrySource *(^source)(MTLVertexFormat,NSString *,NSUInteger)=
    ^(MTLVertexFormat format,NSString *semantic,NSUInteger offset) {
        return [SCNGeometrySource geometrySourceWithBuffer:buffer vertexFormat:format semantic:semantic
            vertexCount:r.count dataOffset:r.offset+offset dataStride:r.stride];
    };
    SCNGeometrySource *p=source(MTLVertexFormatShort3Normalized,SCNGeometrySourceSemanticVertex,offsetof(MeshBuildingVertex,xyz));
    SCNGeometrySource *n=source(MTLVertexFormatChar3Normalized,SCNGeometrySourceSemanticNormal,offsetof(MeshBuildingVertex,normal));
    SCNGeometrySource *uv=source(MTLVertexFormatUShort2Normalized,SCNGeometrySourceSemanticTexcoord,offsetof(MeshBuildingVertex,uv));
    SCNGeometrySource *c=source(MTLVertexFormatFloat4,SCNGeometrySourceSemanticColor,offsetof(MeshBuildingVertex,color));
    if (!p || !n || !uv || !c) return nil;
    if (r.stride==sizeof(MeshBuildingVertex)) return @[p,n,uv,c];
    SCNGeometrySource *tile=source(MTLVertexFormatShort2Normalized,SCNGeometrySourceSemanticTexcoord,offsetof(MeshTiledBuildingVertex,tile));
    return tile ? @[p,n,uv,tile,c] : nil;
}

@implementation LCBuildingStreams {
    id<MTLDevice> _device;
    NSMapTable<SCNMaterial *,SCNMaterial *> *_tiled;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device {
    if (!(self=[super init]) || !device) return nil;
    _device=device;
    _tiled=[NSMapTable weakToWeakObjectsMapTable];
    return self;
}
- (SCNMaterial *)tiledMaterial:(SCNMaterial *)base {
    SCNMaterial *material=[_tiled objectForKey:base];
    if (material) return material;
    material=[base copy];
    NSMutableDictionary *shaders=[material.shaderModifiers mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *stage=SCNShaderModifierEntryPointGeometry;
    shaders[stage]=LCShaderExtension(shaders[stage],nil,nil,
        @"_geometry.texcoords[0] += round(_geometry.texcoords[1] * 32767.0);");
    material.shaderModifiers=shaders;
    [_tiled setObject:material forKey:base];
    if (_didResolve) _didResolve(material);
    return material;
}

// One immutable buffer per cell publication, shared by every part and both
// decal passes. Never overwrite bytes still referenced by an earlier frame.
- (void)install:(LCBuildingOutput *)output root:(SCNNode *)root palette:(NSArray<SCNMaterial *> *)palette {
    LCMesh *meshes[]={output.shell,output.upper,output.street,output.balconies};
    LCStreamRange ranges[4]={0};
    NSUInteger bytes=0;
    for (int i=0;i<4;i++) if (meshes[i]) {
        LCStreamRange *r=&ranges[i];
        if (!LCMeasureStream(meshes[i],r) || r->count>(NSUIntegerMax-bytes)/r->stride) {
            LCSceneInstallBuilding(output,root,palette);
            return;
        }
        bytes+=r->count*r->stride;
    }
    if (!bytes) return;
    id<MTLBuffer> buffer=[_device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    if (!buffer) { LCSceneInstallBuilding(output,root,palette); return; }
    // One thin trim must not force unrelated meshes back to float. Keep
    // shell and its decal layers together, and never publish unused tails.
    NSUInteger used=0;
    for (int i=0;i<4;i++) if (meshes[i]) {
        LCStreamRange *r=&ranges[i];
        r->offset=used;
        const char *reason=LCWriteStream(meshes[i],r,buffer.contents);
        if (reason) {
            if (_didFallback) _didFallback(i,reason);
            r->count=0;
        } else used+=r->count*r->stride;
    }
    if (!used) { LCSceneInstallBuilding(output,root,palette); return; }
    if (used<bytes) {
        buffer=[_device newBufferWithBytes:buffer.contents length:used options:MTLResourceStorageModeShared];
        if (!buffer) { LCSceneInstallBuilding(output,root,palette); return; }
    }
    buffer.label=@"Buildings: static cell";
    NSArray *sources[4]={nil};
    for (int i=0;i<4;i++) if (meshes[i]) {
        sources[i]=ranges[i].count ? LCStreamSources(buffer,ranges[i]) : LCSceneSources(meshes[i]);
        if (!sources[i]) { LCSceneInstallBuilding(output,root,palette); return; }
    }
    // LCInstallParts calls the block synchronously.
    NSArray * __strong *streams=sources;
    const LCStreamRange *parts=ranges;
    LCInstallParts(output,root,palette,^(LCMesh *unused,int i,NSArray *groups,NSArray *materials) {
        (void)unused;
        SCNNode *node=LCSceneGroups(groups,streams[i],materials,nil);
        LCStreamRange r=parts[i];
        if (!node || !r.count) return node;
        if (r.stride==sizeof(MeshTiledBuildingVertex)) {
            NSMutableArray *decoded=[NSMutableArray arrayWithCapacity:groups.count];
            for (SCNMaterial *base in node.geometry.materials) [decoded addObject:[self tiledMaterial:base]];
            node.geometry.materials=decoded;
        }
        objc_setAssociatedObject(node.geometry,&LCBufferKey,buffer,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SCNVector3 lo=SCNVector3FromFloat3(r.low),hi=SCNVector3FromFloat3(r.high);
        [node.geometry setBoundingBoxMin:&lo max:&hi];
        node.simdPosition=(simd_float3){r.origin[0],r.origin[1],r.origin[2]};
        node.simdScale=(simd_float3){1,1,1}*(32767.f/MeshBuildingUnits);
        return node;
    });
}
@end
