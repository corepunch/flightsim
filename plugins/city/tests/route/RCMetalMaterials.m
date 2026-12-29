#import "Route.h"

#ifdef RC_DIRECT
@interface RCMetalMaterials ()
@property(nonatomic, strong) id<MTLDevice> device;
@property(nonatomic, strong) NSString *directory, *base;
@property(nonatomic, strong) NSData *blob;
@property(nonatomic, strong) NSArray<NSDictionary *> *materials, *textureRecords;
@property(nonatomic, strong) NSMapTable<NSNumber *, id<MTLTexture>> *resident;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id<MTLSamplerState>> *samplers;
@property(nonatomic, strong) NSMutableDictionary<NSArray *, RCProgram *> *programs;
@end

static simd_float4 RCReadVector(NSArray *values) {
    return (simd_float4){[values[0] floatValue], [values[1] floatValue],
                         [values[2] floatValue], [values[3] floatValue]};
}

static MTLSamplerAddressMode RCAddress(NSUInteger wrap) {
    switch (wrap) {
        case 2: return MTLSamplerAddressModeRepeat;
        case 4: return MTLSamplerAddressModeMirrorRepeat;
        case 3: return MTLSamplerAddressModeClampToZero;
        default: return MTLSamplerAddressModeClampToEdge;
    }
}

// Only independent, implicitly sampled diffuse maps may drop fine mips.
// Keep other maps, alpha-tested casters and shared recipes at full size.
typedef struct {
    simd_float2 step;
    float pixels;
    uint8_t limit,base,coarserFrames,life;
} RCMipDemand;

@implementation RCMetalMaterials {
    RCMipDemand *_demand;
    RCSurface *__strong *_surfaces;
    RCDrawState *_states;
    uint64_t _uploadedBytes,_uploadCount;
}

- (void)dealloc {
    if (_surfaces)
        for (NSUInteger i=0;i<_materials.count;i++) _surfaces[i]=nil;
    free(_surfaces);
    free(_states);
    free(_demand);
}

- (instancetype)initWithDevice:(id<MTLDevice>)device
                         queue:(id<MTLCommandQueue> __unused)queue
                     directory:(NSString *)directory {
    if (!(self = [super init])) return nil;
    _device = device;
    _directory = [directory copy];
    _resident = [NSMapTable strongToWeakObjectsMapTable];
    _samplers = [NSMutableDictionary dictionary];
    _programs = [NSMutableDictionary dictionary];

    NSError *error = nil;
    NSString *manifestPath = [directory stringByAppendingPathComponent:@"materials.plist"];
    NSData *plist = [NSData dataWithContentsOfFile:manifestPath];
    NSDictionary *manifest = plist ?
        [NSPropertyListSerialization propertyListWithData:plist
                                                  options:NSPropertyListImmutable
                                                   format:NULL
                                                    error:&error] : nil;
    if (![manifest isKindOfClass:NSDictionary.class] ||
        [manifest[@"version"] unsignedIntValue] != 1) {
        [NSException raise:@"CityMaterial" format:@"Invalid material pack: %@", error.localizedDescription];
    }
    _materials = manifest[@"materials"];
    _states=calloc(_materials.count,sizeof(*_states));
    _surfaces=(RCSurface *__strong *)calloc(_materials.count,sizeof(*_surfaces));
    _demand=calloc(_materials.count,sizeof(*_demand));
    if (!_states || !_surfaces || !_demand)
        [NSException raise:@"CityMaterial" format:@"Cannot allocate material table"];
    _textureRecords = manifest[@"textures"];
    NSCountedSet *refs=[NSCountedSet set];
    for (NSDictionary *r in _materials) [refs addObjectsFromArray:r[@"maps"]];
    for (NSUInteger i=0;i<_materials.count;i++) {
        NSDictionary *r=_materials[i];
        MTLCullMode cull=[r[@"doubleSided"] boolValue] ? MTLCullModeNone :
            [r[@"cullFront"] boolValue] ? MTLCullModeFront : MTLCullModeBack;
        _states[i]=(RCDrawState){(uint8_t)cull,[r[@"blend"] boolValue],[r[@"alphaTest"] boolValue]};
        NSNumber *map=r[@"maps"][0];
        if ([refs countForObject:map]!=1 || ![r[@"mip"] boolValue] || _states[i].alphaTest) continue;
        // The coverage bound assumes unmodified positions and UVs, and
        // only the implicit albedo sample in City.metal. Unknown uses opt out.
        NSDictionary *stages=r[@"stages"];
        NSString *geometry=[stages[@"geometry"] stringByReplacingOccurrencesOfString:@"_geometry.color" withString:@""];
        if ([geometry containsString:@"_geometry"] || [stages[@"surface"] containsString:@"albedo"] ||
            [stages[@"fragment"] containsString:@"albedo"] || [stages[@"lighting"] containsString:@"albedo"]) continue;
        NSDictionary *t=_textureRecords[map.unsignedIntegerValue];
        if ([t[@"type"] intValue]!=MTLTextureType2D || [t[@"mips"] intValue]<2) continue;
        uint32_t w=[t[@"width"] unsignedIntValue],h=[t[@"height"] unsignedIntValue];
        simd_float4 u=RCReadVector(r[@"uv0"]),v=RCReadVector(r[@"uv1"]);
        if (!w || !h || !u.x || !v.y || u.y || v.x) continue;
        // Exact halving keeps normalized texture coordinates and derivatives
        // aligned even for non-square or non-power-of-two photographs.
        _demand[i].limit=MIN(__builtin_ctz(w|h),[t[@"mips"] intValue]-1);
        if (_demand[i].limit)
            _demand[i].step=(simd_float2){1.f/(w*fabsf(u.x)),1.f/(h*fabsf(v.y))};
    }
    NSString *blobPath = [directory stringByAppendingPathComponent:@"textures.bin"];
    _blob = [NSData dataWithContentsOfFile:blobPath options:NSDataReadingMappedAlways error:&error];
    if (!_blob) [NSException raise:@"CityMaterial" format:@"Missing texture payload: %@", error.localizedDescription];

    _base = [NSString stringWithContentsOfFile:@"plugins/city/tests/route/City.metal"
                                      encoding:NSUTF8StringEncoding error:&error];
    if (!_base.length) [NSException raise:@"CityMaterial" format:@"Missing direct city shader: %@", error.localizedDescription];
    NSString *packed = [NSString stringWithContentsOfFile:@"plugins/city/tests/route/Packed.metal"
                                                  encoding:NSUTF8StringEncoding error:&error];
    if (!packed.length) [NSException raise:@"CityMaterial" format:@"Missing packed geometry shader: %@", error.localizedDescription];
    _base = [packed stringByAppendingString:_base];
    return self;
}

