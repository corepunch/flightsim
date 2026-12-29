#import "Route.h"
#import <CommonCrypto/CommonDigest.h>

#ifndef RC_DIRECT
static NSArray *RCVector(simd_float4 v) { return @[@(v.x),@(v.y),@(v.z),@(v.w)]; }
static simd_float4 RCArgument(id value) {
    if ([value isKindOfClass:NSNumber.class]) return (simd_float4){[value floatValue],0,0,0};
    if ([value isKindOfClass:NSValue.class]) {
        const char *t=[value objCType];
        if (!strcmp(t,@encode(SCNVector3))) { SCNVector3 v=[value SCNVector3Value]; return (simd_float4){v.x,v.y,v.z,0}; }
        if (!strcmp(t,@encode(SCNVector4)) || !strcmp(t,@encode(NSRect))) { SCNVector4 v=[value SCNVector4Value]; return (simd_float4){v.x,v.y,v.z,v.w}; }
    }
    [NSException raise:@"CityMaterial" format:@"Unsupported material argument %@",value];
    return (simd_float4){0};
}
static NSString *Digest(NSData *data) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
    char hex[2*CC_SHA256_DIGEST_LENGTH+1];
    for (NSUInteger i=0;i<sizeof(hash);i++) snprintf(hex+2*i,3,"%02x",hash[i]);
    return @(hex);
}

