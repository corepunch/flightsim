#import "BSPGeometry.h"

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

@implementation BSPDrawBatch
- (instancetype)init {
    if ((self=[super init])) {
        _vertices=[NSMutableData data]; _indices=[NSMutableData data]; _clusters=[NSMutableIndexSet indexSet];
    }
    return self;
}
- (SCNNode *)nodeWithImage:(CGImageRef)image authoredUVs:(BOOL)authored {
    NSUInteger count=_vertices.length/sizeof(BSPVertex);
    BSPVertex *verts=_vertices.mutableBytes;
    simd_float2 size=simd_make_float2(CGImageGetWidth(image),CGImageGetHeight(image));
    for (NSUInteger i=0;i<count;i++) verts[i].light/=size;
    SCNGeometrySource *(^source)(SCNGeometrySourceSemantic, NSUInteger, NSInteger) =
    ^SCNGeometrySource *(SCNGeometrySourceSemantic semantic, NSUInteger offset, NSInteger components) {
        return [SCNGeometrySource geometrySourceWithData:self.vertices semantic:semantic vectorCount:count
            floatComponents:YES componentsPerVector:components bytesPerComponent:sizeof(float)
            dataOffset:offset dataStride:sizeof(BSPVertex)];
    };
    NSMutableArray *streams=[@[source(SCNGeometrySourceSemanticVertex,offsetof(BSPVertex,position),3),
        source(SCNGeometrySourceSemanticNormal,offsetof(BSPVertex,normal),3),
        source(SCNGeometrySourceSemanticTexcoord,offsetof(BSPVertex,diffuse),2),
        source(SCNGeometrySourceSemanticTexcoord,offsetof(BSPVertex,light),2)] mutableCopy];
    if (authored) [streams addObject:source(SCNGeometrySourceSemanticTexcoord,offsetof(BSPVertex,detail),2)];
    if (_vertexColors) [streams addObject:source(SCNGeometrySourceSemanticColor,offsetof(BSPVertex,color),4)];
    SCNGeometryElement *triangles=[SCNGeometryElement geometryElementWithData:_indices primitiveType:SCNGeometryPrimitiveTypeTriangles
        primitiveCount:_indices.length/(3*sizeof(uint32_t)) bytesPerIndex:sizeof(uint32_t)];
    SCNGeometry *mesh=[SCNGeometry geometryWithSources:streams elements:@[triangles]];
    SCNMaterial *material=[_material copy];
    material.multiply.contents=(__bridge id)image;
    material.multiply.mappingChannel=1;
    material.multiply.minificationFilter=material.multiply.magnificationFilter=SCNFilterModeLinear;
    material.multiply.mipFilter=SCNFilterModeNone;
    material.multiply.wrapS=material.multiply.wrapT=SCNWrapModeClamp;
    mesh.firstMaterial=material;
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
    if (prefix[0]!=1 || prefix[1]!=faces) return nil;
    _ranges=(const void *)(prefix+2);
    _vertices=(const void *)(base+lump.offset+header);
    NSUInteger verts=(lump.length-header)/sizeof(BSPMaterialVertex);
    for (int f=0;f<faces;f++) if (_ranges[f].count%3 || !BSPRange(_ranges[f].first,_ranges[f].count,verts)) return nil;
    return self;
}
@end
