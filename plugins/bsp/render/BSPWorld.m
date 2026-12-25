#import "BSPGeometry.h"

static simd_float3 Vector(const float xyz[3]) { return simd_make_float3(xyz[0],xyz[1],xyz[2]); }
static simd_float3 ToScene(simd_float3 p) { return simd_make_float3(p.x,p.z,-p.y); }
static simd_float2 Project(simd_float3 p,const Texture *tex) {
    return simd_make_float2(simd_dot(p,Vector(tex->axes[0]))+tex->axes[0][3],
                            simd_dot(p,Vector(tex->axes[1]))+tex->axes[1][3]);
}

@implementation BSPWorld {
    BSPMaterialBindings *_bindings;
    BSPVisibility *_visibility;
    float _scale;
    BSPDirectFixture *_direct;
}
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    simd_float3 p=[_node simdConvertPosition:camera.simdWorldPosition fromNode:nil];
    [_visibility updateAtMapPoint:simd_make_float3(p.x,-p.z,p.y)*_scale];
}
- (instancetype)initWithURL:(NSURL *)url unitsPerMeter:(float)scale materialFor:(BSPTextureMaterial)resolve error:(NSError **)error {
    NSData *file=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
    if (!file) return nil;
    self=[self initWithFile:file unitsPerMeter:scale materialFor:resolve error:error];
    if (!self && error) *error=[NSError errorWithDomain:@"BSPWorld" code:1 userInfo:@{
        NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Invalid or unsupported BSP world in %@",url.lastPathComponent]}];
    return self;
}
- (instancetype)initWithFile:(NSData *)file unitsPerMeter:(float)scale materialFor:(BSPTextureMaterial)resolve error:(NSError **)error {
    return [self initWithFile:file unitsPerMeter:scale materialFor:resolve directDocument:nil error:error];
}
- (instancetype)initWithFile:(NSData *)file unitsPerMeter:(float)scale materialFor:(BSPTextureMaterial)resolve directDocument:(NSData *)document error:(NSError **)error {
    return [self initWithFile:file unitsPerMeter:scale materialFor:resolve lighting:WorldRenderLightingBaked directDocument:document error:error];
}
- (instancetype)initWithFile:(NSData *)file unitsPerMeter:(float)scale materialFor:(BSPTextureMaterial)resolve
                     lighting:(WorldRenderLighting)lighting directDocument:(NSData *)document error:(NSError **)error {
    return [self initWithFile:file unitsPerMeter:scale materialFor:resolve lighting:lighting
                 directDocument:document authoredVertexDocument:nil error:error];
}
- (instancetype)initWithFile:(NSData *)file unitsPerMeter:(float)scale materialFor:(BSPTextureMaterial)resolve
                     lighting:(WorldRenderLighting)lighting directDocument:(NSData *)document
       authoredVertexDocument:(NSData *)authored error:(NSError **)error {
    if (!(self=[super init])) return nil;
    if ((lighting!=WorldRenderLightingBaked && lighting!=WorldRenderLightingAuthoredVertex && lighting!=WorldRenderLightingAuthoredFloatVertex) ||
        (lighting!=WorldRenderLightingBaked && document.length) ||
        ((lighting==WorldRenderLightingAuthoredFloatVertex)!=(authored.length>0))) {
        if(error)*error=[NSError errorWithDomain:@"BSPWorld" code:1 userInfo:@{
            NSLocalizedDescriptionKey:@"Unsupported BSP lighting policy or direct fixture"}];
        return nil;
    }
    if (document.length) {
        _direct=[[BSPDirectFixture alloc] initWithBSP:file document:document];
        if (!_direct) NSLog(@"Ignored mismatched or invalid optional BSP direct fixture");
    }
    _bindings=[BSPMaterialBindings new];
    if (![self load:file scale:scale materialFor:resolve lighting:lighting authoredVertexDocument:authored]) {
        if (error) *error=[NSError errorWithDomain:@"BSPWorld" code:1 userInfo:@{
            NSLocalizedDescriptionKey: @"Invalid or unsupported BSP world"}];
        return nil;
    }
    [_bindings finishRegistration];
    return self;
}
- (void)enumerateStaticMaterials:(WorldStaticMaterialVisitor)visitor { [_bindings enumerateMaterials:visitor]; }
- (BOOL)directFixture:(WorldDirectFixture *)result {
    if (!_direct.receivers.count || !result) return NO;
    *result=_direct.source;
    return YES;
}
- (NSArray<SCNNode *> *)directReceivers { return _direct.receivers ?: @[]; }
- (SCNMaterialProperty *)directIrradianceForReceiver:(SCNNode *)node { return [_direct irradianceForReceiver:node]; }
- (BOOL)load:(NSData *)file scale:(float)scale materialFor:(BSPTextureMaterial)resolve lighting:(WorldRenderLighting)mode authoredVertexDocument:(NSData *)authored {
    if (file.length<8 || !isfinite(scale) || scale<=0 || !resolve) return NO;
    const int32_t *prefix=file.bytes;
    if (!memcmp(file.bytes,"IBSP",4) && prefix[1]==46) {
        _scale=scale;
        BSPVisibility *visibility=nil;
        _node=BSPQuake3World(file,scale,resolve,&visibility,_direct,_bindings,mode,authored);
        // Camera-only PVS is safe for the baked-light world. In a live
        // directionally lit section, a camera-occluded batch can still
        // cast a visible shadow onto another batch. Keep those draw nodes
        // resident/visible until a shadow-aware visibility policy exists.
        _visibility=mode==WorldRenderLightingBaked?visibility:nil;
        _bspVersion=46;
        return _node!=nil;
    }
    if (mode!=WorldRenderLightingBaked || file.length<sizeof(Header)) return NO;
    const Header *header=file.bytes;
    if (memcmp(header->magic,"IBSP",4) || header->version!=38) return NO;
    _bspVersion=38;
    const uint8_t *base=file.bytes;
    const Lump *l=header->lumps;
    for (int i=0;i<19;i++) if (!BSPRange(l[i].offset,l[i].length,file.length) || l[i].offset%4) return NO;
    // Typed lumps must contain whole records before any index is followed.
#define RECORDS(var,type,id) \
    if (l[id].length%sizeof(type)) return NO; \
    const type *var=(const type *)(base+l[id].offset); \
    const int var##Count=(int)(l[id].length/sizeof(type))
    RECORDS(planes,Plane,1); RECORDS(points,BSPPoint,2); RECORDS(textures,Texture,5);
    RECORDS(faces,Face,6); RECORDS(edges,Edge,11); RECORDS(surfedges,int32_t,12); RECORDS(models,Model,13);
#undef RECORDS
    if (!modelsCount || !BSPRange(models[0].first,models[0].count,facesCount)) return NO;
    _scale=scale;
    _visibility=[[BSPVisibility alloc] initWithFile:file head:models[0].head];
    const BSPXEntry *entries;
    int32_t extensionCount;
    if (!BSPReadExtensions(file,&entries,&extensionCount)) return NO;
    Lump chartsLump={0}, jpegLump={0};
    for (int i=0;i<extensionCount;i++) {
        if (!strncmp(entries[i].name,"MATERIALVERTS",24)) {
            if (chartsLump.offset) return NO;
            chartsLump=entries[i].data;
        } else if (!strncmp(entries[i].name,"LIGHTJPEG",24)) {
            if (jpegLump.offset) return NO;
            jpegLump=entries[i].data;
        }
    }
    __attribute__((objc_precise_lifetime)) NSData *decoded=nil;
    const uint8_t *lighting=base+l[7].offset;
    NSUInteger lightBytes=l[7].length;
    if (jpegLump.offset) {
        if (lightBytes) return NO;
        decoded=BSPDecodeLightmapJPEG(file,jpegLump);
        if (!decoded) return NO;
        lighting=decoded.bytes;
        lightBytes=decoded.length;
    }
    BSPMaterialCharts *charts=[[BSPMaterialCharts alloc] initWithFile:file lump:chartsLump faces:facesCount];
    if (!_visibility || !charts) return NO;
    _hasAuthoredMaterialCoordinates=charts.ranges!=NULL;
    NSMutableDictionary<NSString *,SCNMaterial *> *materials=[NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *,NSValue *> *sizes=[NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *omitted=[NSMutableSet set];
    NSMutableDictionary<NSString *,BSPDrawBatch *> *batches=[NSMutableDictionary dictionary];
    NSMutableArray<BSPLightmapPage *> *pages=[NSMutableArray arrayWithObject:[BSPLightmapPage new]];
    for (int i=models[0].first;i<models[0].first+models[0].count;i++) {
        Face f=faces[i];
        if (!BSPRange(f.texture,1,texturesCount) || !BSPRange(f.plane,1,planesCount) ||
            !BSPRange(f.first,f.count,surfedgesCount) || f.count<3) return NO;
        Texture tex=textures[f.texture];
        if (tex.flags & (4|128)) continue;
        NSString *name=[[NSString alloc] initWithBytes:tex.name length:strnlen(tex.name,sizeof tex.name) encoding:NSASCIIStringEncoding];
        if (!name.length || name.isAbsolutePath || [name.pathComponents containsObject:@".."]) return NO;
        if ([omitted containsObject:name]) continue;
        SCNMaterial *material=materials[name];
        simd_float2 pixels;
        if (!material) {
            CGSize size=CGSizeZero;
            material=resolve(name,&size);
            if (!material) { [omitted addObject:name]; continue; }
            if (!(size.width>0 && size.height>0) || !isfinite(size.width) || !isfinite(size.height)) return NO;
            pixels=simd_make_float2(size.width,size.height);
            materials[name]=material;
            sizes[name]=[NSValue valueWithBytes:&size objCType:@encode(CGSize)];
        } else {
            CGSize size; [sizes[name] getValue:&size size:sizeof size];
            pixels=simd_make_float2(size.width,size.height);
        }
        simd_float3 normal=ToScene(Vector(planes[f.plane].n))*(f.side?-1:1);
        simd_float2 lo={INFINITY,INFINITY},hi=-lo;
        simd_float3 center=0;
        NSMutableData *polygon=[NSMutableData dataWithLength:(NSUInteger)f.count*sizeof(simd_float3)];
        simd_float3 *corners=polygon.mutableBytes;
        for (int j=0;j<f.count;j++) {
            int32_t e=surfedges[f.first+j];
            if (e==INT32_MIN || !BSPRange(abs(e),1,edgesCount)) return NO;
            unsigned index=edges[abs(e)].vertices[e<0];
            if (!BSPRange(index,1,pointsCount)) return NO;
            simd_float3 q=corners[j]=Vector(points[index].xyz);
            simd_float2 st=Project(q,&tex)/16.f;
            if (!isfinite(st.x) || !isfinite(st.y) || simd_reduce_max(simd_abs(st))>1.e6f ||
                !isfinite(simd_length(q)) || simd_reduce_max(simd_abs(q))>1.e7f) return NO;
            lo=simd_min(lo,st); hi=simd_max(hi,st);
            center+=q;
        }
        lo=simd_make_float2(floorf(lo.x),floorf(lo.y));
        int w=ceilf(hi.x)-lo.x+1,h=ceilf(hi.y)-lo.y+1;
        const uint8_t *rgb=NULL;
        if (f.light>=0 && !(tex.flags & 8)) {
            int styles=0,baseStyle=0;
            while (styles<4 && f.styles[styles]!=255) {
                if (f.styles[styles]==0) baseStyle=styles;
                styles++;
            }
            int64_t chartBytes=(int64_t)w*h*3;
            if (!styles || !BSPRange(f.light,chartBytes*styles,lightBytes)) return NO;
            rgb=lighting+f.light+chartBytes*baseStyle;
        }
        simd_float2 origin;
        if (![pages.lastObject placeRGB:rgb width:w height:h origin:&origin]) {
            BSPLightmapPage *page=[BSPLightmapPage new];
            if (![page placeRGB:rgb width:w height:h origin:&origin]) return NO;
            [pages addObject:page];
        }
        // Keep draw calls local enough for both cluster visibility and frustum culling.
        simd_float3 cell=center/(f.count*scale*16.f);
        NSString *key=[NSString stringWithFormat:@"%@/%lu/%.0f/%.0f/%.0f",name,(unsigned long)pages.count,
                       floorf(cell.x),floorf(cell.y),floorf(cell.z)];
        BSPDrawBatch *batch=batches[key];
        if (!batch) {
            batch=[[BSPDrawBatch alloc] initWithAuthoredUVs:_hasAuthoredMaterialCoordinates vertexColors:NO]; batch.name=name; batch.material=material; batch.page=pages.count-1;
            batches[key]=batch;
        }
        NSIndexSet *clusters=[_visibility clustersForFace:i];
        if (clusters.count) [batch.clusters addIndexes:clusters];
        else batch.alwaysVisible=YES;
        BSPDrawRange range=charts.ranges ? charts.ranges[i] : (BSPDrawRange){0};
        if (charts.ranges && !range.count) return NO;
        uint32_t count=range.count ?: f.count;
        if(batch.vertexCount>UINT32_MAX-count) return NO;
        uint32_t first=(uint32_t)batch.vertexCount;
        for (uint32_t j=0;j<count;j++) {
            simd_float3 q;
            simd_float2 uv,detail=0;
            if (charts.ranges) {
                BSPMaterialVertex v=charts.vertices[range.first+j];
                q=Vector(v.xyz);
                uv=simd_make_float2(v.diffuse[0],v.diffuse[1]);
                detail=simd_make_float2(v.detail[0],v.detail[1]);
                if (!isfinite(simd_length(q)) || !isfinite(simd_length(uv)) || !isfinite(simd_length(detail))) return NO;
                uint32_t index=first+j;
                [batch.indices appendBytes:&index length:sizeof index];
            } else {
                q=corners[j];
                uv=Project(q,&tex)/pixels*simd_make_float2(1,-1);
                if (j>=2) {
                    const uint32_t tri[]={first,first+j,first+j-1};
                    [batch.indices appendBytes:tri length:sizeof tri];
                }
            }
            BSPVertex v={ToScene(q)/scale,normal,uv,rgb ? Project(q,&tex)/16.f-lo+origin : origin,detail};
            [batch appendVertex:v];
        }
    }
    NSMutableArray *images=[NSMutableArray arrayWithCapacity:pages.count];
    for (BSPLightmapPage *page in pages) {
        id image=CFBridgingRelease([page newImage]);
        if (!image) return NO;
        [images addObject:image];
    }
    _node=[SCNNode node];
    for (NSString *key in [batches.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        BSPDrawBatch *batch=batches[key];
        SCNNode *mesh=[batch nodeWithImage:(__bridge CGImageRef)images[batch.page] bindings:_bindings];
        if (!mesh) return NO;
        [_node addChildNode:mesh];
        if (!batch.alwaysVisible) [_visibility registerNode:mesh clusters:batch.clusters];
    }
    [_visibility finishRegistration];
    return YES;
}
@end
