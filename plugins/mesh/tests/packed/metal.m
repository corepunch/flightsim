#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#include "../../packed/Packed.h"
#include <math.h>
#define CHECK(x) do {if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);}} while(0)
enum { SideVertices=6, Width=256, Height=192, PixelBytes=Width*Height*4 };
typedef struct { simd_int4 origin, tile; simd_float4 camera; } Params;
typedef struct { simd_float4 position, normal, uv, rgba; simd_uint4 meta; } Result;
_Static_assert(sizeof(Params)==48&&sizeof(Result)==80&&offsetof(MPVertex,normal)==12&&offsetof(MPVertex,uv)==24&&offsetof(MPVertex,rgba)==32&&offsetof(MPVertex,metadata)==48,"host fixture ABI");
typedef struct { MPDescriptor d[2];MPVertex src[2][SideVertices],cpu[2][SideVertices];uint8_t packed[2][SideVertices*MPLitWideBytes]; MPLayout layout; } Fixture;
static void Construct(MPUV uv,MPPayload payload,bool lit,Fixture *f){
    memset(f,0,sizeof(*f));
    const unsigned corners[]={0,1,2,2,1,3};
    for(unsigned side=0;side<2;side++){
        MPDescriptor *d=&f->d[side];d->lit=lit;d->uv=uv;d->payload=payload;
        d->origin[0]=(side?1000:968)*512;d->origin[1]=-(int32_t)(side?2:4)*512;d->origin[2]=0;
        if(uv==MPUVRepeat){d->tile[0]=side?999:990;d->tile[1]=side?-1000:-1008;}
        CHECK(MPDescribe(d,&f->layout));
        for(unsigned i=0;i<SideVertices;i++){
            unsigned c=corners[i];float x=999+(float)side+(c&1?1.f:0.f),y=c&2?.75125f:-.75125f;
            if(uv==MPUVWide)y=c&2?.75f:-.75f; // isolate wide-UV preservation from sampling at moved vertices
            MPVertex *v=&f->src[side][i];
            v->position[0]=x;v->position[1]=y;v->position[2]=.123456f;
            v->normal[0]=.6f;v->normal[1]=.8f;v->normal[2]=0;
            if(uv==MPUVUnit){v->uv[0]=.13563f+.2634f*(x-999);v->uv[1]=.4f+y*.34f;}
            if(uv==MPUVRepeat){v->uv[0]=1000.f+(x-1000)*.432185f;v->uv[1]=-999.f+y*.37121f;}
            if(uv==MPUVWide){v->uv[0]=500.f+(x-1000)*500.0f;v->uv[1]=-420.f+y*561.21f;}
            v->rgba[0]=.657212f;v->rgba[1]=payload==MPAO?v->rgba[0]:.54613f;v->rgba[2]=payload==MPAO?v->rgba[0]:.737f;v->rgba[3]=1;
            v->metadata=UINT32_C(0xfe12d35a);
            uint8_t *p=f->packed[side]+f->layout.stride*i;
            CHECK(MPEncodeVertex(d,v,p,f->layout.stride)&&MPDecodeVertex(d,p,f->layout.stride,&f->cpu[side][i]));
        }
        CHECK(MPValidateVertices(d,f->packed[side],f->layout.stride*SideVertices,SideVertices,65536));
    }
    // Shared actual geometry edge (both end points), differing section origins.
    for(unsigned a=0;a<SideVertices;a++)for(unsigned b=0;b<SideVertices;b++){
        MPVertex *l=&f->cpu[0][a],*r=&f->cpu[1][b];
        if(l->position[0]==1000&&r->position[0]==1000&&f->src[0][a].position[1]==f->src[1][b].position[1])
            CHECK(!memcmp(l->position,r->position,sizeof(l->position))&&!memcmp(l->uv,r->uv,sizeof(l->uv)));
    }
}
static void Attr(MTLVertexDescriptor *d,NSUInteger i,MTLVertexFormat format,NSUInteger off){
    d.attributes[i].format=format;d.attributes[i].offset=off;d.attributes[i].bufferIndex=0;
}
static id<MTLRenderPipelineState> Pipeline(id<MTLDevice> device,id<MTLLibrary> lib,const Fixture*f,bool packed){
    MTLVertexDescriptor *d=MTLVertexDescriptor.vertexDescriptor;
    NSString *name=@"referenceVertex";const MPDescriptor *desc=&f->d[0];
    if(packed){
        MPLayout l=f->layout;
        Attr(d,0,MTLVertexFormatUShort3,0);
        if(desc->lit)Attr(d,1,MTLVertexFormatChar3Normalized,l.normal);
        Attr(d,2,desc->uv==MPUVWide?MTLVertexFormatFloat2:MTLVertexFormatUShort2,l.uv);
        Attr(d,3,desc->payload==MPMetadataU32?MTLVertexFormatUInt:MTLVertexFormatUChar4Normalized,l.payload);
        d.layouts[0].stride=l.stride;
        name=desc->payload==MPMetadataU32?@"metaVertex":desc->uv==MPUVWide?(desc->lit?@"wideLitVertex":@"wideBakedVertex"):(desc->lit?@"litVertex":@"bakedVertex");
    }else{
        Attr(d,0,MTLVertexFormatFloat3,offsetof(MPVertex,position));
        Attr(d,1,MTLVertexFormatFloat3,offsetof(MPVertex,normal));
        Attr(d,2,MTLVertexFormatFloat2,offsetof(MPVertex,uv));
        Attr(d,3,MTLVertexFormatFloat4,offsetof(MPVertex,rgba));
        Attr(d,4,MTLVertexFormatUInt,offsetof(MPVertex,metadata));d.layouts[0].stride=sizeof(MPVertex);
    }
    d.layouts[0].stepFunction=MTLVertexStepFunctionPerVertex;
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];p.vertexDescriptor=d;
    p.vertexFunction=[lib newFunctionWithName:name];p.fragmentFunction=[lib newFunctionWithName:@"surface"];
    CHECK(p.vertexFunction && p.fragmentFunction);p.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm;
    NSError *error=nil;id<MTLRenderPipelineState> state=[device newRenderPipelineStateWithDescriptor:p error:&error];
    if(!state)NSLog(@"pipeline %@: %@",name,error);CHECK(state);return state;
}
static void Frame(id<MTLDevice> device,id<MTLCommandQueue> queue,id<MTLLibrary> lib,id<MTLTexture> tex,id<MTLTexture>target,
                  const Fixture *f,bool packed,Result *out,uint8_t *image){
    @autoreleasepool {
        id<MTLRenderPipelineState> pipeline=Pipeline(device,lib,f,packed);
        id<MTLBuffer> reads=[device newBufferWithLength:sizeof(Result)*12 options:MTLResourceStorageModeShared];CHECK(reads);
        memset(reads.contents,0xBB,reads.length);
        const uint16_t ids[]={0,1,2,3,4,5};
        id<MTLBuffer> idx=[device newBufferWithBytes:ids length:sizeof(ids) options:MTLResourceStorageModeShared];
        MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
        pass.colorAttachments[0].texture=target;pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
        pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        id<MTLCommandBuffer> cb=queue.commandBuffer;id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:pass];CHECK(e);
        [e setRenderPipelineState:pipeline];[e setFragmentTexture:tex atIndex:0];[e setCullMode:MTLCullModeNone];
        NSMutableArray *keep=[NSMutableArray array];
        for(unsigned side=0;side<2;side++){
            const MPDescriptor *d=&f->d[side];
            id<MTLBuffer> vertices=[device newBufferWithBytes:(packed?(const void *)f->packed[side]:(const void *)f->src[side])
                length:(packed?f->layout.stride:sizeof(MPVertex))*SideVertices options:MTLResourceStorageModeShared];CHECK(vertices);[keep addObject:vertices];
            const Params params={.origin={d->origin[0],d->origin[1],d->origin[2],d->lit},.tile={d->tile[0],d->tile[1],d->uv,d->payload},.camera={1000,0,.75,.9}};
            [e setVertexBuffer:vertices offset:0 atIndex:0];[e setVertexBytes:&params length:sizeof(params) atIndex:1];
            [e setVertexBuffer:reads offset:sizeof(Result)*SideVertices*side atIndex:2];
            [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:SideVertices indexType:MTLIndexTypeUInt16 indexBuffer:idx indexBufferOffset:0];
        }
        [e endEncoding];[cb commit];[cb waitUntilCompleted];
        if(cb.status!=MTLCommandBufferStatusCompleted)NSLog(@"render %@",cb.error);CHECK(cb.status==MTLCommandBufferStatusCompleted);
        memcpy(out,reads.contents,reads.length);
        [target getBytes:image bytesPerRow:Width*4 fromRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0];
    }
}
static void CheckFrame(const Fixture*f,const Result *a,const Result*b,const uint8_t *base,const uint8_t*packed){
    double p=0,n=0,u=0,c=0;unsigned differences=0,maxDelta=0,coverage=0,over2=0,covered=0;double sum=0;
    for(unsigned side=0;side<2;side++)for(unsigned i=0;i<SideVertices;i++){
        const Result *actual=b+side*SideVertices+i,*ref=a+side*SideVertices+i;const MPVertex *cpu=&f->cpu[side][i],*original=&f->src[side][i];
        for(unsigned j=0;j<3;j++){
            CHECK(ref->position[j]==original->position[j]&&actual->position[j]==cpu->position[j]);
            CHECK(fabsf(actual->normal[j]-cpu->normal[j])<=1e-7f);
            CHECK(ref->normal[j]==(f->d[0].lit?original->normal[j]:0));
            p=fmax(p,fabs(actual->position[j]-ref->position[j]));n=fmax(n,fabs(actual->normal[j]-ref->normal[j]));
        }
        for(unsigned j=0;j<2;j++){
            CHECK(ref->uv[j]==original->uv[j]&&fabsf(actual->uv[j]-cpu->uv[j])<=1e-7f);
            u=fmax(u,fabs(actual->uv[j]-ref->uv[j]));
        }
        for(unsigned j=0;j<4;j++){
            CHECK(fabsf(actual->rgba[j]-cpu->rgba[j])<=1e-7f);
            CHECK(ref->rgba[j]==(f->d[0].payload==MPMetadataU32?0:original->rgba[j]));
            c=fmax(c,fabs(actual->rgba[j]-ref->rgba[j]));
        }
        CHECK(actual->meta.x==cpu->metadata&&ref->meta.x==cpu->metadata);
    }
    for(unsigned i=0;i<PixelBytes;i+=4){
        coverage+=base[i+3]!=packed[i+3];covered+=base[i+3]!=0;
        if(base[i+3]&&packed[i+3]){unsigned d=0;for(unsigned j=0;j<3;j++)d=MAX(d,(unsigned)abs(base[i+j]-packed[i+j]));maxDelta=MAX(maxDelta,d);differences+=d>0;over2+=d>2;sum+=d;}
    }
    unsigned seamGaps=0;
    for(unsigned y=48;y<Height-48;y++)for(unsigned x=Width/2-2;x<Width/2+2;x++)if(packed[4*(y*Width+x)+3]!=255)seamGaps++;
    CHECK(covered>Width*Height/2&&seamGaps==0);
    printf("layout %u / uv %d / data %d: GPU errors pos=%.9g normal=%.9g uv=%.9g color=%.9g; covered=%u coverage-changed=%u covered-pixels-different=%u maxRGB=%u over2=%u mean-maxRGB=%.6f seam-gaps=%u\n",
       f->layout.stride,f->d[0].uv,f->d[0].payload,p,n,u,c,covered,coverage,differences,maxDelta,over2,sum/covered,seamGaps);
    CHECK(p<=1./1024&&n<=1./254+1e-7&&u<=(f->d[0].uv==MPUVUnit?1./131070+3e-8:f->d[0].uv==MPUVRepeat?1./4096:0)&&c<=1./510+3e-8);
    CHECK(maxDelta<=3&&over2<=covered/100&&coverage<=2*Width); // measured precision gate, not pixel-exact parity
}
static uint64_t Memory(id<MTLDevice>d,NSUInteger stride){
    // Isolate actual resource bytes with page rounding visible. A million
    // vertices' worth of repeated cells (not one out-of-range index section).
    @autoreleasepool{
        const NSUInteger n=1048576;uint64_t before=d.currentAllocatedSize;
        id<MTLBuffer>b=[d newBufferWithLength:n*stride options:MTLResourceStorageModeShared];CHECK(b);
        memset(b.contents,1,b.length);uint64_t after=d.currentAllocatedSize;CHECK(after>before);
        printf("Metal %lu x %lu stride: length=%lu allocatedSize=%lu currentAllocatedSize delta=%llu\n",(unsigned long)n,(unsigned long)stride,(unsigned long)b.length,(unsigned long)b.allocatedSize,(unsigned long long)(after-before));
        return after-before;
    }
}
int main(int argc,const char *argv[]){@autoreleasepool{
    CHECK(argc==2);id<MTLDevice>d=MTLCreateSystemDefaultDevice();CHECK(d);printf("Metal device: %s\n",d.name.UTF8String);
    NSError *err=nil;NSString *src=[NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:&err];CHECK(src);
    id<MTLLibrary>lib=[d newLibraryWithSource:src options:nil error:&err];if(!lib)NSLog(@"%@",err);CHECK(lib);
    id<MTLCommandQueue>queue=[d newCommandQueue];CHECK(queue);
    MTLTextureDescriptor*desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:Width height:Height mipmapped:NO];
    desc.storageMode=MTLStorageModeShared;desc.usage=MTLTextureUsageRenderTarget;id<MTLTexture>target=[d newTextureWithDescriptor:desc];CHECK(target);
    desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:16 mipmapped:NO];
    desc.storageMode=MTLStorageModeShared;desc.usage=MTLTextureUsageShaderRead;id<MTLTexture>tex=[d newTextureWithDescriptor:desc];CHECK(tex);
    uint8_t tiles[16*16*4];for(unsigned y=0;y<16;y++)for(unsigned x=0;x<16;x++){uint8_t *p=tiles+4*(16*y+x);p[0]=128+48*sin(6.283185307*x/16);p[1]=132+40*cos(6.283185307*y/16);p[2]=112+48*sin(6.283185307*(x+y)/16);p[3]=255;}
    [tex replaceRegion:MTLRegionMake2D(0,0,16,16) mipmapLevel:0 withBytes:tiles bytesPerRow:16*4];
    uint8_t base[PixelBytes],packed[PixelBytes];Result a[12],b[12];
    for(unsigned i=0;i<5;i++){
        bool lit=i==0||i==2;MPUV mode=i==0?MPUVUnit:i<=1?MPUVRepeat:i<=3?MPUVWide:MPUVRepeat;
        MPPayload payload=i==4?MPMetadataU32:i==0||i==3?MPRGBA:MPAO;
        Fixture f;Construct(mode,payload,lit,&f);Frame(d,queue,lib,tex,target,&f,false,a,base);Frame(d,queue,lib,tex,target,&f,true,b,packed);
        CheckFrame(&f,a,b,base,packed);
    }
    // Meaningful allocation baseline: existing City 48-byte GPU vertex
    // attributes (not MPVertex's extra test-only metadata).
    uint64_t old=Memory(d,48),baked=Memory(d,16),lit=Memory(d,20),wide=Memory(d,24);
    CHECK(old>baked&&old>lit&&old>wide);
    puts("PASS native vertex-descriptor/readback, adjacent sections, texture repeats, typed metadata, rendering and actual Metal buffer allocations");
    return 0;
}}
