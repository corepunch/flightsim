#import "BSPGeometry.h"
#import "../../mesh/Mesh.h"

enum { PageSize=1024 };
@implementation BSPLightmapPage {
    NSMutableData *_pixels;
    int _x,_y,_row;
}
- (instancetype)init {
    if ((self=[super init])) {
        _pixels=[NSMutableData dataWithLength:PageSize*4];
        memset(_pixels.mutableBytes,255,4);
        _x=2; _row=1;
    }
    return self;
}
- (int)height { return (int)(_pixels.length/(PageSize*4)); }
- (BOOL)placeRGB:(const uint8_t *)rgb width:(int)w height:(int)h origin:(simd_float2 *)origin {
    if (!rgb) { *origin=simd_make_float2(.5f,.5f); return YES; }
    if (w>PageSize-2 || h>PageSize-2 || w<1 || h<1) return NO;
    if (_x+w+2>PageSize) { _x=0; _y+=_row; _row=0; }
    if (_y+h+2>PageSize) return NO;
    _row=MAX(_row,h+2);
    _pixels.length=MAX(_pixels.length,(NSUInteger)(_y+_row)*PageSize*4);
    uint8_t *dst=_pixels.mutableBytes;
    for (int t=-1;t<=h;t++) for (int s=-1;s<=w;s++) {
        int sample=MAX(0,MIN(t,h-1))*w+MAX(0,MIN(s,w-1));
        uint8_t *p=dst+4*((_y+t+1)*PageSize+_x+s+1);
        memcpy(p,rgb+3*sample,3); p[3]=255;
    }
    *origin=simd_make_float2(_x+1.5f,_y+1.5f);
    _x+=w+2;
    return YES;
}
- (CGImageRef)newImage {
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=[self newImageWithColorSpace:space];
    CGColorSpaceRelease(space);
    return image;
}
- (CGImageRef)newImageWithColorSpace:(CGColorSpaceRef)space {
    CGDataProviderRef data=CGDataProviderCreateWithCFData((__bridge CFDataRef)_pixels);
    CGImageRef image=CGImageCreate(PageSize,self.height,8,32,PageSize*4,space,(CGBitmapInfo)kCGImageAlphaNoneSkipLast,
                                    data,NULL,false,kCGRenderingIntentDefault);
    CGDataProviderRelease(data);
    return image;
}
@end

@implementation BSPMaterialBindings {
    NSMutableDictionary<NSArray *, SCNMaterial *> *_build;
    NSMutableArray<NSArray *> *_bindings;
}
- (instancetype)init {
    if ((self=[super init])) {
        _build=[NSMutableDictionary dictionary];
        _bindings=[NSMutableArray array];
    }
    return self;
}
- (SCNMaterial *)bindSource:(SCNMaterial *)source name:(NSString *)name lightmap:(CGImageRef)image {
    NSParameterAssert(_build && source && name && image);
    // The loader holds the resolver's prototypes and atlas pages throughout
    // registration. The exact source object, shader name and image identity
    // distinguish visually different variants even if their names coincide.
    NSArray *key=@[[NSValue valueWithNonretainedObject:source],name,[NSValue valueWithPointer:image]];
    SCNMaterial *material=_build[key];
    if (material) return material;
    material=[source copy];
    material.multiply.contents=(__bridge id)image;
    material.multiply.mappingChannel=1;
    material.multiply.minificationFilter=material.multiply.magnificationFilter=SCNFilterModeLinear;
    material.multiply.mipFilter=SCNFilterModeNone;
    material.multiply.wrapS=material.multiply.wrapT=SCNWrapModeClamp;
    _build[key]=material;
    [_bindings addObject:@[name,material]];
    return material;
}
- (void)finishRegistration { _build=nil; }
- (void)enumerateMaterials:(WorldStaticMaterialVisitor)visitor {
    for (NSArray *binding in _bindings) visitor(binding[0],binding[1]);
}
@end

