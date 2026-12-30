#import "Route.h"
#include <sys/stat.h>
#include <unistd.h>
#include <errno.h>

#ifdef RC_DIRECT
// MARK: - Fixed-width bindings
static void MaterialCheck(BOOL valid,NSString *reason) {
    if (!valid) [NSException raise:@"CityMaterial" format:@"%@",reason];
}

static MTLSamplerAddressMode RCAddress(uint8_t wrap) {
    switch (wrap) {
        case 2: return MTLSamplerAddressModeRepeat;
        case 4: return MTLSamplerAddressModeMirrorRepeat;
        case 3: return MTLSamplerAddressModeClampToZero;
        default: return MTLSamplerAddressModeClampToEdge;
    }
}

typedef struct {
    simd_float2 step;
    float pixels;
    uint8_t base,coarserFrames,bound,history;
} RCMipDemand;

enum { UploadWindow=128*1024 };
@implementation RCMetalMaterials {
    id<MTLDevice> _device;
    NSData *_table;
    NSFileHandle *_source;
    uint64_t _length;
    uint8_t *_scratch;
    RCPMaterialHeader _count;
    const RCPTexture *_records;
    const RCPPipeline *_programs;
    const RCPSampler *_sampling;
    const RCPMaterial *_materials;
    const uint16_t *_maps;
    RCMipDemand *_demand;
    BOOL _volumes;
    RCProgram *__strong *_pipelines;
    id<MTLSamplerState> __strong *_samplers;
    id<MTLTexture> __strong *_textures;
    uint8_t *_life;
    uint64_t _uploadedBytes,_uploadCount;
    BOOL _profiling;
    uint64_t _uploadNS;
}

- (void)dealloc {
    if (_textures) for (unsigned i=0;i<_count.textures;i++) _textures[i]=nil;
    if (_pipelines) for (unsigned i=0;i<_count.programs;i++) _pipelines[i]=nil;
    if (_samplers) for (unsigned i=0;i<_count.samplers;i++) _samplers[i]=nil;
    free(_textures); free(_pipelines); free(_samplers);
    free(_demand); free(_life); free(_scratch);
}

- (instancetype)initWithDevice:(id<MTLDevice>)device directory:(NSString *)directory volumes:(BOOL)volumes {
    if (!(self=[super init])) return nil;
    _device=device;
    NSError *error=nil;
    _volumes=volumes;
    NSURL *url=[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:volumes ? @"Volumes.metallib" : @"City.metallib"]];
    _library=[device newLibraryWithURL:url error:&error];
    MaterialCheck(_library!=nil,error.localizedDescription ?: @"Missing city shader library");
    _source=[NSFileHandle fileHandleForReadingFromURL:
        [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"textures.bin"]] error:&error];
    struct stat status;
    MaterialCheck(_source && !fstat(_source.fileDescriptor,&status) && status.st_size>0,
                  error.localizedDescription ?: @"Missing city textures");
    _length=(uint64_t)status.st_size;
    _scratch=malloc(UploadWindow);
    MaterialCheck(_scratch!=NULL,@"Cannot allocate texture staging window");
    @autoreleasepool {
        NSData *data=[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:@"materials.bin"]
                                           options:NSDataReadingMappedAlways error:&error];
        MaterialCheck(data.length>=sizeof(_count),@"Missing city material table");
        memcpy(&_count,data.bytes,sizeof(_count));
        MaterialCheck(_count.magic==RCPMaterialMagic && _count.materials && _count.textures &&
                      _count.samplers && _count.programs && _count.uniforms,@"Invalid material header");
        NSUInteger bytes=_count.textures*sizeof(RCPTexture)+_count.programs*sizeof(RCPPipeline)+
            _count.samplers*sizeof(RCPSampler)+_count.materials*sizeof(RCPMaterial)+_count.maps*sizeof(uint16_t);
        NSUInteger offset=(sizeof(_count)+bytes+15)&~(NSUInteger)15;
        MaterialCheck(data.length==offset+_count.uniforms*sizeof(RCUniforms),@"Invalid material file size");
        _table=[NSData dataWithBytes:(const uint8_t *)data.bytes+sizeof(_count) length:bytes];
        _records=_table.bytes;
        _programs=(const RCPPipeline *)(_records+_count.textures);
        _sampling=(const RCPSampler *)(_programs+_count.programs);
        _materials=(const RCPMaterial *)(_sampling+_count.samplers);
        _maps=(const uint16_t *)(_materials+_count.materials);
        const RCUniforms *values=(const RCUniforms *)((const uint8_t *)data.bytes+offset);
        // All bindings are immutable before the first command. Discrete Mac
        // GPUs require 256-byte constant offsets, Apple GPUs use 16 here.
        NSUInteger align=[device supportsFamily:MTLGPUFamilyApple1] ? 16 : 256;
        _uniformStride=(sizeof(RCUniforms)+align-1)&~(align-1);
        _uniforms=[device newBufferWithLength:_uniformStride*_count.uniforms options:MTLResourceStorageModeShared];
        MaterialCheck(_uniforms!=nil,@"Cannot allocate city constants");
        for (unsigned i=0;i<_count.uniforms;i++)
            memcpy((uint8_t *)_uniforms.contents+i*_uniformStride,values+i,sizeof(*values));
        _textures=(id<MTLTexture> __strong *)calloc(_count.textures,sizeof(*_textures));
        _life=calloc(_count.textures,1);
        _demand=calloc(_count.materials,sizeof(*_demand));
        _pipelines=(RCProgram *__strong *)calloc(_count.programs,sizeof(*_pipelines));
        _samplers=(id<MTLSamplerState> __strong *)calloc(_count.samplers,sizeof(*_samplers));
        MaterialCheck(_textures && _life && _demand && _pipelines && _samplers,@"Cannot allocate material bindings");
        for (unsigned i=0;i<_count.maps;i++) MaterialCheck(_maps[i]<_count.textures,@"Invalid texture index");
        for (unsigned i=0;i<_count.materials;i++) {
            RCPMaterial m=_materials[i];
            MaterialCheck(m.mapCount && m.firstMap+m.mapCount<=_count.maps && m.sampler<_count.samplers &&
                          m.pipeline<_count.programs && m.uniforms<_count.uniforms,@"Invalid material reference");
            if (!m.mipLimit) continue;
            RCPTexture t=_records[_maps[m.firstMap]];
            MaterialCheck(t.width && t.height && t.type==MTLTextureType2D && m.mipLimit<t.mips &&
                          m.mipLimit<=__builtin_ctz(t.width|t.height),@"Invalid mip range");
            const RCUniforms *u=values+m.uniforms;
            _demand[i].step=(simd_float2){1.f/(t.width*fabsf(u->uv0.x)),1.f/(t.height*fabsf(u->uv1.y))};
        }
    }
    return self;
}