- (id<MTLTexture>)texture:(uint32_t)textureID {
    return [self texture:textureID baseMip:0];
}

- (id<MTLTexture>)texture:(uint32_t)textureID baseMip:(NSUInteger)base {
    if (textureID == UINT32_MAX || textureID >= _textureRecords.count) return nil;
    NSNumber *key = @(textureID);
    id<MTLTexture> resident = [_resident objectForKey:key];
    NSDictionary *record = _textureRecords[textureID];
    if (resident && resident.mipmapLevelCount+base==[record[@"mips"] unsignedIntegerValue]) return resident;
    MTLTextureType type = [record[@"type"] unsignedIntegerValue];
    MTLPixelFormat format = [record[@"format"] unsignedIntegerValue];
    NSUInteger width = [record[@"width"] unsignedIntegerValue];
    NSUInteger height = [record[@"height"] unsignedIntegerValue];
    NSUInteger depth = [record[@"depth"] unsignedIntegerValue];
    NSUInteger arrayLength = [record[@"arrayLength"] unsignedIntegerValue];
    NSUInteger mipCount = [record[@"mips"] unsignedIntegerValue];
    if (base>=mipCount || (base && (type!=MTLTextureType2D || !(width>>base) || !(height>>base))))
        [NSException raise:@"CityMaterial" format:@"Invalid first mip for texture %u",textureID];
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor new];
    descriptor.textureType = type;
    descriptor.pixelFormat = format;
    descriptor.width = width >> base;
    descriptor.height = height >> base;
    descriptor.depth = depth;
    descriptor.arrayLength = arrayLength;
    descriptor.mipmapLevelCount = mipCount-base;
    descriptor.usage = MTLTextureUsageShaderRead;
    descriptor.storageMode = MTLStorageModeShared;
    id<MTLTexture> texture = [_device newTextureWithDescriptor:descriptor];
    if (!texture) [NSException raise:@"CityMaterial" format:@"Could not allocate texture %u", textureID];

    uint64_t fileOffset = [record[@"offset"] unsignedLongLongValue];
    uint64_t fileLength = [record[@"length"] unsignedLongLongValue];
    if (fileOffset > _blob.length || fileLength > _blob.length - fileOffset) {
        [NSException raise:@"CityMaterial" format:@"Texture %u is outside the payload", textureID];
    }
    const uint8_t *source = (const uint8_t *)_blob.bytes + fileOffset;
    NSUInteger sourceOffset = 0, skipped = 0;
    NSUInteger block = MAX((NSUInteger)1, [record[@"block"] unsignedIntegerValue]);
    NSUInteger bytesPerBlock = MAX((NSUInteger)1, [record[@"bytes"] unsignedIntegerValue]);
    NSUInteger sliceCount = type == MTLTextureType3D ? 1 :
        (type == MTLTextureTypeCube ? 6 : (type == MTLTextureTypeCubeArray ? arrayLength * 6 : arrayLength));

    for (NSUInteger mip = 0; mip < mipCount; mip++) {
        NSUInteger mipWidth = MAX((NSUInteger)1, width >> mip);
        NSUInteger mipHeight = MAX((NSUInteger)1, height >> mip);
        NSUInteger mipDepth = MAX((NSUInteger)1, depth >> mip);
        NSUInteger rowBytes = ((mipWidth + block - 1) / block) * bytesPerBlock;
        NSUInteger imageBytes = rowBytes * ((mipHeight + block - 1) / block);
        NSUInteger images = type == MTLTextureType3D ? mipDepth : 1;
        MTLRegion region = MTLRegionMake3D(0, 0, 0, mipWidth, mipHeight, images);
        NSUInteger payloadBytes = imageBytes * images;
        for (NSUInteger slice=0;slice<sliceCount;slice++) {
            if (sourceOffset>fileLength || payloadBytes>fileLength-sourceOffset)
                [NSException raise:@"CityMaterial" format:@"Texture %u has a truncated mip or slice",textureID];
            if (mip<base) skipped+=payloadBytes;
            else [texture replaceRegion:region mipmapLevel:mip-base slice:slice withBytes:source+sourceOffset
                            bytesPerRow:rowBytes bytesPerImage:imageBytes];
            sourceOffset+=payloadBytes;
        }
    }
    if (sourceOffset != fileLength) {
        [NSException raise:@"CityMaterial" format:@"Texture %u payload length mismatch", textureID];
    }
    _uploadedBytes+=fileLength-skipped;
    _uploadCount++;
    [_resident setObject:texture forKey:key];
    return texture;
}