@interface RCCookMaterials ()
@property(nonatomic,strong) id<MTLDevice> device;
@property(nonatomic,strong) RCTextures *textures;
@property(nonatomic,strong) id<MTLCommandQueue> queue;
@property(nonatomic,strong) NSMapTable *materialIDs;
@property(nonatomic,strong) NSMutableDictionary *recipes;
@property(nonatomic,strong) NSString *directory;
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *materials,*textureRecords;
@property(nonatomic,strong) NSMutableData *blob;
@property(nonatomic,strong) NSMapTable *objectIDs;
@property(nonatomic,strong) NSMutableDictionary *contentIDs;
@property(nonatomic,strong) NSMutableArray *sources;
@end
@implementation RCCookMaterials
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue directory:(NSString *)directory {
    if (!(self=[super init])) return nil; _device=device; _queue=queue;
    _materialIDs=[NSMapTable weakToStrongObjectsMapTable];
    _recipes=[NSMutableDictionary dictionary];
    _sources=[NSMutableArray array];
    _directory=[directory copy];
    _textures=[[RCTextures alloc] initWithDevice:device queue:queue]; _materials=[NSMutableArray array]; _textureRecords=[NSMutableArray array]; _blob=[NSMutableData data];
    _objectIDs=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory]; _contentIDs=[NSMutableDictionary dictionary];
    return self;
}
- (uint32_t)indexForTexture:(id)contents {
    if (!contents) [NSException raise:@"CityMaterial" format:@"Missing texture source"];
    NSNumber *known=[_objectIDs objectForKey:contents];
    if (known) return known.unsignedIntValue;
    id<MTLTexture> tex=[_textures texture:contents];
    if (!tex) [NSException raise:@"CityMaterial" format:@"Cannot cook texture %@",contents];
    id<MTLCommandBuffer> barrier=[_queue commandBuffer];
    [barrier commit];
    [barrier waitUntilCompleted];
    NSUInteger width=tex.width,height=tex.height,depth=tex.depth;
    NSUInteger slices=tex.textureType==MTLTextureTypeCube ? 6 : tex.arrayLength;
    NSMutableData *payload=[NSMutableData data];
    MTLPixelFormat f=tex.pixelFormat;
    NSUInteger block=1,bytes=4;
    switch (f) {
        case MTLPixelFormatBC1_RGBA: case MTLPixelFormatBC1_RGBA_sRGB: block=4;bytes=8;break;
        case MTLPixelFormatBC7_RGBAUnorm: case MTLPixelFormatBC7_RGBAUnorm_sRGB: block=4;bytes=16;break;
        case MTLPixelFormatR8Unorm: bytes=1;break;
        case MTLPixelFormatRG8Unorm: case MTLPixelFormatR16Float: bytes=2;break;
        case MTLPixelFormatRGBA16Float: bytes=8;break;
        case MTLPixelFormatRGBA32Float: bytes=16;break;
        case MTLPixelFormatRGB9E5Float: case MTLPixelFormatR32Float:
        case MTLPixelFormatBGRA8Unorm: case MTLPixelFormatBGRA8Unorm_sRGB:
        case MTLPixelFormatRGBA8Unorm: case MTLPixelFormatRGBA8Unorm_sRGB: break;
        default:[NSException raise:@"CityMaterial" format:@"Unsupported pixel format %lu",f];
    }
    for (NSUInteger mip=0;mip<tex.mipmapLevelCount;mip++) {
        NSUInteger w=MAX(1,width>>mip),h=MAX(1,height>>mip),d=MAX(1,depth>>mip);
        NSUInteger row=((w+block-1)/block)*bytes,image=row*((h+block-1)/block);
        for (NSUInteger slice=0;slice<slices;slice++) {
            NSUInteger start=payload.length;
            [payload increaseLengthBy:image*d];
            uint8_t *dst=(uint8_t *)payload.mutableBytes+start;
            if (tex.storageMode==MTLStorageModePrivate) {
                NSUInteger pitch=(row+255)&~255ul;
                NSUInteger plane=pitch*((h+block-1)/block);
                id<MTLBuffer> staging=[_device newBufferWithLength:plane*d options:MTLResourceStorageModeShared];
                id<MTLCommandBuffer> cmd=[_queue commandBuffer];
                id<MTLBlitCommandEncoder> blit=[cmd blitCommandEncoder];
                [blit copyFromTexture:tex sourceSlice:slice sourceLevel:mip sourceOrigin:MTLOriginMake(0,0,0)
                            sourceSize:MTLSizeMake(w,h,d) toBuffer:staging destinationOffset:0
               destinationBytesPerRow:pitch destinationBytesPerImage:plane];
                [blit endEncoding]; [cmd commit]; [cmd waitUntilCompleted];
                if (cmd.error) [NSException raise:@"CityMaterial" format:@"%@",cmd.error];
                for (NSUInteger y=0;y<image*d/row;y++) memcpy(dst+y*row,(uint8_t *)staging.contents+y*pitch,row);
            } else {
                [tex getBytes:dst bytesPerRow:row bytesPerImage:image
                   fromRegion:MTLRegionMake3D(0,0,0,w,h,d) mipmapLevel:mip slice:slice];
            }
        }
    }
    NSString *digest=Digest(payload);
    // Metal supplies zero blue and opaque alpha for RG. Inspect every mip
    // before dropping either channel, keeping the sampler's sRGB conversion.
    if (f==MTLPixelFormatRGBA8Unorm_sRGB || f==MTLPixelFormatRGBA8Unorm) {
        uint8_t *p=payload.mutableBytes;
        NSUInteger pixels=payload.length/4,i=0;
        while (i<pixels && p[4*i+2]==0 && p[4*i+3]==255) i++;
        if (i==pixels && [_device supportsFamily:MTLGPUFamilyApple1]) {
            for (i=0;i<pixels;i++) { p[2*i]=p[4*i]; p[2*i+1]=p[4*i+1]; }
            payload.length=pixels*2;
            f=f==MTLPixelFormatRGBA8Unorm_sRGB ? MTLPixelFormatRG8Unorm_sRGB : MTLPixelFormatRG8Unorm;
            bytes=2;
        }
    }
    NSArray *key=@[@(tex.textureType),@(f),@(width),@(height),@(depth),@(tex.arrayLength),
                   @(tex.mipmapLevelCount),f==tex.pixelFormat ? digest : Digest(payload)];
    NSNumber *same=_contentIDs[key];
    if (same) { [_objectIDs setObject:same forKey:contents]; return same.unsignedIntValue; }
    uint32_t ident=(uint32_t)_textureRecords.count;
    NSDictionary *rec=@{@"type":@(tex.textureType),@"format":@(f),@"width":@(width),@"height":@(height),
        @"depth":@(depth),@"arrayLength":@(tex.arrayLength),@"mips":@(tex.mipmapLevelCount),
        @"offset":@(_blob.length),@"length":@(payload.length),@"block":@(block),@"bytes":@(bytes)};
    [_blob appendData:payload];
    [_textureRecords addObject:rec];
    [_sources addObject:@{@"labels":[NSMutableArray array],@"roles":[NSMutableArray array],
                          @"original":digest}];
    _contentIDs[key]=@(ident);
    [_objectIDs setObject:@(ident) forKey:contents];
    return ident;
}
// Save provenance next to the pack for audits. The runtime never reads it.
- (void)labelTexture:(uint32_t)index source:(NSString *)source {
    if (!source.length) return;
    if (source.isAbsolutePath) source=source.lastPathComponent;
    NSMutableArray *labels=_sources[index][@"labels"];
    if (![labels containsObject:source]) [labels addObject:source];
}