// MARK: - Immutable resources
- (void)beginFrameProfile { _profiling=YES; _uploadNS=0; }
- (double)uploadMS { return _uploadNS*1e-6; }

- (id<MTLTexture>)upload:(uint16_t)index base:(NSUInteger)base {
    uint64_t started=_profiling ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
    RCPTexture r=_records[index];
    MaterialCheck(r.width && r.height && r.depth && r.block && r.bytes && base<r.mips && r.mips<=16 &&
                  (uint64_t)r.offset+r.length<=_length,@"Invalid texture range");
    MTLTextureDescriptor *d=[MTLTextureDescriptor new];
    d.textureType=r.type;
    d.pixelFormat=r.format;
    d.width=r.width>>base;
    d.height=r.height>>base;
    d.depth=r.depth;
    d.arrayLength=r.arrayLength;
    d.mipmapLevelCount=r.mips-base;
    d.usage=MTLTextureUsageShaderRead;
    d.storageMode=MTLStorageModeShared;
    id<MTLTexture> texture=[_device newTextureWithDescriptor:d];
    MaterialCheck(texture!=nil,@"Cannot allocate city texture");
    NSUInteger start=0,end=0;
    int fd=_source.fileDescriptor;
    NSUInteger slices=r.type==MTLTextureTypeCube ? 6 : r.arrayLength;
    NSUInteger offset=0;
    for (unsigned level=0;level<r.mips;level++) {
        NSUInteger w=MAX(1,r.width>>level),h=MAX(1,r.height>>level),z=MAX(1,r.depth>>level);
        NSUInteger row=((w+r.block-1)/r.block)*r.bytes;
        NSUInteger image=row*((h+r.block-1)/r.block);
        for (NSUInteger slice=0;slice<slices;slice++) {
            MaterialCheck(offset+image*z<=r.length,@"Truncated texture payload");
            if (level>=base) {
                // Read consecutive rows of the requested mip tail in bounded runs.
                // A window can cover many small levels. replaceRegion consumes the
                // bytes synchronously before the window is refilled.
                MaterialCheck(row<=UploadWindow,@"Texture row exceeds upload window");
                NSUInteger rows=image/row;
                for (NSUInteger plane=0;plane<z;plane++) for (NSUInteger y=0;y<rows;) {
                    NSUInteger pos=offset+plane*image+y*row;
                    if (pos>=end || end-pos<row) {
                        start=pos;
                        end=MIN(start+UploadWindow,(NSUInteger)r.length);
                        for (NSUInteger at=start;at<end;) {
                            ssize_t got=pread(fd,_scratch+(at-start),end-at,(off_t)r.offset+at);
                            if (got<0 && errno==EINTR) continue;
                            MaterialCheck(got>0,@"Cannot read city texture");
                            at+=(NSUInteger)got;
                        }
                    }
                    NSUInteger n=MIN((end-pos)/row,rows-y);
                    MTLRegion region=MTLRegionMake3D(0,y*r.block,plane,w,MIN(n*r.block,h-y*r.block),1);
                    [texture replaceRegion:region mipmapLevel:level-base slice:slice
                                 withBytes:_scratch+(pos-start) bytesPerRow:row bytesPerImage:n*row];
                    y+=n;
                }
                _uploadedBytes+=image*z;
            }
            offset+=image*z;
        }
    }
    MaterialCheck(offset==r.length,@"Incorrect texture payload length");
    _uploadCount++;
    if (_profiling) _uploadNS+=clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-started;
    return texture;
}

