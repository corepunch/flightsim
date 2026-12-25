#import "../render/CityRender.h"
#import "../../buildings/src/LCBuilding.h"
#import "../../buildings/scene-kit/LCScene.h"
#import "../../mesh/packed/WorldSurface.h"
#import "Common.h"
#import "../src/City.h"
#import <MetalKit/MetalKit.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#include <math.h>

#define CHECK(x) do{if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
enum { Width=640,Height=360,FloatStride=48 };
typedef struct {float pos[3],normal[3],uv[2],rgba[4];} F32;
_Static_assert(sizeof(F32)==FloatStride,"actual city vertex layout");
typedef struct {simd_float4x4 vp; simd_int4 origin,tile;simd_float4 tint,scale;simd_int4 finish;} Params;
_Static_assert(sizeof(Params)==144,"Metal parameters");
typedef struct {size_t a,b,index,page;uint32_t count,vertices,material; } Draw;
typedef struct {uint32_t original[3];float decoded[3];uint32_t cell;} Seam;
typedef struct {uint64_t groups,vertices,indices,origins;double errorPos,errorUV,errorTexel,errorNormal,errorAO;} Stats;
@interface Finish : NSObject
@property(nonatomic,strong) SCNMaterial *source;
@property(nonatomic,strong) id<MTLTexture> texture,concrete;
@property(nonatomic,strong) id<MTLSamplerState> sampler;
@property(nonatomic) simd_float4 tint,scale;
@property(nonatomic) bool lit,tiled;
@property(nonatomic) int effect;
@end
@implementation Finish
@end
static simd_float4 Color(id content){
    if(!content)return (simd_float4){1,1,1,1};
    CHECK([content isKindOfClass:NSColor.class]);
    NSColor *c=[(NSColor *)content colorUsingColorSpace:NSColorSpace.sRGBColorSpace];CHECK(c);
    // Metal diffuse images sampled in linear space; map the same actual
    // authored sRGB multiplier into linear radiance on both paths.
    float v[]={c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent};
    for(unsigned i=0;i<3;i++)v[i]=v[i]<=.04045f?v[i]/12.92f:powf((v[i]+.055f)/1.055f,2.4f);
    return (simd_float4){v[0],v[1],v[2],v[3]};
}
static id<MTLTexture> Photo(MTKTextureLoader *loader,id image){
    CHECK(image && CFGetTypeID((__bridge CFTypeRef)image)==CGImageGetTypeID());
    NSError*error=nil;id<MTLTexture> t=[loader newTextureWithCGImage:(__bridge CGImageRef)image
        options:@{MTKTextureLoaderOptionSRGB:@YES,MTKTextureLoaderOptionAllocateMipmaps:@YES,MTKTextureLoaderOptionGenerateMipmaps:@NO} error:&error];
    if(!t)NSLog(@"photo %@",error);CHECK(t);return t;
}
static Finish *Material(SCNMaterial *m,id<MTLDevice>device,MTKTextureLoader *loader,id<MTLTexture>white){
    Finish*f=[Finish new];f.source=m;f.tint=Color(m.multiply.contents);
    f.lit=[m.lightingModelName isEqual:SCNLightingModelLambert];CHECK(f.lit||[m.lightingModelName isEqual:SCNLightingModelConstant]);
    id diffuse=m.diffuse.contents;
    if([diffuse isKindOfClass:NSColor.class]){f.texture=white;f.tint=f.tint*Color(diffuse);}
    else f.texture=Photo(loader,diffuse);
    SCNMatrix4 x=m.diffuse.contentsTransform;
    CHECK(x.m12==0&&x.m13==0&&x.m14==0&&x.m21==0&&x.m23==0&&x.m24==0&&x.m31==0&&x.m32==0&&x.m33==1&&x.m34==0&&x.m41==0&&x.m42==0&&x.m43==0&&x.m44==1&&x.m11>0&&x.m22>0);
    f.scale=(simd_float4){x.m11,x.m22,0,0};
    CHECK(m.diffuse.wrapS==m.diffuse.wrapT&&(m.diffuse.wrapS==SCNWrapModeClamp||m.diffuse.wrapS==SCNWrapModeRepeat));
    f.tiled=m.diffuse.wrapS==SCNWrapModeRepeat;
    NSString *s=m.shaderModifiers[SCNShaderModifierEntryPointSurface]?:@"";
    const bool trim=[s containsString:@"float streak = concrete.sample"],tactile=[s containsString:@"float2 dotUV = fract(p)"];
    CHECK(!(trim&&tactile));
    f.effect=trim?1:tactile?2:0;f.concrete=white;
    if(trim){SCNMaterialProperty*extra=[m valueForKey:@"concrete"];f.concrete=Photo(loader,extra.contents);}
    // No silent fallthrough for unknown custom surface art.
    if(!trim&&!tactile)CHECK(!s.length||[s containsString:@"lcSkyVisibility"]);
    MTLSamplerDescriptor *sampler=[MTLSamplerDescriptor new];sampler.sAddressMode=sampler.tAddressMode=f.tiled?MTLSamplerAddressModeRepeat:MTLSamplerAddressModeClampToEdge;
    sampler.minFilter=sampler.magFilter=MTLSamplerMinMagFilterLinear;sampler.mipFilter=MTLSamplerMipFilterLinear;
    sampler.maxAnisotropy=MAX(1,MIN(16,m.diffuse.maxAnisotropy));f.sampler=[device newSamplerStateWithDescriptor:sampler];CHECK(f.sampler);
    printf("finish %s: %lux%lu, scale %.6g %.6g, %s, %s, surface=%d\n",m.name.UTF8String?:"(unnamed)",(unsigned long)f.texture.width,(unsigned long)f.texture.height,f.scale.x,f.scale.y,f.tiled?"repeat":"clamp",f.lit?"lit":"constant",f.effect);
    return f;
}
static F32 Source(SCNGeometrySource *stream,SCNGeometrySource *colors,NSUInteger i){
    CHECK(stream.floatComponents&&stream.bytesPerComponent==4&&stream.componentsPerVector==3&&stream.dataOffset==0&&stream.dataStride==32);
    CHECK(colors.floatComponents&&colors.bytesPerComponent==4&&colors.componentsPerVector==4&&colors.dataOffset==0&&colors.dataStride==16);
    CHECK(i<stream.vectorCount&&i<colors.vectorCount&&stream.data.length>=i*32+32&&colors.data.length>=i*16+16);
    F32 v;memcpy(&v,(const uint8_t *)stream.data.bytes+i*32,32);memcpy(v.rgba,(const uint8_t *)colors.data.bytes+i*16,16);
    CHECK(isfinite(v.rgba[0])&&v.rgba[0]>=0&&v.rgba[0]<=1&&v.rgba[0]==v.rgba[1]&&v.rgba[0]==v.rgba[2]&&v.rgba[3]==1);
    return v;
}
static void AppendPadded(NSMutableData *d,const void *bytes,NSUInteger len){
    [d appendBytes:bytes length:len];[d increaseLengthBy:(4-(d.length&3))&3];
}
static void RecordSeam(NSMutableData *seams,F32 src,const float*decoded,uint32_t cell){
    Seam s={.cell=cell};for(unsigned k=0;k<3;k++){float x=src.pos[k]==0?0:src.pos[k];memcpy(s.original+k,&x,4);s.decoded[k]=decoded[k]==0?0:decoded[k];}
    [seams appendBytes:&s length:sizeof(s)];
}
static int SeamCompare(const void *pa,const void *pb){return memcmp(((const Seam*)pa)->original,((const Seam*)pb)->original,12);}
static void Seams(NSMutableData *seams){
    NSUInteger n=seams.length/sizeof(Seam);Seam *p=seams.mutableBytes;uint64_t shared=0;
    qsort(p,n,sizeof(*p),SeamCompare);for(NSUInteger i=0;i<n;){
        NSUInteger j=i+1;while(j<n&&!memcmp(p[j].original,p[i].original,12)){
            CHECK(!memcmp(p[j].decoded,p[i].decoded,12));shared+=p[j].cell!=p[i].cell;j++;}i=j;
    }CHECK(shared>0);printf("seam_equal_across_cells=%llu\n",shared);
}
static void AddGroup(SCNGeometry *g,NSUInteger j,Finish*f,NSUInteger material,uint32_t cell,
                     NSMutableData *full,NSMutableData *packed,NSMutableData *indices,NSMutableData *draws,NSMutableData *seams,NSMutableData *origins,Stats *stats,unsigned fraction){
    SCNGeometrySource *stream=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject,*color=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    CHECK(stream&&color&&stream.vectorCount==color.vectorCount&&stream.vectorCount<=65536);
    SCNGeometrySource *normal=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject,*uv=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
    CHECK(normal&&uv&&normal.vectorCount==stream.vectorCount&&uv.vectorCount==stream.vectorCount&&normal.data.bytes==stream.data.bytes&&uv.data.bytes==stream.data.bytes&&normal.dataOffset==12&&uv.dataOffset==24&&normal.dataStride==32&&uv.dataStride==32);
    SCNGeometryElement *e=g.geometryElements[j];CHECK(e.primitiveType==SCNGeometryPrimitiveTypeTriangles&&(e.bytesPerIndex==2||e.bytesPerIndex==4));
    NSUInteger ci=e.primitiveCount*3;CHECK(e.data.length==ci*e.bytesPerIndex&&ci<=UINT32_MAX&&ci>0);
    NSMutableData *mapping=[NSMutableData dataWithLength:stream.vectorCount*sizeof(int32_t)];memset(mapping.mutableBytes,255,mapping.length);
    int32_t *remap=mapping.mutableBytes;NSMutableData*local=[NSMutableData data],*ix=[NSMutableData dataWithLength:ci*2];uint16_t*dst=ix.mutableBytes;
    uint32_t nv=0;
    for(NSUInteger i=0;i<ci;i++){
        uint32_t k=0;memcpy(&k,(const uint8_t*)e.data.bytes+i*e.bytesPerIndex,e.bytesPerIndex);CHECK(k<stream.vectorCount);
        if(remap[k]<0){CHECK(nv<65536);remap[k]=nv++;F32 v=Source(stream,color,k);[local appendBytes:&v length:sizeof(v)];}
        dst[i]=(uint16_t)remap[k];
    }
    const F32 *v=local.bytes;Draw d={.a=full.length,.b=packed.length,.index=indices.length,.count=(uint32_t)ci,.vertices=nv,.material=(uint32_t)material};
    MeshWorldSourceLayout l={sizeof(F32),offsetof(F32,pos),offsetof(F32,normal),offsetof(F32,uv),offsetof(F32,rgba)};
    MeshWorldSurface packet={0};CHECK(MeshWorldSurfaceCreate(v,l,nv,fraction,&packet));d.page=origins.length;
    AppendPadded(full,v,local.length);AppendPadded(indices,ix.bytes,ix.length);
    AppendPadded(packed,packet.vertices,nv*sizeof(*packet.vertices));
    AppendPadded(origins,packet.origins,packet.originCount*sizeof(*packet.origins));
    for(uint32_t i=0;i<nv;i++){
        float p[3],n[3],uv[2],visibility;CHECK(MeshWorldSurfaceRead(&packet,i,p,n,uv,&visibility));
        for(unsigned k=0;k<3;k++){
            stats->errorPos=fmax(stats->errorPos,fabs((double)v[i].pos[k]-p[k]));
            stats->errorNormal=fmax(stats->errorNormal,fabs((double)v[i].normal[k]-n[k]));}
        for(unsigned k=0;k<2;k++){
            double err=fabs((double)v[i].uv[k]-uv[k]);stats->errorUV=fmax(stats->errorUV,err);
            stats->errorTexel=fmax(stats->errorTexel,err*(k?f.texture.height*f.scale.y:f.texture.width*f.scale.x));}
        stats->errorAO=fmax(stats->errorAO,fabs((double)v[i].rgba[0]-visibility));RecordSeam(seams,v[i],p,cell);
    }
    stats->groups++;stats->vertices+=nv;stats->indices+=ci;stats->origins+=packet.originCount;
    MeshWorldSurfaceDestroy(&packet);
    CHECK(d.a%4==0&&d.b%4==0&&d.index%4==0);
    [draws appendBytes:&d length:sizeof(d)];
}
static void Attr(MTLVertexDescriptor*d,unsigned i,MTLVertexFormat format,unsigned off){d.attributes[i].format=format;d.attributes[i].offset=off;d.attributes[i].bufferIndex=0;}
static id<MTLRenderPipelineState> Pipeline(id<MTLDevice>device,id<MTLLibrary>lib,bool packed){
    MTLVertexDescriptor *d=MTLVertexDescriptor.vertexDescriptor;NSString *name=packed?@"railStaticWorld":@"railFloat";
    if(packed){Attr(d,0,MTLVertexFormatUShort4,0);Attr(d,1,MTLVertexFormatChar3Normalized,8);
        Attr(d,2,MTLVertexFormatUShort2,12);Attr(d,3,MTLVertexFormatUCharNormalized,11);d.layouts[0].stride=16;}
    else{Attr(d,0,MTLVertexFormatFloat3,0);Attr(d,1,MTLVertexFormatFloat3,12);Attr(d,2,MTLVertexFormatFloat2,24);Attr(d,3,MTLVertexFormatFloat4,32);d.layouts[0].stride=48;}
    d.layouts[0].stepFunction=MTLVertexStepFunctionPerVertex;
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];p.vertexDescriptor=d;p.vertexFunction=[lib newFunctionWithName:name];p.fragmentFunction=[lib newFunctionWithName:@"railSurface"];
    p.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm_sRGB;p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    NSError *err=nil;id<MTLRenderPipelineState> pipe=[device newRenderPipelineStateWithDescriptor:p error:&err];if(!pipe)NSLog(@"%@",err);CHECK(pipe);return pipe;
}
// A single immutable program/PSO picks an actual immutable vertex layout
// from a small typed draw flag. Both pathways retain source world units,
// keyed UV scale, all material samplers and exactly the same fragment code.
static id<MTLRenderPipelineState> SharedPipeline(id<MTLDevice>device,id<MTLLibrary>lib) {
    MTLRenderPipelineDescriptor*p=[MTLRenderPipelineDescriptor new];
    p.vertexFunction=[lib newFunctionWithName:@"railSharedVertex"];
    p.fragmentFunction=[lib newFunctionWithName:@"railSurface"];
    p.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm_sRGB;
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    NSError*error=nil;id<MTLRenderPipelineState> pipeline=[device newRenderPipelineStateWithDescriptor:p error:&error];
    if(!pipeline)NSLog(@"%@",error);CHECK(pipeline);return pipeline;
}
static simd_float4x4 Camera(simd_float3 eye,simd_float3 target){
    simd_float3 f=simd_normalize(target-eye),r=simd_normalize(simd_cross(f,(simd_float3){0,1,0})),u=simd_cross(r,f);
    simd_float4x4 view={.columns={{r.x,u.x,-f.x,0},{r.y,u.y,-f.y,0},{r.z,u.z,-f.z,0},{-simd_dot(r,eye),-simd_dot(u,eye),simd_dot(f,eye),1}}};
    float sy=1/tanf(.92f/2),sx=sy*Height/Width,near=.2f,far=400.f,z=far/(near-far);
    simd_float4x4 proj={.columns={{sx,0,0,0},{0,sy,0,0},{0,0,z,-1},{0,0,near*z,0}}};
    return simd_mul(proj,view);
}
static void Encode(id<MTLCommandBuffer>cb,id<MTLTexture>target,id<MTLTexture>depth,id<MTLDepthStencilState>ds,
                     NSArray<id<MTLRenderPipelineState>> *pipes,NSArray<Finish*>*materials,NSData*draws,
                     id<MTLBuffer>verts,id<MTLBuffer>indices,id<MTLBuffer>origins,simd_float4x4 vp,unsigned fraction,bool shadow,bool legacy){
    MTLRenderPassDescriptor*pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=target;pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;pass.colorAttachments[0].clearColor=MTLClearColorMake(.02,.025,.04,0);
    pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.storeAction=MTLStoreActionDontCare;
    pass.depthAttachment.clearDepth=1;
    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:pass];CHECK(e);
    [e setDepthStencilState:ds];[e setCullMode:MTLCullModeNone];
    const Draw *items=draws.bytes;
    for(NSUInteger i=0;i<draws.length/sizeof(*items);i++){
        const Draw *d=&items[i];Finish*f=materials[d->material];bool pack=fraction!=0;
        [e setRenderPipelineState:pipes[legacy?1:0]];
        Params p={.vp=vp,.tint=f.tint,.scale=f.scale,.finish={f.effect,f.lit,shadow,pack?1:0}};p.scale.z=fraction==MESH_WORLD_EXACT_CELLS?0.f:ldexpf(1,-(int)fraction);
        [e setVertexBuffer:verts offset:pack?d->b:d->a atIndex:0];[e setVertexBytes:&p length:sizeof(p) atIndex:1];
        if(!legacy)[e setVertexBuffer:origins offset:d->page atIndex:2];
        [e setFragmentBytes:&p length:sizeof(p) atIndex:1];[e setFragmentTexture:f.texture atIndex:0];[e setFragmentTexture:f.concrete atIndex:1];[e setFragmentSamplerState:f.sampler atIndex:0];
        [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:d->count indexType:MTLIndexTypeUInt16 indexBuffer:indices indexBufferOffset:d->index];
    }
    [e endEncoding];
}
static void PNG(NSData*data,NSURL*url){
    CGColorSpaceRef s=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);CGDataProviderRef p=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGImageRef image=CGImageCreate(Width,Height,8,32,Width*4,s,kCGBitmapByteOrder32Big|kCGImageAlphaLast,p,NULL,false,kCGRenderingIntentDefault);
    CGImageDestinationRef out=CGImageDestinationCreateWithURL((__bridge CFURLRef)url,CFSTR("public.png"),1,NULL);CHECK(image&&out);
    CGImageDestinationAddImage(out,image,NULL);CHECK(CGImageDestinationFinalize(out));CFRelease(out);CGImageRelease(image);CGDataProviderRelease(p);CGColorSpaceRelease(s);
}
typedef struct {unsigned covered,changedCoverage,over8,p95,max,silhouette,interiorEdge,flatInterior;double mean;} PixelStats;
static PixelStats Compare(NSData*a,NSData*b){
    CHECK(a.length==b.length&&a.length==Width*Height*4);const uint8_t*x=a.bytes,*y=b.bytes;PixelStats s={0};unsigned hist[256]={0};double sum=0;
    for(NSUInteger i=0;i<a.length;i+=4){
        bool aa=x[i+3]!=0,bb=y[i+3]!=0;if(aa!=bb)s.changedCoverage++;if(!aa||!bb)continue;
        unsigned delta=0;for(unsigned k=0;k<3;k++)delta=MAX(delta,(unsigned)abs(x[i+k]-y[i+k]));
        s.covered++;s.max=MAX(s.max,delta);s.over8+=delta>8;hist[delta]++;sum+=delta;
        if(delta>8){
            int px=(int)(i/4%Width),py=(int)(i/4/Width);bool silhouette=false;
            uint8_t lo[3]={255,255,255},hi[3]={0,0,0};
            for(int dy=-1;dy<=1;dy++)for(int dx=-1;dx<=1;dx++){
                int qx=px+dx,qy=py+dy;if(qx<0||qy<0||qx>=Width||qy>=Height)continue;
                const uint8_t*q=x+4*(qy*Width+qx);silhouette|=!q[3];for(unsigned k=0;k<3;k++){lo[k]=MIN(lo[k],q[k]);hi[k]=MAX(hi[k],q[k]);}
            }
            if(silhouette)s.silhouette++;else if(MAX(hi[0]-lo[0],MAX(hi[1]-lo[1],hi[2]-lo[2]))>=16)s.interiorEdge++;else s.flatInterior++;
        }
    }
    CHECK(s.covered>Width*Height/50);unsigned count=0;for(unsigned i=0;i<256;i++){count+=hist[i];if(count>=.95*s.covered){s.p95=i;break;}}
    s.mean=sum/s.covered;return s;
}
static void Print(const char*name,unsigned station,PixelStats s){printf("%s station=%u covered=%u coverage-changed=%u over8=%u p95=%u max=%u mean-max=%.6f silhouette=%u internal-edge=%u flat-interior=%u\n",name,station,s.covered,s.changedCoverage,s.over8,s.p95,s.max,s.mean,s.silhouette,s.interiorEdge,s.flatInterior);}
int main(int argc,const char *argv[]){ @autoreleasepool {
    setvbuf(stdout,NULL,_IONBF,0);CHECK(argc==6);FSSetGame(@"HarborDistrict");
    unsigned fraction=atoi(argv[5]);CHECK(fraction==20||fraction==MESH_WORLD_EXACT_CELLS); NSURL *map=[NSURL fileURLWithPath:@(argv[1])],*data=[NSURL fileURLWithPath:@(argv[2])],*out=[NSURL fileURLWithPath:@(argv[4])];
    NSError *error=nil;NSData *railJson=[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"elevated-rail.json"]];
    NSDictionary *survey=railJson?[NSJSONSerialization JSONObjectWithData:railJson options:0 error:&error]:nil;CHECK(survey);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);printf("Metal device: %s\n",device.name.UTF8String);
    id<MTLCommandQueue> queue=[device newCommandQueue];CHECK(queue);
    MTKTextureLoader *loader=[[MTKTextureLoader alloc] initWithDevice:device];
    MTLTextureDescriptor*whiteDesc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];
    whiteDesc.storageMode=MTLStorageModeShared;whiteDesc.usage=MTLTextureUsageShaderRead;id<MTLTexture>white=[device newTextureWithDescriptor:whiteDesc];const uint32_t ff=UINT32_MAX;
    [white replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:&ff bytesPerRow:4];
    NSMutableArray<Finish*>*materials=[NSMutableArray array];
    NSMutableData *full=[NSMutableData data],*packed=[NSMutableData data],*indices=[NSMutableData data],*draws=[NSMutableData data],*seams=[NSMutableData data];NSMutableData *origins=[NSMutableData data]; Stats stats={0};
    NSUInteger sourceV=0,sourceI=0;uint32_t cells=0;
    @autoreleasepool {
        LCRailCoach*coach=[[LCRailCoach alloc]initWithRoots:@[data] error:&error];if(!coach)NSLog(@"%@",error);CHECK(coach);
        LCElevatedRail*rail=[[LCElevatedRail alloc]initWithSurvey:survey roots:@[data] palette:(NSArray*)nil art:coach];CHECK(rail&&rail.covers.length);
        SCNNode*steel=[rail.root childNodeWithName:@"Elevated steelwork" recursively:NO];CHECK(steel);
        for(SCNNode*node in steel.childNodes)@autoreleasepool{
            SCNGeometry*g=node.geometry;CHECK(g&&g.geometryElementCount==g.materials.count);
            sourceV+=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.vectorCount;
            for(NSUInteger j=0;j<g.geometryElementCount;j++)@autoreleasepool{
                SCNMaterial*m=g.materials[j];NSUInteger k=0;for(;k<materials.count;k++)if(materials[k].source==m)break;
                if(k==materials.count)[materials addObject:Material(m,device,loader,white)];
                sourceI+=g.geometryElements[j].primitiveCount*3;
                AddGroup(g,j,materials[k],k,cells,full,packed,indices,draws,seams,origins,&stats,fraction);
            }cells++;
        }
    }
    // Make all derived levels ready on this very queue before the first
    // measured F32 frame. The old witness delegated mip generation to an
    // internal loader queue with no receipt. Keep the genuine cold A/A test.
    NSHashTable *photos=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    id<MTLCommandBuffer> mip=queue.commandBuffer;id<MTLBlitCommandEncoder> blit=[mip blitCommandEncoder];
    for(Finish*f in materials)for(id<MTLTexture> tex in @[f.texture,f.concrete]){
        if(tex.mipmapLevelCount<2||[photos containsObject:tex])continue;
        [photos addObject:tex];[blit generateMipmapsForTexture:tex];
    }
    [blit endEncoding];[mip commit];[mip waitUntilCompleted];CHECK(mip.status==MTLCommandBufferStatusCompleted&&photos.count>0);
    printf("Mip chain readiness: %lu unique photos, same command queue, completed before first render.\n",(unsigned long)photos.count);
    CHECK(stats.indices==sourceI&&stats.vertices==sourceV&&sourceV==247948&&sourceI==164024*3&&cells==52&&stats.groups==260);
    CHECK(full.length==sourceV*48&&packed.length==sourceV*16&&origins.length==stats.origins*12);
    CHECK(stats.errorPos<=(fraction==MESH_WORLD_EXACT_CELLS?0:ldexp(.5,-(int)fraction))&&stats.errorUV<=.5/65536&&stats.errorTexel<=.125&&stats.errorNormal<.0041&&stats.errorAO<.002);
    Seams(seams);
    printf("ACTUAL RAIL Q%u: %u sections %llu grouped draws / %lu vertices / %lu triangles; original %lu B, packed %lu B + %lu B origins (%llu), identical %lu B indices. maxPosition=%.9g maxUV=%.9g texel=%.9g normal=%.9g visibility=%.9g\n",
       fraction,cells,stats.groups,(unsigned long)sourceV,(unsigned long)(sourceI/3),(unsigned long)full.length,(unsigned long)packed.length,(unsigned long)origins.length,stats.origins,(unsigned long)indices.length,stats.errorPos,stats.errorUV,stats.errorTexel,stats.errorNormal,stats.errorAO);
    id<MTLBuffer>a=[device newBufferWithBytes:full.bytes length:full.length options:MTLResourceStorageModeShared];
    id<MTLBuffer>b=[device newBufferWithBytes:packed.bytes length:packed.length options:MTLResourceStorageModeShared];
    id<MTLBuffer>pages=[device newBufferWithBytes:origins.bytes length:origins.length options:MTLResourceStorageModeShared];
    id<MTLBuffer>ix=[device newBufferWithBytes:indices.bytes length:indices.length options:MTLResourceStorageModeShared];CHECK(a&&b&&pages&&ix);
    printf("native allocatedSize: f32=%lu packed=%lu tables=%lu commonIndices=%lu\n",(unsigned long)a.allocatedSize,(unsigned long)b.allocatedSize,(unsigned long)pages.allocatedSize,(unsigned long)ix.allocatedSize);
    NSString *source=[NSString stringWithContentsOfFile:@(argv[3]) encoding:NSUTF8StringEncoding error:&error];CHECK(source);
    id<MTLLibrary> lib=[device newLibraryWithSource:source options:nil error:&error];if(!lib)NSLog(@"%@",error);CHECK(lib);
    NSArray*pipes=@[SharedPipeline(device,lib),Pipeline(device,lib,false)];
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:Width height:Height mipmapped:NO];
    desc.storageMode=MTLStorageModeShared;desc.usage=MTLTextureUsageRenderTarget;id<MTLTexture>target=[device newTextureWithDescriptor:desc];
    desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:Width height:Height mipmapped:NO];desc.storageMode=MTLStorageModePrivate;desc.usage=MTLTextureUsageRenderTarget;id<MTLTexture>depth=[device newTextureWithDescriptor:desc];CHECK(target&&depth);
    MTLDepthStencilDescriptor*state=[MTLDepthStencilDescriptor new];state.depthCompareFunction=MTLCompareFunctionLessEqual;state.depthWriteEnabled=YES;id<MTLDepthStencilState>ds=[device newDepthStencilStateWithDescriptor:state];
    unsigned station=0;bool pass=true;
    for(NSDictionary *site in survey[@"stations"])@autoreleasepool{
        simd_float2 p=LCJSONRenderPoint(site[@"center"]);
        simd_float4x4 vp=Camera((simd_float3){p.x+13,14,p.y+23},(simd_float3){p.x,6.7,p.y});
        // A/A/A, B/A/B/A, then independent A/B/A shadows. These encode
        // into one GPU submission, same immutable input resources and same
        // target/depth. Each output is blitted before the next clear; there
        // is exactly one CPU fence after all ten complete. No cross-frame
        // wait or corresponding device-clock interval can affect a comparison.
        enum {Samples=12};const BOOL compact[Samples]={NO,NO,NO,YES,NO,YES,NO,NO,YES,NO,NO,NO};
        const size_t pitch=((4*Width+255)/256)*256,frameBytes=pitch*Height;
        id<MTLBuffer>readback=[device newBufferWithLength:frameBytes*Samples options:MTLResourceStorageModeShared];CHECK(readback);
        if(getenv("HARBOR_RAIL_STEADY")) {
            id<MTLCommandBuffer> warm=queue.commandBuffer;
            for(unsigned k=0;k<12;k++)Encode(warm,target,depth,ds,pipes,materials,draws,a,ix,pages,vp,0,false,false);
            [warm commit];[warm waitUntilCompleted];CHECK(warm.status==MTLCommandBufferStatusCompleted);
        }
        id<MTLCommandBuffer>packet=queue.commandBuffer;CHECK(packet);packet.label=@"same railway / ordered source and compact";
        for(unsigned k=0;k<Samples;k++){
            BOOL shortPath=k<10 && (getenv("HARBOR_RAIL_FIRST_SHORT") || (compact[k] && !getenv("HARBOR_RAIL_ONLY_F32")));Encode(packet,target,depth,ds,pipes,materials,draws,shortPath?b:a,ix,pages,vp,shortPath?fraction:0,k>=7&&k<=9,k>=10);
            id<MTLBlitCommandEncoder>capture=[packet blitCommandEncoder];CHECK(capture);
            [capture copyFromTexture:target sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(Width,Height,1) toBuffer:readback destinationOffset:k*frameBytes destinationBytesPerRow:pitch destinationBytesPerImage:frameBytes];
            [capture endEncoding];
        }
        [packet commit];[packet waitUntilCompleted];if(packet.status!=MTLCommandBufferStatusCompleted)NSLog(@"%@",packet.error);CHECK(packet.status==MTLCommandBufferStatusCompleted);
        NSMutableArray<NSData*> *samples=[NSMutableArray new];
        for(unsigned k=0;k<Samples;k++){
            NSMutableData*image=[NSMutableData dataWithLength:Width*Height*4];const uint8_t*src=(const uint8_t*)readback.contents+k*frameBytes;
            for(size_t row=0;row<Height;row++)memcpy((uint8_t*)image.mutableBytes+row*Width*4,src+row*pitch,Width*4);[samples addObject:image];
        }
        NSData *cold=samples[0];
        NSString *coldFile=[NSString stringWithFormat:@"first-color-%u.rgba",station];
        CHECK([cold writeToURL:[out URLByAppendingPathComponent:coldFile] atomically:YES]);
        NSString *shadowFile=[NSString stringWithFormat:@"first-shadow-%u.rgba",station];
        CHECK([samples[7] writeToURL:[out URLByAppendingPathComponent:shadowFile] atomically:YES]);
        NSData*base=samples[0],*firstRepeat=samples[1],*candidate=samples[3],*control=samples[4];
        // Count-matched all-F32 baseline: record exact changed source pixel and
        // four byte channels at each time. This does not loosen a release gate.
        NSMutableArray *receipt=[NSMutableArray new];
        for(unsigned k=0;k<Samples;k++){NSData*ref=(k>=7&&k<=9)?samples[7]:base;NSData *obs=samples[k];
           const uint8_t*x=ref.bytes,*y=obs.bytes;NSMutableArray*diff=[NSMutableArray new];
           for(NSUInteger i=0;i<ref.length;i+=4)if(memcmp(x+i,y+i,4)) {
                if(diff.count<12000){uint32_t a,b;memcpy(&a,x+i,4);memcpy(&b,y+i,4);
                   [diff addObject:@[@(i/4),@(a),@(b)]];}
                else {NSLog(@"large difference beyond sparse receipt");break;}
           }
           [receipt addObject:diff];
        }
        NSData*json=[NSJSONSerialization dataWithJSONObject:receipt options:0 error:NULL];
        NSString*filename=[NSString stringWithFormat:@"time-%u.json",station];
        CHECK([json writeToURL:[out URLByAppendingPathComponent:filename] atomically:YES]);

        for(NSNumber *k in @[@1,@2,@4,@6]){
            PixelStats ident=Compare(base,samples[k.unsignedIntValue]);Print("ORDERED-F32-F32",station,ident);pass &= ident.max==0&&ident.changedCoverage==0;
        }
        // Original hardware F32 vertex descriptor remains an independent
        // witness: shared float/raw input is not allowed to shift the baseline.
        for(unsigned k=10;k<Samples;k++){PixelStats old=Compare(base,samples[k]);
            Print("HARDWARE-DESCRIPTOR-v-SHARED-F32",station,old);
            pass &= old.max==0&&old.changedCoverage==0;
        }
        PixelStats packedIdentity=Compare(candidate,samples[5]);Print("ORDERED-SHORT-SHORT",station,packedIdentity);
        pass &= packedIdentity.max==0&&packedIdentity.changedCoverage==0;
        PixelStats s=Compare(base,candidate),aa=Compare(base,control);Print("F32-SHORT",station,s);Print("F32-F32",station,aa);
        // F32 control gates remain strict; retain failures for diagnosis. Zero
        // changed outline pixels preserves the exact-position reference bar.
        pass &= aa.max==0&&aa.changedCoverage==0&&s.changedCoverage==0&&s.p95<=3&&s.over8==0&&s.max<=1;
        PNG(base,[out URLByAppendingPathComponent:[NSString stringWithFormat:@"q%u-%u-f32.png",fraction,station]]);
        PNG(candidate,[out URLByAppendingPathComponent:[NSString stringWithFormat:@"q%u-%u-short.png",fraction,station]]);
        PNG(firstRepeat,[out URLByAppendingPathComponent:[NSString stringWithFormat:@"q%u-%u-f32-first-repeat.png",fraction,station]]);
        PNG(control,[out URLByAppendingPathComponent:[NSString stringWithFormat:@"q%u-%u-f32-last-repeat.png",fraction,station]]);
        // Native directional hard-shadow coverage on the same flat ground
        // receiver. Project along the actual diagnostic sun (0.25,1,0.4)
        // before camera clipping. This is not a full-city PCF shadow map.
        NSData *sa=samples[7],*sb=samples[8],*sc=samples[9];
        PixelStats sh=Compare(sa,sb),ref=Compare(sa,sc);
        Print("SHADOW-F32-SHORT",station,sh);Print("SHADOW-F32-F32",station,ref);
        pass &= ref.changedCoverage==0&&ref.max==0&&sh.changedCoverage==0&&sh.max==0;
        PNG(sa,[out URLByAppendingPathComponent:[NSString stringWithFormat:@"q%u-%u-shadow-f32.png",fraction,station]]);
        PNG(sb,[out URLByAppendingPathComponent:[NSString stringWithFormat:@"q%u-%u-shadow-short.png",fraction,station]]);
        station++;
    }
    CHECK(station==3);printf("native-Q%u %s: actual 52 sections/260 material draws/3 station + 3 shadow pairs.\n",fraction,pass?"PASS":"HOLD");
    return pass?0:3;
}}
