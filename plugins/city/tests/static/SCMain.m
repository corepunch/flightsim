#import "StaticCity.h"
#import <mach/mach.h>
#import <mach/mach_time.h>

void SCRequire(BOOL ok, NSString *description) {
    if (!ok) {
        fprintf(stderr,"StaticCity: %s\n",(description ?: @"Metal operation failed").UTF8String);
        exit(1);
    }
}

// MARK: - Snapshot upload
typedef struct { const uint8_t *next, *end; } Cursor;
static const void *Take(Cursor *cursor, size_t bytes) {
    SCRequire(bytes<=(size_t)(cursor->end-cursor->next),@"Truncated city.bin");
    const void *start=cursor->next;
    cursor->next+=bytes;
    return start;
}

static id<MTLTexture> Upload(id<MTLDevice> device, id<MTLBlitCommandEncoder> blit,
                             uint32_t width,uint32_t height,const void *rgba) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:width height:height mipmapped:width>1||height>1];
    d.storageMode=MTLStorageModeShared;
    d.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> t=[device newTextureWithDescriptor:d];
    SCRequire(t!=nil,@"Cannot allocate a city texture");
    [t replaceRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0 withBytes:rgba bytesPerRow:4*width];
    if (t.mipmapLevelCount>1) [blit generateMipmapsForTexture:t];
    return t;
}

// Keep the verified cooked facade blocks and all their mip levels.
// Sampling UNorm gives the same display-referred values as RGBA8 here.
static id<MTLTexture> UploadImage(id<MTLDevice> device,id<MTLBlitCommandEncoder> blit,Cursor *src) {
    const SCImage *image=Take(src,sizeof(SCImage));
    uint32_t w=image->width,h=image->height;
    SCRequire(w && h && w<=16384 && h<=16384,@"Invalid texture dimensions");
    if (!image->codec) return Upload(device,blit,w,h,Take(src,4ull*w*h));
    SCRequire((image->codec==1 || image->codec==7) && device.supportsBCTextureCompression,
              @"Unsupported block compression");
    MTLPixelFormat format=image->codec==7 ? MTLPixelFormatBC7_RGBAUnorm : MTLPixelFormatBC1_RGBA;
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
        width:w height:h mipmapped:YES];
    d.storageMode=MTLStorageModeShared;
    d.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> texture=[device newTextureWithDescriptor:d];
    SCRequire(texture!=nil,@"Cannot allocate a compressed texture");
    for (NSUInteger i=0;i<texture.mipmapLevelCount;i++) {
        NSUInteger row=((w+3)/4)*(image->codec==7 ? 16 : 8);
        const void *level=Take(src,row*((h+3)/4));
        [texture replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:i withBytes:level bytesPerRow:row];
        w=MAX(1,w/2); h=MAX(1,h/2);
    }
    return texture;
}

@implementation SCStaticCity
- (void)dealloc {
    free(meshes);
    free(draws);
}