// The interpolation type uses SIMD-aligned vectors. Its padding, and the
// optional channels from the other BSP dialect, never belong in the static
// mesh. Store only exact authored float components in one interleaved buffer.
enum { PositionOffset=0, NormalOffset=3, DiffuseOffset=6, LightOffset=8, BaseFloats=10 };
@implementation BSPDrawBatch {
    NSMutableData *_vertices;
    BOOL _authoredUVs, _vertexColors;
    NSUInteger _stride, _colorOffset;
}
- (instancetype)initWithAuthoredUVs:(BOOL)authored vertexColors:(BOOL)colors {
    if ((self=[super init])) {
        _authoredUVs=authored; _vertexColors=colors;
        _colorOffset=BaseFloats+(authored ? 2 : 0);
        _stride=_colorOffset+(colors ? 4 : 0);
        _vertices=[[NSMutableData alloc] init]; _indices=[[NSMutableData alloc] init]; _clusters=[NSMutableIndexSet indexSet];
    }
    return self;
}
- (NSUInteger)vertexCount { return _vertices.length/(_stride*sizeof(float)); }
- (BOOL)writeMetalVertices:(BSPMetalVertex *)vertices atlasSize:(simd_float2)size low:(simd_float3 *)low high:(simd_float3 *)high {
    if (!vertices || !low || !high || _authoredUVs || !_vertexColors || !isfinite(size.x) || !isfinite(size.y) || size.x<=0 || size.y<=0) return NO;
    const float *source=_vertices.bytes;
    NSUInteger count=self.vertexCount;
    // Validate before writing so a bad authored color cannot leave a partial upload.
    const float epsilon=1e-5f;
    for (NSUInteger i=0;i<count;i++) {
        const float *color=source+i*_stride+_colorOffset;
        for (int c=0;c<4;c++) if (!isfinite(color[c]) || color[c]<-epsilon || color[c]>1+epsilon) return NO;
    }
    simd_float3 minimum=simd_make_float3(INFINITY,INFINITY,INFINITY),maximum=simd_make_float3(-INFINITY,-INFINITY,-INFINITY);
    for (NSUInteger i=0;i<count;i++) {
        const float *row=source+i*_stride;
        BSPMetalVertex *out=&vertices[i];
        for (int c=0;c<3;c++) {
            out->position[c]=row[PositionOffset+c];
            minimum[c]=fminf(minimum[c],row[PositionOffset+c]);
            maximum[c]=fmaxf(maximum[c],row[PositionOffset+c]);
            float normal=fmaxf(-1.f,fminf(1.f,row[NormalOffset+c]));
            out->normal[c]=(int8_t)lrintf(normal*127.f);
        }
        out->normal[3]=0;
        out->uv[0]=row[DiffuseOffset]; out->uv[1]=row[DiffuseOffset+1];
        out->light[0]=row[LightOffset]/size.x; out->light[1]=row[LightOffset+1]/size.y;
        const float *color=row+_colorOffset;
        for (int c=0;c<4;c++) out->color[c]=(uint8_t)lrintf(fmaxf(0.f,fminf(1.f,color[c]))*255.f);
    }
    *low=minimum; *high=maximum;
    return YES;
}
- (void)appendVertex:(BSPVertex)v {
    float row[BaseFloats+2+4]={v.position.x,v.position.y,v.position.z,v.normal.x,v.normal.y,v.normal.z,
                            v.diffuse.x,v.diffuse.y,v.light.x,v.light.y};
    if (_authoredUVs) { row[BaseFloats]=v.detail.x; row[BaseFloats+1]=v.detail.y; }
    if (_vertexColors) memcpy(row+_colorOffset,&v.color,4*sizeof(float));
    [_vertices appendBytes:row length:_stride*sizeof(float)];
}
// Keep Quake III's existing winding rule local to the packed buffer; the
// inner loop reads only positions and normals, not unrelated attributes.
- (void)orientTrianglesToNormals {
    const float *vertices=_vertices.bytes;
    uint32_t *tri=_indices.mutableBytes;
    NSUInteger count=_indices.length/sizeof(*tri);
    for(NSUInteger j=0;j<count;j+=3) {
        const float *a=vertices+tri[j]*_stride,*b=vertices+tri[j+1]*_stride,*c=vertices+tri[j+2]*_stride;
        simd_float3 pa={a[0],a[1],a[2]},pb={b[0],b[1],b[2]},pc={c[0],c[1],c[2]};
        simd_float3 na={a[3],a[4],a[5]},nb={b[3],b[4],b[5]},nc={c[3],c[4],c[5]};
        if(simd_dot(simd_cross(pb-pa,pc-pa),na+nb+nc)<0) {
            uint32_t swap=tri[j+1];tri[j+1]=tri[j+2];tri[j+2]=swap;
        }
    }
}
- (SCNNode *)nodeWithImage:(CGImageRef)image bindings:(BSPMaterialBindings *)bindings {
    NSUInteger count=self.vertexCount;
    float *verts=_vertices.mutableBytes;
    simd_float2 size=simd_make_float2(CGImageGetWidth(image),CGImageGetHeight(image));
    for (NSUInteger i=0;i<count;i++) {
        float *light=verts+i*_stride+LightOffset;
        simd_float2 uv=(simd_float2){light[0],light[1]}/size;
        light[0]=uv.x;light[1]=uv.y;
    }
    NSData *vertices=_vertices;
    NSUInteger stride=_stride*sizeof(float);
    NSMutableArray *streams=[@[MeshFloatSource(vertices,SCNGeometrySourceSemanticVertex,3,PositionOffset*sizeof(float),stride),
        MeshFloatSource(vertices,SCNGeometrySourceSemanticNormal,3,NormalOffset*sizeof(float),stride),
        MeshFloatSource(vertices,SCNGeometrySourceSemanticTexcoord,2,DiffuseOffset*sizeof(float),stride),
        MeshFloatSource(vertices,SCNGeometrySourceSemanticTexcoord,2,LightOffset*sizeof(float),stride)] mutableCopy];
    if (_authoredUVs) [streams addObject:MeshFloatSource(vertices,SCNGeometrySourceSemanticTexcoord,2,BaseFloats*sizeof(float),stride)];
    if (_vertexColors) [streams addObject:MeshFloatSource(vertices,SCNGeometrySourceSemanticColor,4,_colorOffset*sizeof(float),stride)];
    SCNGeometryElement *triangles=MeshCompactTriangleElement(_indices,count);
    if (!triangles) return nil;
    SCNGeometry *mesh=[SCNGeometry geometryWithSources:streams elements:@[triangles]];
    // Both streams now belong to SceneKit. In the 16-bit case this also
    // releases the expanded cooking indices before the next batch.
    _vertices=nil; _indices=nil;
    mesh.firstMaterial=[bindings bindSource:_material name:_name lightmap:image];
    SCNNode *node=[SCNNode nodeWithGeometry:mesh];
    node.name=_name;
    return node;
}
@end