// The depth-only path needs winding and cutout state, never the wall
// photographs or their other maps. Resolve GPU bindings on the first read.
- (RCDrawState)state:(uint32_t)materialID {
    if (materialID>=_materials.count)
        [NSException raise:@"CityMaterial" format:@"Invalid material ID %u",materialID];
    return _states[materialID];
}

- (simd_float2)uvPerTexel:(uint32_t)materialID {
    if (materialID>=_materials.count)
        [NSException raise:@"CityMaterial" format:@"Invalid material ID %u",materialID];
    return _demand[materialID].step;
}

- (void)request:(uint32_t)materialID texelPixels:(float)pixels {
    _demand[materialID].pixels=fmaxf(pixels,_demand[materialID].pixels);
}

// Do not re-upload a page when the camera briefly crosses a visibility
// or mip threshold. Finer requests always take effect on this frame.
// End-of-frame aging includes the binding frame. Zero means evicted.
enum { KeepFrames=3, BoundThisFrame=KeepFrames+2 };

- (RCSurface *)surface:(uint32_t)materialID {
    RCMipDemand *mip=_demand+materialID;
    if (mip->life==BoundThisFrame) return _surfaces[materialID];
    mip->life=BoundThisFrame;
    RCSurface *surface=_surfaces[materialID];
    if (mip->limit) {
        // Leave at least one full mip of slack for filtering at a transition.
        unsigned base=0;
        float pixels=mip->pixels;
        while (pixels>0 && pixels<=.25f && base<mip->limit) { pixels*=2; base++; }
        if (surface && surface->maps && base>mip->base && ++mip->coarserFrames<=KeepFrames)
            return surface;
        mip->coarserFrames=0;
        if (base!=mip->base) {
            if (surface) surface->maps=nil;
            mip->base=base;
        }
    }
    if (surface && surface->maps) return surface;
    NSDictionary *recipe=_materials[materialID];
    if (!surface) {
        surface=[self prepare:recipe material:materialID];
        _surfaces[materialID]=surface;
    }
    NSMutableArray *maps = [NSMutableArray arrayWithCapacity:[recipe[@"maps"] count]];
    for (NSNumber *textureID in recipe[@"maps"]) {
        id<MTLTexture> map = [self texture:textureID.unsignedIntValue baseMip:maps.count ? 0 : mip->base];
        if (!map) [NSException raise:@"CityMaterial" format:@"Missing texture %@", textureID];
        [maps addObject:map];
    }
    surface->maps = maps;
    return surface;
}

