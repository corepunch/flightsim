#import "Route.h"

#ifdef RC_DIRECT
@interface RCMetalMaterials ()
@property(nonatomic, strong) id<MTLDevice> device;
@property(nonatomic, strong) NSString *directory, *base;
@property(nonatomic, strong) NSData *blob;
@property(nonatomic, strong) NSArray<NSDictionary *> *materials, *textureRecords;
@property(nonatomic, strong) NSMapTable<NSNumber *, id<MTLTexture>> *resident;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, RCSurface *> *surfaceCache, *previous;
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

@implementation RCMetalMaterials
- (instancetype)initWithDevice:(id<MTLDevice>)device
                         queue:(id<MTLCommandQueue> __unused)queue
                     directory:(NSString *)directory {
    if (!(self = [super init])) return nil;
    _device = device;
    _directory = [directory copy];
    _resident = [NSMapTable strongToWeakObjectsMapTable];
    _surfaceCache = [NSMutableDictionary dictionary];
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
    _textureRecords = manifest[@"textures"];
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
    if (textureID == UINT32_MAX || textureID >= _textureRecords.count) return nil;
    NSNumber *key = @(textureID);
    id<MTLTexture> resident = [_resident objectForKey:key];
    if (resident) return resident;

    NSDictionary *record = _textureRecords[textureID];
    MTLTextureType type = [record[@"type"] unsignedIntegerValue];
    MTLPixelFormat format = [record[@"format"] unsignedIntegerValue];
    NSUInteger width = [record[@"width"] unsignedIntegerValue];
    NSUInteger height = [record[@"height"] unsignedIntegerValue];
    NSUInteger depth = [record[@"depth"] unsignedIntegerValue];
    NSUInteger arrayLength = [record[@"arrayLength"] unsignedIntegerValue];
    NSUInteger mipCount = [record[@"mips"] unsignedIntegerValue];
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor new];
    descriptor.textureType = type;
    descriptor.pixelFormat = format;
    descriptor.width = width;
    descriptor.height = height;
    descriptor.depth = depth;
    descriptor.arrayLength = arrayLength;
    descriptor.mipmapLevelCount = mipCount;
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
    NSUInteger sourceOffset = 0;
    NSUInteger block = MAX((NSUInteger)1, [record[@"block"] unsignedIntegerValue]);
    NSUInteger bytesPerBlock = MAX((NSUInteger)1, [record[@"bytes"] unsignedIntegerValue]);
    NSUInteger blockHeight = (format == MTLPixelFormatBC1_RGBA || format == MTLPixelFormatBC1_RGBA_sRGB) ? 4 : block;
    NSUInteger sliceCount = type == MTLTextureType3D ? 1 :
        (type == MTLTextureTypeCube ? 6 : (type == MTLTextureTypeCubeArray ? arrayLength * 6 : arrayLength));

    for (NSUInteger mip = 0; mip < mipCount; mip++) {
        NSUInteger mipWidth = MAX((NSUInteger)1, width >> mip);
        NSUInteger mipHeight = MAX((NSUInteger)1, height >> mip);
        NSUInteger mipDepth = MAX((NSUInteger)1, depth >> mip);
        NSUInteger rowBytes = ((mipWidth + block - 1) / block) * bytesPerBlock;
        NSUInteger imageBytes = rowBytes * ((mipHeight + blockHeight - 1) / blockHeight);
        NSUInteger images = type == MTLTextureType3D ? mipDepth : 1;
        MTLRegion region = MTLRegionMake3D(0, 0, 0, mipWidth, mipHeight, images);
        NSUInteger payloadBytes = imageBytes * images;
        if (sourceOffset > fileLength || payloadBytes > fileLength - sourceOffset) {
            [NSException raise:@"CityMaterial" format:@"Texture %u has a truncated mip or slice", textureID];
        }
        [texture replaceRegion:region mipmapLevel:mip slice:0 withBytes:source + sourceOffset
                  bytesPerRow:rowBytes bytesPerImage:imageBytes];
        sourceOffset += payloadBytes;
        if (type != MTLTextureType3D) {
            for (NSUInteger slice = 1; slice < sliceCount; slice++) {
                if (sourceOffset > fileLength || imageBytes > fileLength - sourceOffset) {
                    [NSException raise:@"CityMaterial" format:@"Texture %u has a truncated slice", textureID];
                }
                [texture replaceRegion:region mipmapLevel:mip slice:slice withBytes:source + sourceOffset
                          bytesPerRow:rowBytes bytesPerImage:imageBytes];
                sourceOffset += imageBytes;
            }
        }
    }
    if (sourceOffset != fileLength) {
        [NSException raise:@"CityMaterial" format:@"Texture %u payload length mismatch", textureID];
    }
    [_resident setObject:texture forKey:key];
    return texture;
}

- (RCSurface *)surface:(uint32_t)materialID {
    if (materialID >= _materials.count) {
        [NSException raise:@"CityMaterial" format:@"Invalid material ID %u", materialID];
    }
    RCSurface *cached = _surfaceCache[@(materialID)];
    if (cached) return cached;
    if (_previous && (cached = _previous[@(materialID)])) {
        _surfaceCache[@(materialID)] = cached;
        return cached;
    }

    NSDictionary *recipe = _materials[materialID];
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

    NSMutableArray *maps = [NSMutableArray arrayWithCapacity:[recipe[@"maps"] count]];
    for (NSNumber *textureID in recipe[@"maps"]) {
        id<MTLTexture> map = [self texture:textureID.unsignedIntValue];
        if (!map) [NSException raise:@"CityMaterial" format:@"Missing texture %@", textureID];
        [maps addObject:map];
    }
    surface->maps = maps;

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
    surface->doubleSided = [recipe[@"doubleSided"] boolValue];
    surface->cullFront = [recipe[@"cullFront"] boolValue];
    surface->writesDepth = [recipe[@"writesDepth"] boolValue];
    surface->alphaTest = [recipe[@"alphaTest"] boolValue];
    _surfaceCache[@(materialID)] = surface;
    return surface;
}

// Keep materials across camera turns. At cell boundaries move only those
// used by the new view and its shadow pass. Shared textures stay alive as
// long as at least one resident material or the sky references them.
- (void)beginCellChange {
    _previous = _surfaceCache;
    _surfaceCache = [NSMutableDictionary dictionary];
}

- (void)endCellChange {
    _previous = nil;
}

- (uint64_t)textureBytes {
    uint64_t bytes = 0;
    for (id<MTLTexture> texture in _resident.objectEnumerator) bytes += texture.allocatedSize;
    return bytes;
}
@end
#endif