- (instancetype)initWithQueue:(id<MTLCommandQueue>)queue {
    if (!(self=[super init])) return nil;
    device=queue.device;
    NSError *error=nil;
    library=[device newLibraryWithURL:[NSURL fileURLWithPath:@"StaticCity.metallib"] error:&error];
    SCRequire(library!=nil,error.localizedDescription);
    NSData * __attribute__((objc_precise_lifetime)) file=[NSData dataWithContentsOfFile:@"city.bin" options:NSDataReadingMappedAlways error:&error];
    SCRequire(file.length>=sizeof(SCHeader),@"Missing or empty city.bin");
    Cursor scan={file.bytes,(const uint8_t *)file.bytes+file.length};
    const SCHeader *header=Take(&scan,sizeof(SCHeader));
    SCRequire(header->magic==SCMagic && header->meshCount && header->meshCount<=file.length/sizeof(SCMesh),
              @"Invalid static city header");
    meshCount=header->meshCount;
    size_t vBytes=0,iBytes=0;
    Cursor src=scan;
    for (uint32_t m=0;m<meshCount;m++) {
        const SCMesh *mesh=Take(&scan,sizeof(SCMesh));
        size_t length=mesh->vertexCount*sizeof(SCVertex);
        Take(&scan,length);
        vBytes+=length;
        SCRequire(mesh->vertexCount && mesh->groupCount && mesh->groupCount<=UINT32_MAX-drawCount,
                  @"Invalid mesh");
        drawCount+=mesh->groupCount;
        for (uint32_t i=0;i<mesh->groupCount;i++) {
            const SCGroup *g=Take(&scan,sizeof(SCGroup));
            SCRequire(g->texture<=header->textureCount && (g->indexWidth==2 || g->indexWidth==4) &&
                      g->indexCount && !(g->indexCount%3),@"Invalid triangle group");
            size_t bytes=((size_t)g->indexWidth*g->indexCount+3)&~(size_t)3;
            Take(&scan,bytes);
            iBytes+=bytes;
        }
    }
    SCRequire(vBytes<=UINT32_MAX && iBytes<=UINT32_MAX,@"Snapshot exceeds 32-bit offsets");
    meshes=calloc(meshCount,sizeof(*meshes));
    draws=calloc(drawCount,sizeof(*draws));
    vertices=[device newBufferWithLength:vBytes options:MTLResourceStorageModeShared];
    indices=[device newBufferWithLength:iBytes options:MTLResourceStorageModeShared];
    SCRequire(meshes && draws && vertices && indices,@"Cannot allocate static geometry");
    uint32_t vertex=0,draw=0,index=0;
    for (uint32_t m=0;m<meshCount;m++) {
        const SCMesh *mesh=Take(&src,sizeof(SCMesh));
        const SCVertex *v=Take(&src,mesh->vertexCount*sizeof(*v));
        SCBounds *box=&meshes[m];
        box->firstVertex=vertex;
        box->count=mesh->vertexCount;
        box->firstDraw=draw;
        box->draws=mesh->groupCount;
        box->low=(simd_float3)FLT_MAX;
        box->high=(simd_float3)-FLT_MAX;
        for (uint32_t i=0;i<box->count;i++) {
            simd_float3 p={v[i].position[0],v[i].position[1],v[i].position[2]};
            SCRequire(isfinite(p.x)&&isfinite(p.y)&&isfinite(p.z),@"Nonfinite vertex");
            box->low=simd_min(box->low,p);
            box->high=simd_max(box->high,p);
        }
        memcpy((SCVertex *)vertices.contents+vertex,v,mesh->vertexCount*sizeof(*v));
        vertex+=mesh->vertexCount;
        for (uint32_t i=0;i<box->draws;i++) {
            const SCGroup *g=Take(&src,sizeof(SCGroup));
            size_t bytes=((size_t)g->indexWidth*g->indexCount+3)&~(size_t)3;
            const void *data=Take(&src,bytes);
            for (uint32_t j=0;j<g->indexCount;j++) {
                uint32_t id=g->indexWidth==2 ? ((const uint16_t *)data)[j] : ((const uint32_t *)data)[j];
                SCRequire(id<box->count,@"Index outside its mesh");
            }
            memcpy((uint8_t *)indices.contents+index,data,bytes);
            draws[draw++]=(SCDraw){*g,index};
            index+=bytes;
            triangleCount+=g->indexCount/3;
        }
    }
    id<MTLCommandBuffer> command=[queue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
    uint32_t white=UINT32_MAX;
    NSMutableArray *images=[NSMutableArray arrayWithObject:Upload(device,blit,1,1,&white)];
    for (uint32_t i=0;i<header->textureCount;i++) {
        [images addObject:UploadImage(device,blit,&src)];
    }
    SCRequire(src.next==src.end,@"Unexpected data after city textures");
    textures=images;
    [blit endEncoding];
    [command commit];
    [command waitUntilCompleted];
    SCRequire(command.status==MTLCommandBufferStatusCompleted,command.error.localizedDescription);
    return self;
}
@end

// MARK: - Fixed world and view coordinates
static simd_float4x4 Look(simd_float3 eye,simd_float3 back) {
    simd_float3 right=simd_normalize(simd_cross((simd_float3){0,1,0},back));
    simd_float3 up=simd_cross(back,right);
    simd_float4x4 world=matrix_identity_float4x4;
    world.columns[0].xyz=right;
    world.columns[1].xyz=up;
    world.columns[2].xyz=back;
    world.columns[3].xyz=eye;
    return simd_inverse(world);
}

SCFrame SCView(float angle) {
    simd_float3 eye={-120,2,65};
    simd_float3 back=simd_normalize((simd_float3){sinf(angle),-3.f/65.f,cosf(angle)});
    float sy=1/tanf((float)M_PI/6),near=.1f,far=525;
    // Reverse Z retains precision at distant curb and facade intersections.
    simd_float4x4 projection={.columns={{sy*SCHeight/SCWidth,0,0,0},{0,sy,0,0},
        {0,0,near/(far-near),-1},{0,0,near*far/(far-near),0}}};
    simd_float3 sun=simd_normalize((simd_float3){-.56f,.745f,-.365f});
    simd_float4x4 ortho={.columns={{1.f/84,0,0,0},{0,1.f/84,0,0},
        {0,0,-1.f/512,0},{0,0,.5f,1}}};
    SCFrame frame={simd_mul(projection,Look(eye,back)),simd_mul(ortho,Look(eye,sun)),
        {eye.x,eye.y,eye.z,1},{sun.x,sun.y,sun.z,0}};
    return frame;
}

// MARK: - Cold footprint and synchronized frame latency
static uint64_t Footprint(void) {
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    SCRequire(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS,
              @"Cannot read phys_footprint");
    return vm.phys_footprint;
}

static double Milliseconds(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)*1e-6;
}
static int Compare(const void *a,const void *b) {
    double x=*(const double *)a,y=*(const double *)b;
    return (x>y)-(x<y);
}