BOOL BSPReadExtensions(NSData *file, const BSPXEntry **entries, int32_t *count) {
    *entries=NULL;
    *count=0;
    const uint8_t *base=file.bytes;
    const Lump *l=((const Header *)base)->lumps;
    int64_t end=sizeof(Header);
    for (int i=0;i<19;i++) end=MAX(end,(int64_t)l[i].offset+l[i].length);
    end=(end+3)&~3LL;
    if (!BSPRange(end,4,file.length) || memcmp(base+end,"BSPX",4)) return YES;
    if (!BSPRange(end,8,file.length)) return NO;
    *count=*(const int32_t *)(base+end+4);
    if (*count<0) return NO;
    int64_t directorySize=(int64_t)*count*(int64_t)sizeof(BSPXEntry);
    if (!BSPRange(end+8,directorySize,file.length)) return NO;
    *entries=(const BSPXEntry *)(base+end+8);
    for (int i=0;i<*count;i++) {
        Lump lump=(*entries)[i].data;
        if (lump.offset<end+8+directorySize || !BSPRange(lump.offset,lump.length,file.length)) return NO;
    }
    return YES;
}

@implementation BSPMaterialCharts {
    NSData *_file;
}
- (instancetype)initWithFile:(NSData *)file lump:(Lump)lump faces:(int)faces {
    if (!(self=[super init])) return nil;
    _file=file;
    if (!lump.length) return self;
    int64_t header=8+(int64_t)faces*sizeof(BSPDrawRange);
    if (lump.offset%4 || header>lump.length || (lump.length-header)%sizeof(BSPMaterialVertex)) return nil;
    const uint8_t *base=file.bytes;
    const uint32_t *prefix=(const uint32_t *)(base+lump.offset);
    if (prefix[0]!=1 || prefix[1]!=(uint32_t)faces) return nil;
    _ranges=(const void *)(prefix+2);
    _vertices=(const void *)(base+lump.offset+header);
    NSUInteger verts=(lump.length-header)/sizeof(BSPMaterialVertex);
    for (int f=0;f<faces;f++) if (_ranges[f].count%3 || !BSPRange(_ranges[f].first,_ranges[f].count,verts)) return nil;
    return self;
}
@end