- (id<MTLTexture>)texture:(uint32_t)textureID {
    MaterialCheck(textureID<_count.textures,@"Invalid world texture");
    if (!_textures[textureID]) _textures[textureID]=[self upload:(uint16_t)textureID base:0];
    _life[textureID]=UINT8_MAX; // The sky owns this texture for the lifetime of the world.
    return _textures[textureID];
}

- (id<MTLSamplerState>)newSampler:(RCPSampler)s {
    MTLSamplerDescriptor *d=[MTLSamplerDescriptor new];
    d.sAddressMode=RCAddress(s.wrapS);
    d.tAddressMode=RCAddress(s.wrapT);
    d.minFilter=d.magFilter=MTLSamplerMinMagFilterLinear;
    if (s.mip) d.mipFilter=MTLSamplerMipFilterLinear;
    d.maxAnisotropy=s.anisotropy;
    id<MTLSamplerState> sampler=[_device newSamplerStateWithDescriptor:d];
    MaterialCheck(sampler!=nil,@"Invalid city sampler");
    return sampler;
}

- (RCProgram *)newProgram:(RCPPipeline)p {
    RCPFunctions f=p.functions;
    MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
    d.vertexFunction=[_library newFunctionWithName:[NSString stringWithFormat:@"cityVertex%u",f.vertex]];
    d.fragmentFunction=[_library newFunctionWithName:[NSString stringWithFormat:@"cityPixel%u",f.fragment]];
    d.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    MTLRenderPipelineColorAttachmentDescriptor *color=d.colorAttachments[0];
    color.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    if (p.blend) {
        color.blendingEnabled=YES;
        color.sourceRGBBlendFactor=color.sourceAlphaBlendFactor=MTLBlendFactorOne;
        color.destinationRGBBlendFactor=color.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    }
    NSError *error=nil;
    if (_volumes) {
        d.stencilAttachmentPixelFormat=MTLPixelFormatStencil8;
        d.colorAttachments[1]=color;
    }
    RCProgram *program=[RCProgram new];
    program->pipeline=[_device newRenderPipelineStateWithDescriptor:d error:&error];
    MaterialCheck(program->pipeline!=nil,error.localizedDescription ?: @"Missing color pipeline");
    if (f.cutout!=UINT16_MAX) {
        for (unsigned i=0;i<_count.programs;i++) if (_pipelines[i] && _programs[i].functions.cutout==f.cutout) {
            program->cutout=_pipelines[i]->cutout;
            return program;
        }
        MTLRenderPipelineDescriptor *shadow=[MTLRenderPipelineDescriptor new];
        shadow.vertexFunction=[_library newFunctionWithName:@"cutoutVertex"];
        shadow.fragmentFunction=[_library newFunctionWithName:[NSString stringWithFormat:@"cutoutPixel%u",f.cutout]];
        shadow.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
        program->cutout=[_device newRenderPipelineStateWithDescriptor:shadow error:&error];
        MaterialCheck(program->cutout!=nil,error.localizedDescription ?: @"Missing cutout pipeline");
    }
    return program;
}

// MARK: - Per-frame demand
- (RCPMaterial)material:(uint32_t)materialID {
    return _materials[materialID]; // All part IDs are checked by BindLayout before submission.
}

- (BOOL)hasDisplacement {
    for (NSUInteger i=0;i<_count.materials;i++)
        if (_materials[i].flags&RCPDisplaced) return YES;
    return NO;
}

- (simd_float2)uvPerTexel:(uint32_t)materialID {
    MaterialCheck(materialID<_count.materials,@"Invalid material ID");
    return _demand[materialID].step;
}

- (void)request:(uint32_t)materialID texelPixels:(float)pixels {
    _demand[materialID].pixels=fmaxf(pixels,_demand[materialID].pixels);
}

enum { KeepFrames=3 };

