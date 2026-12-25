#import "../render/CityRender.h"
#import "../../buildings/src/LCBuilding.h"
#import "../../buildings/scene-kit/LCScene.h"
#import "../../mesh/packed/Packed.h"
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
typedef struct {size_t a,b,c,index;uint32_t count,vertices,material;bool packed;MPDescriptor d;} Draw;
typedef struct {uint32_t original[3];float decoded[3];uint32_t cell;bool packed;} Seam;
typedef struct {uint64_t groups,vertices,indices,bytes;double errorPos,errorUV,errorTexel,errorNormal,errorAO;} Stats;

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
        options:@{MTKTextureLoaderOptionSRGB:@YES,MTKTextureLoaderOptionGenerateMipmaps:@YES} error:&error];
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
static MPVertex Prepare(F32 f){
    MPVertex v={0};memcpy(v.position,f.pos,12);memcpy(v.uv,f.uv,8);memcpy(v.rgba,f.rgba,16);
    double len=sqrt((double)f.normal[0]*f.normal[0]+(double)f.normal[1]*f.normal[1]+(double)f.normal[2]*f.normal[2]);
    CHECK(isfinite(len)&&fabs(len-1)<.001);for(unsigned i=0;i<3;i++)v.normal[i]=(float)((double)f.normal[i]/len);
    return v;
}
static bool Choose(const F32 *vertices,uint32_t count,Finish *f,MPDescriptor *d){
    *d=(MPDescriptor){.lit=f.lit,.uv=MPUVWide,.payload=MPAO};
    double lo[3]={INFINITY,INFINITY,INFINITY},hi[3]={-INFINITY,-INFINITY,-INFINITY};
    float uvLo[2]={INFINITY,INFINITY},uvHi[2]={-INFINITY,-INFINITY};
    for(uint32_t i=0;i<count;i++){
        for(unsigned j=0;j<3;j++){CHECK(isfinite(vertices[i].pos[j]));double x=(double)vertices[i].pos[j]*512;lo[j]=fmin(lo[j],x);hi[j]=fmax(hi[j],x);}
        for(unsigned j=0;j<2;j++){CHECK(isfinite(vertices[i].uv[j]));uvLo[j]=fminf(uvLo[j],vertices[i].uv[j]);uvHi[j]=fmaxf(uvHi[j],vertices[i].uv[j]);}
    }
    for(unsigned j=0;j<3;j++){
        // Keep exact F32 group fallback for actual long members. No topology
        // change, arbitrary partition or per-group position distortion.
        double start=floor(lo[j]);if(start<INT32_MIN||start>INT32_MAX||hi[j]-start>65535)return false;
        d->origin[j]=(int32_t)start;
    }
    double pixelsPerU=f.scale.x*f.texture.width,pixelsPerV=f.scale.y*f.texture.height;
    if(!f.tiled&&uvLo[0]>=0&&uvLo[1]>=0&&uvHi[0]<=1&&uvHi[1]<=1&&MAX(pixelsPerU,pixelsPerV)/131070<=.125)d->uv=MPUVUnit;
    if(f.tiled&&MAX(pixelsPerU,pixelsPerV)/4096<=.125){
        bool fits=true;for(unsigned i=0;i<2;i++)if(uvHi[i]-floorf(uvLo[i])>65535.f/2048)fits=false;
        if(fits){d->uv=MPUVRepeat;for(unsigned i=0;i<2;i++)d->tile[i]=(int32_t)floorf(uvLo[i]);}
    }
    MPLayout l;return MPDescribe(d,&l);
}
static void AppendPadded(NSMutableData *d,const void *bytes,NSUInteger len){
    [d appendBytes:bytes length:len];[d increaseLengthBy:(4-(d.length&3))&3];
}
static void RecordSeam(NSMutableData *seams,F32 src,const float*decoded,uint32_t cell,bool packed){
    Seam s={.cell=cell,.packed=packed};
    for(unsigned i=0;i<3;i++){float zero=src.pos[i]==0?0:src.pos[i];memcpy(&s.original[i],&zero,4);s.decoded[i]=decoded[i]==0?0:decoded[i];}
    [seams appendBytes:&s length:sizeof(s)];
}
static int SeamCompare(const void *pa,const void *pb){return memcmp(((const Seam*)pa)->original,((const Seam*)pb)->original,12);}
static uint64_t Seams(NSMutableData *seams){
    NSUInteger n=seams.length/sizeof(Seam);Seam *p=seams.mutableBytes;
    qsort(p,n,sizeof(*p),SeamCompare);uint64_t shared=0,mixed=0,mixedDrift=0;double worst=0;
    for(NSUInteger i=0;i<n;){
        NSUInteger j=i+1;while(j<n&&!memcmp(p[i].original,p[j].original,12))j++;
        // Every stored representative across groups, including exact fallback.
        NSUInteger firstPacked=NSUIntegerMax,firstFull=NSUIntegerMax;
        for(NSUInteger k=i;k<j;k++){
            if(p[k].packed){
                if(firstPacked==NSUIntegerMax)firstPacked=k;
                else {CHECK(!memcmp(p[firstPacked].decoded,p[k].decoded,12));shared+=p[firstPacked].cell!=p[k].cell;}
            }else if(firstFull==NSUIntegerMax)firstFull=k;
        }
        if(firstPacked!=NSUIntegerMax&&firstFull!=NSUIntegerMax){
            mixed++;
            if(memcmp(p[firstPacked].decoded,p[firstFull].decoded,12)){mixedDrift++;
                for(unsigned k=0;k<3;k++)worst=fmax(worst,fabs(p[firstPacked].decoded[k]-p[firstFull].decoded[k]));}
        }
        i=j;
    }
    printf("packed-to-packed shared original position samples: %llu matched; mixed fallback/packed shared positions=%llu drift=%llu max=%.9g m\n",
       (unsigned long long)shared,(unsigned long long)mixed,(unsigned long long)mixedDrift,worst);
    return mixedDrift;
}
static void AddGroup(SCNGeometry *g,NSUInteger j,Finish*f,NSUInteger material,uint32_t cell,
                     NSMutableData *full,NSMutableData *packed,NSMutableData *indices,NSMutableData *draws,NSMutableData *seams,Stats *stats){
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
    d.packed=Choose(v,nv,f,&d.d);
    AppendPadded(full,v,local.length);AppendPadded(indices,ix.bytes,ix.length);
    unsigned bin=0;MPLayout layout;
    if(d.packed){
        CHECK(MPDescribe(&d.d,&layout));bin=layout.stride==16?1:layout.stride==20?(d.d.lit?2:3):4;
        NSMutableData *bytes=[NSMutableData dataWithLength:nv*layout.stride];uint8_t *o=bytes.mutableBytes;
        for(uint32_t i=0;i<nv;i++){
            MPVertex p=Prepare(v[i]),q;CHECK(MPEncodeVertex(&d.d,&p,o+i*layout.stride,layout.stride)&&MPDecodeVertex(&d.d,o+i*layout.stride,layout.stride,&q));
            for(unsigned k=0;k<3;k++){
                stats[bin].errorPos=fmax(stats[bin].errorPos,fabs(p.position[k]-q.position[k]));
                if(f.lit)stats[bin].errorNormal=fmax(stats[bin].errorNormal,fabs(p.normal[k]-q.normal[k]));
            }
            for(unsigned k=0;k<2;k++){
                double err=fabs(p.uv[k]-q.uv[k]);stats[bin].errorUV=fmax(stats[bin].errorUV,err);
                stats[bin].errorTexel=fmax(stats[bin].errorTexel,err*(k?f.texture.height*f.scale.y:f.texture.width*f.scale.x));
            }
            stats[bin].errorAO=fmax(stats[bin].errorAO,fabs(p.rgba[0]-q.rgba[0]));RecordSeam(seams,v[i],q.position,cell,true);
        }
        CHECK(MPValidateVertices(&d.d,bytes.bytes,bytes.length,nv,65536));AppendPadded(packed,bytes.bytes,bytes.length);
    }else {AppendPadded(packed,v,local.length);for(uint32_t i=0;i<nv;i++)RecordSeam(seams,v[i],v[i].pos,cell,false);}
    stats[bin].groups++;stats[bin].vertices+=nv;stats[bin].indices+=ci;stats[bin].bytes+=nv*(d.packed?layout.stride:FloatStride);
    CHECK(d.a%4==0&&d.b%4==0&&d.index%4==0);
    [draws appendBytes:&d length:sizeof(d)];
}
static void Attr(MTLVertexDescriptor*d,unsigned i,MTLVertexFormat format,unsigned off){d.attributes[i].format=format;d.attributes[i].offset=off;d.attributes[i].bufferIndex=0;}
typedef struct{unsigned stride,normal,uv,payload;} ExactLayout;
// Naturally 4-byte aligned, distinct QA-only layout; no disk ABI or game switch.
static ExactLayout Exact(const MPDescriptor*d){
    bool wide=d->uv==MPUVWide;
    return (ExactLayout){d->lit?(wide?28:24):(wide?24:20),d->lit?12:255,d->lit?16:12,d->lit?(wide?24:20):(wide?20:16)};
}
static NSMutableData *ExtractExact(NSData*full,NSData*packed,NSMutableData*draws){
    NSMutableData *data=[NSMutableData data];
    Draw *items=draws.mutableBytes;
    for(NSUInteger i=0;i<draws.length/sizeof(*items);i++){
        Draw *d=&items[i];d->c=data.length;const F32 *source=(const F32*)((const uint8_t*)full.bytes+d->a);
        if(!d->packed){AppendPadded(data,source,d->vertices*sizeof(F32));continue;}
        MPLayout old;CHECK(MPDescribe(&d->d,&old));ExactLayout l=Exact(&d->d);NSMutableData *group=[NSMutableData dataWithLength:d->vertices*l.stride];
        const uint8_t*b=(const uint8_t*)packed.bytes+d->b;uint8_t*o=group.mutableBytes;
        for(uint32_t j=0;j<d->vertices;j++,b+=old.stride,o+=l.stride){
            memcpy(o,source[j].pos,12);
            if(d->d.lit)memcpy(o+l.normal,b+old.normal,3);
            memcpy(o+l.uv,b+old.uv,d->d.uv==MPUVWide?8:4);memcpy(o+l.payload,b+old.payload,4);
        }
        AppendPadded(data,group.bytes,group.length);
    }
    return data;
}
enum { MixPosition=1,MixNormal=2,MixUV=4,MixAO=8 };
static void Mix(NSMutableData*buffer,NSData*full,NSData*packed,NSData*draws,unsigned flags){
    CHECK(buffer.length==full.length);memcpy(buffer.mutableBytes,full.bytes,full.length);
    const Draw *items=draws.bytes;
    for(NSUInteger i=0;i<draws.length/sizeof(*items);i++){
        const Draw*d=&items[i];if(!d->packed)continue;MPLayout l;CHECK(MPDescribe(&d->d,&l));
        const uint8_t*in=(const uint8_t*)packed.bytes+d->b;F32*out=(F32*)((uint8_t*)buffer.mutableBytes+d->a);
        for(uint32_t j=0;j<d->vertices;j++){
            MPVertex v;CHECK(MPDecodeVertex(&d->d,in+j*l.stride,l.stride,&v));
            if(flags&MixPosition)memcpy(out[j].pos,v.position,12);
            if((flags&MixNormal)&&d->d.lit)memcpy(out[j].normal,v.normal,12);
            if(flags&MixUV)memcpy(out[j].uv,v.uv,8);
            if(flags&MixAO)memcpy(out[j].rgba,v.rgba,16);
        }
    }
}
static id<MTLRenderPipelineState> Pipeline(id<MTLDevice>device,id<MTLLibrary>lib,const MPDescriptor *desc,bool exact){
    MTLVertexDescriptor *d=MTLVertexDescriptor.vertexDescriptor;NSString *name=@"railFloat";
    if(desc&&exact){
        ExactLayout l=Exact(desc);Attr(d,0,MTLVertexFormatFloat3,0);
        if(desc->lit)Attr(d,1,MTLVertexFormatChar3Normalized,l.normal);
        Attr(d,2,desc->uv==MPUVWide?MTLVertexFormatFloat2:MTLVertexFormatUShort2,l.uv);
        Attr(d,3,MTLVertexFormatUChar4Normalized,l.payload);d.layouts[0].stride=l.stride;
        name=desc->uv==MPUVWide?(desc->lit?@"railExactWideLit":@"railExactWideBaked"):(desc->lit?@"railExactLit":@"railExactBaked");
    }else if(desc){
        MPLayout l;CHECK(MPDescribe(desc,&l));
        Attr(d,0,MTLVertexFormatUShort3,0);
        if(desc->lit)Attr(d,1,MTLVertexFormatChar3Normalized,l.normal);
        Attr(d,2,desc->uv==MPUVWide?MTLVertexFormatFloat2:MTLVertexFormatUShort2,l.uv);
        Attr(d,3,MTLVertexFormatUChar4Normalized,l.payload);d.layouts[0].stride=l.stride;
        name=desc->uv==MPUVWide?(desc->lit?@"railWideLit":@"railWideBaked"):(desc->lit?@"railLit":@"railBaked");
    }else{
        Attr(d,0,MTLVertexFormatFloat3,0);Attr(d,1,MTLVertexFormatFloat3,12);Attr(d,2,MTLVertexFormatFloat2,24);Attr(d,3,MTLVertexFormatFloat4,32);
        d.layouts[0].stride=FloatStride;
    }
    d.layouts[0].stepFunction=MTLVertexStepFunctionPerVertex;
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];p.vertexDescriptor=d;p.vertexFunction=[lib newFunctionWithName:name];p.fragmentFunction=[lib newFunctionWithName:@"railSurface"];
    p.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm_sRGB;p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    NSError *err=nil;id<MTLRenderPipelineState> pipe=[device newRenderPipelineStateWithDescriptor:p error:&err];if(!pipe)NSLog(@"%@",err);CHECK(pipe);return pipe;
}
static simd_float4x4 Camera(simd_float3 eye,simd_float3 target){
    simd_float3 f=simd_normalize(target-eye),r=simd_normalize(simd_cross(f,(simd_float3){0,1,0})),u=simd_cross(r,f);
    simd_float4x4 view={.columns={{r.x,u.x,-f.x,0},{r.y,u.y,-f.y,0},{r.z,u.z,-f.z,0},{-simd_dot(r,eye),-simd_dot(u,eye),simd_dot(f,eye),1}}};
    float sy=1/tanf(.92f/2),sx=sy*Height/Width,near=.2f,far=400.f,z=far/(near-far);
    simd_float4x4 proj={.columns={{sx,0,0,0},{0,sy,0,0},{0,0,z,-1},{0,0,near*z,0}}};
    return simd_mul(proj,view);
}
static NSData *Frame(id<MTLCommandQueue>queue,id<MTLTexture>target,id<MTLTexture>depth,id<MTLDepthStencilState>ds,
                     NSArray<id<MTLRenderPipelineState>> *pipes,NSArray<Finish*>*materials,NSData*draws,
                     id<MTLBuffer>verts,id<MTLBuffer>indices,simd_float4x4 vp,unsigned mode){
    MTLRenderPassDescriptor*pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=target;pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;pass.colorAttachments[0].clearColor=MTLClearColorMake(.02,.025,.04,0);
    pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.storeAction=MTLStoreActionDontCare;
    pass.depthAttachment.clearDepth=1;
    id<MTLCommandBuffer> cb=queue.commandBuffer;id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:pass];CHECK(e);
    [e setDepthStencilState:ds];[e setCullMode:MTLCullModeNone];
    const Draw *items=draws.bytes;
    for(NSUInteger i=0;i<draws.length/sizeof(*items);i++){
        const Draw *d=&items[i];Finish*f=materials[d->material];bool pack=mode&&d->packed;
        unsigned pipe=pack?(d->d.uv==MPUVWide?(d->d.lit?4:3):(d->d.lit?2:1)):0;if(pipe&&mode==2)pipe+=4;
        [e setRenderPipelineState:pipes[pipe]];
        const MPDescriptor c=d->d;Params p={.vp=vp,.origin={c.origin[0],c.origin[1],c.origin[2],0},.tile={c.tile[0],c.tile[1],c.uv,c.payload},
            .tint=f.tint,.scale=f.scale,.finish={f.effect,f.lit,0,0}};
        [e setVertexBuffer:verts offset:mode==2?d->c:mode==1?d->b:d->a atIndex:0];[e setVertexBytes:&p length:sizeof(p) atIndex:1];
        [e setFragmentBytes:&p length:sizeof(p) atIndex:1];[e setFragmentTexture:f.texture atIndex:0];[e setFragmentTexture:f.concrete atIndex:1];[e setFragmentSamplerState:f.sampler atIndex:0];
        [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:d->count indexType:MTLIndexTypeUInt16 indexBuffer:indices indexBufferOffset:d->index];
    }
    [e endEncoding];[cb commit];[cb waitUntilCompleted];if(cb.status!=MTLCommandBufferStatusCompleted)NSLog(@"%@",cb.error);CHECK(cb.status==MTLCommandBufferStatusCompleted);
    NSMutableData*d=[NSMutableData dataWithLength:Width*Height*4];[target getBytes:d.mutableBytes bytesPerRow:Width*4 fromRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0];return d;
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
    setvbuf(stdout,NULL,_IONBF,0);CHECK(argc==5);FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:@(argv[1])],*data=[NSURL fileURLWithPath:@(argv[2])],*out=[NSURL fileURLWithPath:@(argv[4])];
    NSError *error=nil;NSData *layout=[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"layout.json"]];
    LCCityMap*city=[LCCityMap open:map roots:@[data] layout:layout error:&error];if(!city)NSLog(@"%@",error);CHECK(city&&city.elevatedRail);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);printf("Metal device: %s\n",device.name.UTF8String);
    id<MTLCommandQueue> queue=[device newCommandQueue];CHECK(queue);
    MTKTextureLoader *loader=[[MTKTextureLoader alloc] initWithDevice:device];
    MTLTextureDescriptor*whiteDesc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];
    whiteDesc.storageMode=MTLStorageModeShared;whiteDesc.usage=MTLTextureUsageShaderRead;id<MTLTexture>white=[device newTextureWithDescriptor:whiteDesc];const uint32_t ff=UINT32_MAX;
    [white replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:&ff bytesPerRow:4];
    NSMutableArray<Finish*>*materials=[NSMutableArray array];
    NSMutableData *full=[NSMutableData data],*packed=[NSMutableData data],*indices=[NSMutableData data],*draws=[NSMutableData data],*seams=[NSMutableData data];Stats stats[5]={0};
    NSUInteger sourceV=0,sourceI=0;uint32_t cells=0;
    @autoreleasepool {
        id cover=CFBridgingRelease(LCCityImageAtURL([map URLByAppendingPathComponent:@"landcover.png"],0));CHECK(cover);
        NSArray *palette=LCCityPalette(city,cover);LCRailCoach*coach=[[LCRailCoach alloc]initWithRoots:city.roots error:&error];if(!coach)NSLog(@"%@",error);CHECK(coach);
        LCElevatedRail*rail=[[LCElevatedRail alloc]initWithSurvey:city.elevatedRail roots:city.roots palette:palette art:coach];CHECK(rail&&rail.covers.length);
        SCNNode*steel=[rail.root childNodeWithName:@"Elevated steelwork" recursively:NO];CHECK(steel);
        for(SCNNode*node in steel.childNodes)@autoreleasepool{
            SCNGeometry*g=node.geometry;CHECK(g&&g.geometryElementCount==g.materials.count);
            sourceV+=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.vectorCount;
            for(NSUInteger j=0;j<g.geometryElementCount;j++)@autoreleasepool{
                SCNMaterial*m=g.materials[j];NSUInteger k=0;for(;k<materials.count;k++)if(materials[k].source==m)break;
                if(k==materials.count)[materials addObject:Material(m,device,loader,white)];
                sourceI+=g.geometryElements[j].primitiveCount*3;
                AddGroup(g,j,materials[k],k,cells,full,packed,indices,draws,seams,stats);
            }cells++;
        }
    }
    uint64_t totalV=0,totalI=0,totalB=0;
    const char*names[]={"F32 fallback","16 baked","20 lit","20 baked wide","24 lit wide"};
    for(unsigned i=0;i<5;i++){
        Stats s=stats[i];totalV+=s.vertices;totalI+=s.indices;totalB+=s.bytes;
        printf("FORMAT %s: groups=%llu vertices=%llu triangles=%llu bytes=%llu posError=%.9g uvError=%.9g sampledTexelError=%.9g normalError=%.9g AOError=%.9g\n",names[i],(unsigned long long)s.groups,(unsigned long long)s.vertices,(unsigned long long)(s.indices/3),(unsigned long long)s.bytes,s.errorPos,s.errorUV,s.errorTexel,s.errorNormal,s.errorAO);
    }
    CHECK(totalI==sourceI&&totalV==sourceV&&totalB==packed.length&&full.length==sourceV*48&&cells>0);
    printf("ACTUAL RAIL source cells=%u distinct materials=%lu vertices=%lu triangles=%lu grouped vertices=%llu; F32=%lu V2+fallback=%lu unchanged UInt16 index bytes+pad=%lu\n",cells,(unsigned long)materials.count,(unsigned long)sourceV,(unsigned long)(sourceI/3),(unsigned long long)totalV,(unsigned long)full.length,(unsigned long)packed.length,(unsigned long)indices.length);
    uint64_t mixedDrift=Seams(seams);CHECK(stats[0].vertices<totalV);
    uint64_t old=device.currentAllocatedSize;
    id<MTLBuffer>a=[device newBufferWithBytes:full.bytes length:full.length options:MTLResourceStorageModeShared];CHECK(a);uint64_t an=device.currentAllocatedSize-old;
    old=device.currentAllocatedSize;id<MTLBuffer>b=[device newBufferWithBytes:packed.bytes length:packed.length options:MTLResourceStorageModeShared];CHECK(b);uint64_t bn=device.currentAllocatedSize-old;
    id<MTLBuffer>ix=[device newBufferWithBytes:indices.bytes length:indices.length options:MTLResourceStorageModeShared];CHECK(ix);
    NSMutableData*exactData=ExtractExact(full,packed,draws);old=device.currentAllocatedSize;
    id<MTLBuffer>exact=[device newBufferWithBytes:exactData.bytes length:exactData.length options:MTLResourceStorageModeShared];CHECK(exact);
    printf("EXACT-POS candidate bytes=%lu allocatedSize=%lu currentAllocatedSize delta=%llu\n",(unsigned long)exactData.length,(unsigned long)exact.allocatedSize,(unsigned long long)(device.currentAllocatedSize-old));
    printf("ACTUAL native allocatedSize F32=%lu V2=%lu index=%lu; device increments F32=%llu V2=%llu\n",(unsigned long)a.allocatedSize,(unsigned long)b.allocatedSize,(unsigned long)ix.allocatedSize,(unsigned long long)an,(unsigned long long)bn);
    NSString *source=[NSString stringWithContentsOfFile:@(argv[3]) encoding:NSUTF8StringEncoding error:&error];CHECK(source);
    id<MTLLibrary> lib=[device newLibraryWithSource:source options:nil error:&error];if(!lib)NSLog(@"%@",error);CHECK(lib);
    MPDescriptor baked={.uv=MPUVRepeat,.payload=MPAO},lit=baked,bakedWide=baked,litWide=baked;lit.lit=true;litWide.lit=true;litWide.uv=bakedWide.uv=MPUVWide;
    NSArray*pipes=@[Pipeline(device,lib,NULL,false),Pipeline(device,lib,&baked,false),Pipeline(device,lib,&lit,false),Pipeline(device,lib,&bakedWide,false),Pipeline(device,lib,&litWide,false),
        Pipeline(device,lib,&baked,true),Pipeline(device,lib,&lit,true),Pipeline(device,lib,&bakedWide,true),Pipeline(device,lib,&litWide,true)];
    id<MTLBuffer>scratch=[device newBufferWithLength:full.length options:MTLResourceStorageModeShared];CHECK(scratch);
    NSMutableData*mixed=[NSMutableData dataWithLength:full.length];
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:Width height:Height mipmapped:NO];
    desc.storageMode=MTLStorageModeShared;desc.usage=MTLTextureUsageRenderTarget;id<MTLTexture>target=[device newTextureWithDescriptor:desc];
    desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:Width height:Height mipmapped:NO];desc.storageMode=MTLStorageModePrivate;desc.usage=MTLTextureUsageRenderTarget;id<MTLTexture>depth=[device newTextureWithDescriptor:desc];CHECK(target&&depth);
    MTLDepthStencilDescriptor*state=[MTLDepthStencilDescriptor new];state.depthCompareFunction=MTLCompareFunctionLessEqual;state.depthWriteEnabled=YES;id<MTLDepthStencilState>ds=[device newDepthStencilStateWithDescriptor:state];
    unsigned station=0;bool visualPass=true,exactPass=true;
    for(NSDictionary *site in city.elevatedRail[@"stations"])@autoreleasepool{
        simd_float2 p=LCJSONRenderPoint(site[@"center"]);
        simd_float4x4 vp=Camera((simd_float3){p.x+13,14,p.y+23},(simd_float3){p.x,6.7,p.y});
        NSData*base=Frame(queue,target,depth,ds,pipes,materials,draws,a,ix,vp,0);
        NSData*candidate=Frame(queue,target,depth,ds,pipes,materials,draws,b,ix,vp,1);
        NSData*control=Frame(queue,target,depth,ds,pipes,materials,draws,a,ix,vp,0);
        PixelStats s=Compare(base,candidate),aa=Compare(base,control);Print("F32-V2",station,s);Print("F32-F32",station,aa);
        bool stable=aa.max==0&&aa.changedCoverage==0;
        visualPass &= stable&&s.changedCoverage<=.0015*s.covered&&s.p95<=3&&s.over8<=.005*s.covered;
        NSURL *path=[out URLByAppendingPathComponent:[NSString stringWithFormat:@"real-rail-%u-f32.png",station]];PNG(base,path);
        path=[out URLByAppendingPathComponent:[NSString stringWithFormat:@"real-rail-%u-v2.png",station]];PNG(candidate,path);
        NSData*ep=Frame(queue,target,depth,ds,pipes,materials,draws,exact,ix,vp,2);
        PixelStats ex=Compare(base,ep);Print("F32-EXACT-POS",station,ex);
        exactPass &= stable&&ex.changedCoverage==0&&ex.p95<=3&&ex.over8<=.005*ex.covered;
        path=[out URLByAppendingPathComponent:[NSString stringWithFormat:@"real-rail-%u-exact-pos.png",station]];PNG(ep,path);
        const unsigned masks[]={MixPosition,MixNormal,MixUV,MixAO,MixPosition|MixNormal|MixUV|MixAO,MixNormal|MixUV|MixAO};
        const char*names[]={"F32-POSITION-ONLY","F32-NORMAL-ONLY","F32-UV-ONLY","F32-AO-ONLY","F32-ALL-DECODED","F32-OTHER-ONLY"};
        for(unsigned test=0;test<6;test++)@autoreleasepool{
            Mix(mixed,full,packed,draws,masks[test]);memcpy(scratch.contents,mixed.bytes,mixed.length);
            NSData*p=Frame(queue,target,depth,ds,pipes,materials,draws,scratch,ix,vp,0);
            Print(names[test],station,Compare(base,p));
            if(test==0){path=[out URLByAppendingPathComponent:[NSString stringWithFormat:@"real-rail-%u-pos-only.png",station]];PNG(p,path);}
            if(test==4)Print("DECODED-V2",station,Compare(p,candidate));
            if(test==5)Print("OTHER-DECODED-EXACT-POS",station,Compare(p,ep));
        }
        NSData*control2=Frame(queue,target,depth,ds,pipes,materials,draws,a,ix,vp,0);
        PixelStats aa2=Compare(base,control2);Print("F32-F32-SECOND",station,aa2);
        stable=aa2.max==0&&aa2.changedCoverage==0;visualPass&=stable;exactPass&=stable;
        station++;
    }
    printf("REVIEW %s V2 visual error gate; %s mixed exact seam gate; %s exact-position stricter coverage gate; no production enablement\n",visualPass?"PASS":"HOLD",mixedDrift?"HOLD":"PASS",exactPass?"PASS":"HOLD");
    CHECK(station>0);
    return visualPass&&!mixedDrift&&exactPass?0:3;
}}