static void Save(id<MTLTexture> texture,NSString *backend,int view) {
    NSMutableData *image=[NSMutableData dataWithLength:SCWidth*SCHeight*4];
    [texture getBytes:image.mutableBytes bytesPerRow:SCWidth*4
               fromRegion:MTLRegionMake2D(0,0,SCWidth,SCHeight) mipmapLevel:0];
    NSString *path=[NSString stringWithFormat:@"%@-%d.bgra",backend,view];
    SCRequire([image writeToFile:path atomically:YES],@"Capture write failed");
}

int main(int argc,char **argv) {
    @autoreleasepool {
        BOOL capture=argc==2 && !strcmp(argv[1],"--capture");
        if (argc!=1 && !capture) return 2;
#ifdef CITY_SCENEKIT
        NSString *backend=@"scenekit";
#else
        NSString *backend=@"metal";
#endif
        enum { Warmup=12, Samples=120, Middle=Samples/2, Tail=(95*Samples+99)/100-1 };
        double start=Milliseconds();
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> queue=[device newCommandQueue];
        SCRequire(queue!=nil,@"No Metal device");
        SCStaticCity *city;
        SCCityRenderer *renderer;
        @autoreleasepool {
            city=[[SCStaticCity alloc] initWithQueue:queue];
            SCBakeSun(city,queue);
            renderer=[[SCCityRenderer alloc] initWithCity:city];
        }
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
            width:SCWidth height:SCHeight mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget;
        d.storageMode=MTLStorageModeShared;
        id<MTLTexture> color=[device newTextureWithDescriptor:d];
        d.pixelFormat=MTLPixelFormatDepth32Float;
        d.storageMode=MTLStorageModePrivate;
        MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture=color;
        pass.colorAttachments[0].loadAction=MTLLoadActionClear;
        pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        pass.colorAttachments[0].clearColor=MTLClearColorMake(.69,.80,.90,1);
        pass.depthAttachment.texture=[device newTextureWithDescriptor:d];
        pass.depthAttachment.loadAction=MTLLoadActionClear;
        pass.depthAttachment.storeAction=MTLStoreActionDontCare;
        pass.depthAttachment.clearDepth=0;
        SCRequire(color && pass.depthAttachment.texture,@"No render targets");
        double cpu[Samples],gpu[Samples],frame[Samples],firstTime=0;
        uint64_t first=0,warm=0,firstGPU=0;
        for (int i=0;i<(capture ? 4 : Warmup+Samples);i++) {
            int sample=i-Warmup;
            float angle=(float)(2*M_PI)*(capture ? i/4.f : MAX(0,sample+1)/(float)Samples);
            @autoreleasepool {
                double begin=Milliseconds();
                id<MTLCommandBuffer> command=[queue commandBuffer];
                [renderer encode:command pass:pass angle:angle time:i/60.0];
                [command commit];
                double submitted=Milliseconds();
                [command waitUntilCompleted];
                double complete=Milliseconds();
                SCRequire(command.status==MTLCommandBufferStatusCompleted,command.error.localizedDescription);
                if (capture) Save(color,backend,i);
                else if (sample>=0) {
                    cpu[sample]=submitted-begin;
                    gpu[sample]=1000*(command.GPUEndTime-command.GPUStartTime);
                    frame[sample]=complete-begin;
                    SCRequire(gpu[sample]>0,@"No GPU timestamps");
                }
            }
            if (!i) { firstTime=Milliseconds()-start; first=Footprint(); firstGPU=device.currentAllocatedSize; }
            if (i==Warmup-1) warm=Footprint();
        }
        if (capture) return 0;
        uint64_t turn=Footprint();
        qsort(cpu,Samples,sizeof(double),Compare);
        qsort(gpu,Samples,sizeof(double),Compare);
        qsort(frame,Samples,sizeof(double),Compare);
        NSDictionary *record=@{@"backend":backend,@"device":device.name,
            @"textures":@(city->textures.count-1),@"meshes":@(city->meshCount),@"triangles":@(city->triangleCount),@"draws":@(city->drawCount),
            @"first_gpu_bytes":@(firstGPU),@"first_bytes":@(first),@"warm_bytes":@(warm),@"turn_bytes":@(turn),
            @"gpu_bytes":@(device.currentAllocatedSize),@"first_ms":@(firstTime),
            @"cpu_ms":@((cpu[Middle-1]+cpu[Middle])*.5),@"gpu_ms":@((gpu[Middle-1]+gpu[Middle])*.5),
            @"frame_ms":@((frame[Middle-1]+frame[Middle])*.5),@"p95_ms":@(frame[Tail])};
        NSData *json=[NSJSONSerialization dataWithJSONObject:record options:0 error:NULL];
        fwrite(json.bytes,1,json.length,stdout);
        putchar('\n');
    }
}