// The projected footprint still changes behind a building. Advance the
// hysteresis without uploading an invisible page. On re-entry this yields
// exactly the level that the same unoccluded camera route would request.
static uint8_t RequestedMip(RCMipDemand *mip,uint8_t limit) {
    float pixels=mip->pixels;
    unsigned base=0;
    while (pixels>0 && pixels<=.25f && base<limit) { pixels*=2; base++; }
    if (mip->history && base>mip->base && ++mip->coarserFrames<=KeepFrames)
        base=mip->base;
    else mip->coarserFrames=0;
    mip->history=KeepFrames+2;
    return mip->base=(uint8_t)base;
}

- (RCBindings)bindings:(uint32_t)materialID shadow:(BOOL)shadow {
    RCPMaterial m=_materials[materialID];
    RCMipDemand *mip=_demand+materialID;
    const uint16_t *maps=_maps+m.firstMap;
    unsigned required=shadow ? 1 : m.mapCount;
    if (mip->bound<required) {
        if (!_pipelines[m.pipeline]) _pipelines[m.pipeline]=[self newProgram:_programs[m.pipeline]];
        if (!_samplers[m.sampler]) _samplers[m.sampler]=[self newSampler:_sampling[m.sampler]];
        if (m.mipLimit) {
            uint8_t level=RequestedMip(mip,m.mipLimit);
            uint16_t map=maps[0];
            if (_textures[map] && _textures[map].mipmapLevelCount!=_records[map].mips-level)
                _textures[map]=nil; // Only exclusive diffuse maps can stream.
        }
        for (unsigned j=mip->bound;j<required;j++) {
            uint16_t map=maps[j];
            if (!_textures[map]) _textures[map]=[self upload:map base:j ? 0 : mip->base];
            if (_life[map]!=UINT8_MAX) _life[map]=KeepFrames+2;
        }
        mip->bound=(uint8_t)required;
    }
    RCProgram *program=_pipelines[m.pipeline];
    return (RCBindings){program->pipeline,program->cutout,_samplers[m.sampler],maps,_textures};
}

- (void)endFrame {
    for (unsigned i=0;i<_count.materials;i++) {
        RCMipDemand *mip=_demand+i;
        if (!mip->bound && mip->pixels>0 && _materials[i].mipLimit)
            RequestedMip(mip,_materials[i].mipLimit);
        if (mip->history) mip->history--;
        mip->bound=0;
        mip->pixels=0;
    }
    // Count the binding frame and the grace interval for each shared map.
    for (unsigned i=0;i<_count.textures;i++)
        if (_life[i] && _life[i]!=UINT8_MAX && !--_life[i]) _textures[i]=nil;
}

// MARK: - Read-only diagnostics
- (NSDictionary *)textureAudit:(NSIndexSet *)color shadows:(NSIndexSet *)shadows sky:(uint32_t)sky {
    NSMutableDictionary *resident=[NSMutableDictionary dictionary],*bases=[NSMutableDictionary dictionary];
    NSMutableSet *bound=[NSMutableSet setWithObject:@(sky)],*casters=[NSMutableSet set];
    [color enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop) {
        RCPMaterial m=self->_materials[i];
        for (unsigned j=0;j<m.mapCount;j++) [bound addObject:@(self->_maps[m.firstMap+j])];
    }];
    [shadows enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop) {
        RCPMaterial m=self->_materials[i];
        if (m.flags&RCPCutout) [casters addObject:@(self->_maps[m.firstMap])];
    }];
    for (unsigned i=0;i<_count.textures;i++) {
        id<MTLTexture> texture=_textures[i];
        if (!texture) continue;
        NSString *key=@(i).stringValue;
        resident[key]=@(texture.allocatedSize);
        NSUInteger base=_records[i].mips-texture.mipmapLevelCount;
        if (base) bases[key]=@(base);
    }
    return @{@"resident":resident,@"baseMips":bases,@"uploadedTotalBytes":@(_uploadedBytes),
             @"textureUploadCount":@(_uploadCount),@"color":[bound.allObjects sortedArrayUsingSelector:@selector(compare:)],
             @"cutout":[casters.allObjects sortedArrayUsingSelector:@selector(compare:)]};
}

- (void)collectMemory:(RCPStats *)stats {
    stats->uniforms=_uniforms.allocatedSize;
    for (unsigned i=0;i<_count.programs;i++) stats->programs+=_pipelines[i]!=nil;
    for (unsigned i=0;i<_count.textures;i++) stats->textureCount+=_textures[i]!=nil;
}

- (uint64_t)textureBytes {
    uint64_t bytes=0;
    for (unsigned i=0;i<_count.textures;i++) bytes+=_textures[i].allocatedSize;
    return bytes;
}
@end
#endif