- (void)labelMaterial:(uint32_t)material source:(NSString *)source {
    [self labelTexture:[_materials[material][@"maps"][0] unsignedIntValue] source:source];
}

- (uint32_t)texture:(id)contents role:(NSString *)role {
    uint32_t index=[self indexForTexture:contents];
    NSMutableArray *roles=_sources[index][@"roles"];
    if (![roles containsObject:role]) [roles addObject:role];
    if ([contents conformsToProtocol:@protocol(MTLTexture)]) [self labelTexture:index source:[contents label]];
    if ([contents isKindOfClass:NSURL.class]) [self labelTexture:index source:[contents lastPathComponent]];
    if ([contents isKindOfClass:NSColor.class]) [self labelTexture:index source:@"solid white"];
    return index;
}

- (uint32_t)textureID:(id)contents {
    return [self texture:contents role:@"horizonTile"];
}

- (uint32_t)materialID:(SCNMaterial *)m {
    return [self materialID:m diffuseLimit:0];
}

- (uint32_t)materialID:(SCNMaterial *)m diffuseLimit:(NSUInteger)limit {
    NSNumber *known=limit ? nil : [_materialIDs objectForKey:m];
    if (known) return known.unsignedIntValue;
    SCNMaterialProperty *d=m.diffuse; NSDictionary *mods=m.shaderModifiers ?: @{};
    NSDictionary *stages=@{@"geometry":mods[SCNShaderModifierEntryPointGeometry] ?: @"",@"surface":mods[SCNShaderModifierEntryPointSurface] ?: @"",@"lighting":mods[SCNShaderModifierEntryPointLightingModel] ?: @"",@"fragment":mods[SCNShaderModifierEntryPointFragment] ?: @""};
    BOOL blend=!m.writesToDepthBuffer || m.transparency<1; for(NSString *s in stages.allValues) if([s containsString:@"#pragma transparent"]) blend=YES;
    simd_float4 t=RCColor(d.contents,(simd_float4)1),a=RCColor(m.ambient.contents,(simd_float4){.2,.2,.2,1}),mul=RCColor(m.multiply.contents,(simd_float4)1),e=RCColor(m.emission.contents,(simd_float4)0); t.xyz*=d.intensity;a.xyz*=m.ambient.intensity;
    SCNMatrix4 x=d.contentsTransform;
    NSMutableArray *args=[NSMutableArray array],*mapIDs=[NSMutableArray array];
    RCProgram *layout=[RCShader layoutForModifiers:stages];
    for (NSString *name in layout->maps) {
        id property=[m valueForKey:name];
        id contents=[property isKindOfClass:SCNMaterialProperty.class] ? [property contents] : property;
        [mapIDs addObject:@([self texture:contents role:name])];
    }
    for (NSString *name in layout->values) [args addObject:RCVector(RCArgument([m valueForKey:name]))];
    id source=d.contents;
    BOOL solid=!source || [source isKindOfClass:NSColor.class];
    if (limit && !solid) {
        // Keep the calibrated UV layout, premultiplied sRGB filtering and
        // all lower levels. The full-resolution source stays in the game.
        id<MTLTexture> tex=[_textures texture:source];
        NSUInteger level=0;
        while ((MAX(tex.width,tex.height)>>level)>limit) level++;
        if (!tex || tex.textureType!=MTLTextureType2D || level>=tex.mipmapLevelCount)
            [NSException raise:@"CityMaterial" format:@"Missing mip chain for %@",m.name];
        source=[tex newTextureViewWithPixelFormat:tex.pixelFormat textureType:tex.textureType
            levels:NSMakeRange(level,tex.mipmapLevelCount-level) slices:NSMakeRange(0,1)];
    }
    uint32_t base=[self texture:solid ? NSColor.whiteColor : source role:@"diffuse"];
    if (!solid) [self labelTexture:base source:m.name];
    NSMutableArray *allMaps=[NSMutableArray arrayWithObject:@(base)]; [allMaps addObjectsFromArray:mapIDs];
    NSDictionary *rec=@{@"stages":stages,@"blend":@(blend),@"tint":RCVector(t),@"ambient":RCVector(a),@"multiply":RCVector(mul),@"emission":RCVector(e),@"uv0":@[@(x.m11),@(x.m21),@(x.m41),@0],@"uv1":@[@(x.m12),@(x.m22),@(x.m42),@0],@"params":@[@([m.lightingModelName isEqual:SCNLightingModelConstant]),@(m.transparency),@(m.locksAmbientWithDiffuse),@0],@"args":args,@"maps":allMaps,@"wrapS":@(d.wrapS),@"wrapT":@(d.wrapT),@"mip":@(d.mipFilter),@"anisotropy":@(d.maxAnisotropy),@"doubleSided":@(m.doubleSided),@"cullFront":@(m.cullMode==SCNCullModeFront),@"writesDepth":@(m.writesToDepthBuffer),@"alphaTest":@([stages[@"fragment"] containsString:@"discard_fragment"])};
    NSNumber *ident=_recipes[rec];
    if (!ident) {
        ident=@(_materials.count);
        [_materials addObject:rec];
        _recipes[rec]=ident;
    }
    if (!limit) [_materialIDs setObject:ident forKey:m];
    return ident.unsignedIntValue;
}
- (void)finish {
    NSError *error=nil; [[NSFileManager defaultManager] createDirectoryAtPath:_directory withIntermediateDirectories:YES attributes:nil error:&error];
    NSData *sources=[NSJSONSerialization dataWithJSONObject:_sources options:NSJSONWritingSortedKeys error:&error];
    if (![sources writeToFile:[_directory stringByAppendingPathComponent:@"texture-sources.json"]
                       options:NSDataWritingAtomic error:&error])
        [NSException raise:@"CityMaterial" format:@"Cannot write texture sources: %@",error];
    NSDictionary *manifest=@{@"version":@1,@"materials":_materials,@"textures":_textureRecords};
    NSData *plist=[NSPropertyListSerialization dataWithPropertyList:manifest format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
    if(!plist || ![plist writeToFile:[_directory stringByAppendingPathComponent:@"materials.plist"] options:NSDataWritingAtomic error:&error] || ![_blob writeToFile:[_directory stringByAppendingPathComponent:@"textures.bin"] options:NSDataWritingAtomic error:&error]) [NSException raise:@"CityMaterial" format:@"Could not write material pack: %@",error.localizedDescription];
}
@end
#endif