- (RCSurface *)prepare:(NSDictionary *)recipe material:(uint32_t)materialID {
    NSDictionary *stages = recipe[@"stages"];
    NSNumber *blend = recipe[@"blend"];
    NSArray *programKey = @[stages, blend];
    RCProgram *program = _programs[programKey];
    if (!program) {
        program = [RCShader compileDevice:_device base:_base modifiers:stages blend:blend.boolValue
                                    label:[NSString stringWithFormat:@"City material %u", materialID]
                                   direct:YES];
        _programs[programKey] = program;
    }

    RCSurface *surface = [RCSurface new];
    surface->pipeline = program->pipeline;
    surface->cutout = program->cutout;
    surface->blend = blend.boolValue;
    surface->uniforms.tint = RCReadVector(recipe[@"tint"]);
    surface->uniforms.ambient = RCReadVector(recipe[@"ambient"]);
    surface->uniforms.multiply = RCReadVector(recipe[@"multiply"]);
    surface->uniforms.emission = RCReadVector(recipe[@"emission"]);
    surface->uniforms.uv0 = RCReadVector(recipe[@"uv0"]);
    surface->uniforms.uv1 = RCReadVector(recipe[@"uv1"]);
    surface->uniforms.params = RCReadVector(recipe[@"params"]);
    NSArray *args = recipe[@"args"];
    for (NSUInteger i = 0; i < MIN(args.count, 12); i++) {
        surface->uniforms.args[i] = RCReadVector(args[i]);
    }

    NSString *samplerKey = [NSString stringWithFormat:@"%@|%@|%@|%@", recipe[@"wrapS"], recipe[@"wrapT"],
                            recipe[@"mip"], recipe[@"anisotropy"]];
    id<MTLSamplerState> sampler = _samplers[samplerKey];
    if (!sampler) {
        MTLSamplerDescriptor *descriptor = [MTLSamplerDescriptor new];
        descriptor.sAddressMode = RCAddress([recipe[@"wrapS"] unsignedIntegerValue]);
        descriptor.tAddressMode = RCAddress([recipe[@"wrapT"] unsignedIntegerValue]);
        descriptor.minFilter = descriptor.magFilter = MTLSamplerMinMagFilterLinear;
        if ([recipe[@"mip"] unsignedIntegerValue]) descriptor.mipFilter = MTLSamplerMipFilterLinear;
        descriptor.maxAnisotropy = MIN(16, MAX(1, [recipe[@"anisotropy"] unsignedIntegerValue]));
        sampler = [_device newSamplerStateWithDescriptor:descriptor];
        _samplers[samplerKey] = sampler;
    }
    surface->sampler = sampler;
    surface->writesDepth = [recipe[@"writesDepth"] boolValue];
    return surface;
}

// Retain small immutable uniforms and pipeline state across evictions.
- (void)endFrame {
    for (NSUInteger i=0;i<_materials.count;i++) {
        RCMipDemand *mip=_demand+i;
        if (mip->life && !--mip->life) _surfaces[i]->maps=nil;
        mip->pixels=0;
    }
}

- (NSDictionary *)textureAudit:(NSIndexSet *)color shadows:(NSIndexSet *)shadows sky:(uint32_t)sky {
    NSMutableDictionary *resident=[NSMutableDictionary dictionary],*bases=[NSMutableDictionary dictionary];
    NSMutableSet *bound=[NSMutableSet setWithObject:@(sky)],*casters=[NSMutableSet set];
    [color enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop) {
        [bound addObjectsFromArray:self->_materials[i][@"maps"]];
    }];
    [shadows enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop) {
        NSDictionary *recipe=self->_materials[i];
        if ([recipe[@"alphaTest"] boolValue]) [casters addObject:recipe[@"maps"][0]];
    }];
    for (NSNumber *key in _resident.keyEnumerator) {
        id<MTLTexture> texture=[_resident objectForKey:key];
        if (!texture) continue;
        resident[key.stringValue]=@(texture.allocatedSize);
        NSUInteger base=[_textureRecords[key.unsignedIntegerValue][@"mips"] unsignedIntegerValue]-texture.mipmapLevelCount;
        if (base) bases[key.stringValue]=@(base);
    }
    return @{@"resident":resident,@"baseMips":bases,@"uploadedTotalBytes":@(_uploadedBytes),
             @"textureUploadCount":@(_uploadCount),@"color":[bound.allObjects sortedArrayUsingSelector:@selector(compare:)],
             @"cutout":[casters.allObjects sortedArrayUsingSelector:@selector(compare:)]};
}

- (uint64_t)textureBytes {
    uint64_t bytes = 0;
    for (id<MTLTexture> texture in _resident.objectEnumerator) bytes += texture.allocatedSize;
    return bytes;
}
@end
#endif
