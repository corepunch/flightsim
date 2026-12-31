#import "SkeletalLocalCharacterPack.h"
#import "SkeletalCharacterMotion.h"
#import "SkeletalCompactInfluence.h"
#import "../locomotion/Locomotion.h"
#import "../mesh/Mesh.h"
#import <Metal/Metal.h>
#import <TargetConditionals.h>

#import "Skeletal.h"
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
typedef NSColor PackColor;
#else
#import <UIKit/UIKit.h>
typedef UIColor PackColor;
#endif
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>

static NSDictionary *Dictionary(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
static NSArray *Array(id value) {
    return [value isKindOfClass:NSArray.class] ? value : nil;
}
static BOOL Text(id value) { return [value isKindOfClass:NSString.class] && [value length]>0; }
static BOOL Number(id value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value)!=CFBooleanGetTypeID() && isfinite([value doubleValue]);
}
static BOOL Flag(id value) { return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value)==CFBooleanGetTypeID(); }
static BOOL Bytes(id value) { return [value isKindOfClass:NSData.class]; }
static BOOL LocalName(id value) {
    if (!Text(value)) return NO;
    NSString *name = value;
    if (name.length > 96 || [name hasPrefix:@"."] || [name containsString:@".."]) return NO;
    NSCharacterSet *safe = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-_."];
    return [name rangeOfCharacterFromSet:safe.invertedSet].location == NSNotFound;
}
static NSString *Digest(NSData *data) {
    if (!data || data.length > UINT32_MAX) return nil;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *result = [NSMutableString stringWithCapacity:64];
    for (NSUInteger i = 0; i < sizeof(hash); ++i) [result appendFormat:@"%02x", hash[i]];
    return result;
}
static BOOL Sha(id value) {
    if (!Text(value) || [value length] != 64) return NO;
    NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"];
    return [value rangeOfCharacterFromSet:hex.invertedSet].location == NSNotFound;
}
static NSData *PinnedFile(NSURL *folder, NSDictionary *row, NSUInteger maximum) {
    NSString *file = row[@"file"], *checksum = row[@"sha256"];
    if (!LocalName(file) || ![file.pathExtension isEqual:@"plist"] || !Sha(checksum)) return nil;
    NSURL *url = [folder URLByAppendingPathComponent:file].URLByResolvingSymlinksInPath;
    if (![url.URLByDeletingLastPathComponent.path isEqual:folder.path]) return nil;
    NSNumber *size = nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] ||
        !size || size.unsignedLongLongValue > maximum) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
    return data && data.length <= maximum && [Digest(data) isEqual:checksum] ? data : nil;
}
static NSDictionary *PinnedPlist(NSURL *folder, NSDictionary *row, NSUInteger maximum) {
    NSData *data = PinnedFile(folder, row, maximum);
    return data ? Dictionary([NSPropertyListSerialization propertyListWithData:data
                options:NSPropertyListImmutable format:NULL error:NULL]) : nil;
}
static BOOL Integer(id value, NSUInteger maximum, NSUInteger *out) {
    if (!Number(value)) return NO;
    double x = [value doubleValue];
    if (x != floor(x) || x < 0 || x > maximum) return NO;
    *out = (NSUInteger)x;
    return YES;
}
static BOOL FloatStream(id value, NSUInteger count) {
    if (!Bytes(value) || [value length] != count * sizeof(float)) return NO;
    const uint8_t *bytes = [value bytes];
    for (NSUInteger i = 0; i < count; ++i) {
        float value;
        memcpy(&value,bytes+i*sizeof(value),sizeof(value));
        if (!isfinite(value)) return NO;
    }
    return YES;
}
static NSData *DirectStaticVertexData(NSData *uv, NSData *colors, NSUInteger count,
                                      NSUInteger *stride, BOOL *unorm8) {
    const float *tex = uv.bytes;
    const float *rgba = colors.bytes;
    BOOL packed = YES;
    if (colors) for (NSUInteger i=0; i<count*4; ++i)
        if (rgba[i] < 0 || rgba[i] > 1 || fabsf(roundf(rgba[i]*255.f)/255.f-rgba[i])>1.e-6f) { packed = NO; break; }
    *unorm8 = packed;
    *stride = packed ? 12 : 24;
    NSMutableData *data = [NSMutableData dataWithLength:count * *stride];
    uint8_t *dst = data.mutableBytes;
    for (NSUInteger i=0; i<count; ++i) {
        memcpy(dst,tex+i*2,2*sizeof(float));
        if (packed) {
            uint8_t white[4] = {255,255,255,255};
            if (rgba) for (NSUInteger c=0; c<4; ++c)
                white[c] = (uint8_t)lrintf(rgba[i*4+c]*255.0f);
            memcpy(dst+2*sizeof(float),white,sizeof(white));
        } else {
            memcpy(dst+2*sizeof(float),rgba+i*4,4*sizeof(float));
        }
        dst += *stride;
    }
    return data;
}

@interface SkeletalLocalRig : NSObject
@property(nonatomic,readonly) SkeletalOffsetRig *rig;
@property(nonatomic,readonly) NSDictionary<NSString *, SkeletalOffsetClip *> *clips;
@property(nonatomic,readonly) NSDictionary<NSString *, NSDictionary<NSString *,SkeletalOffsetClip *> *> *sets;
@property(nonatomic,readonly) NSDictionary<NSString *, NSDictionary<NSString *,SkeletalOffsetClip *> *> *motionSets;
- (instancetype)initWithDocument:(NSDictionary *)document compact:(BOOL)compact;
- (NSDictionary<NSString *,SkeletalOffsetClip *> *)clipsForMotionSet:(NSString *)motion actionSet:(NSString *)action;
@end
static NSDictionary *DecodeClips(SkeletalOffsetRig *rig,SkeletalCompactClipPreparation *compact,NSDictionary *rows) {
    if (!rows || rows.count > 96) return nil;
    NSMutableDictionary *clips = [NSMutableDictionary dictionary];
    for (NSString *semantic in rows) {
        if (!LocalName(semantic)) return nil;
        NSDictionary *record=Dictionary(rows[semantic]);if(!record)return nil;
        if(compact?(!Bytes(record[@"compactPoseBytes"])||record[@"frames"]||!Sha(record[@"authoredWorldSHA256"])):(!Array(record[@"frames"])||record[@"compactPoseBytes"]))return nil;
        SkeletalOffsetClip *clip=compact?[compact clipWithSemantic:semantic record:record]:[[SkeletalOffsetClip alloc]initWithSemantic:semantic rig:rig record:record];
        if (!clip) return nil;
        clips[semantic] = clip;
    }
    return clips.copy;
}
@implementation SkeletalLocalRig {
    NSMutableDictionary<NSString *,NSDictionary *> *_resolvedSets;
}
- (instancetype)initWithDocument:(NSDictionary *)doc compact:(BOOL)compact {
    if (!doc || (compact&&(!Flag(doc[@"privateLocalOnly"])||![doc[@"privateLocalOnly"] boolValue]||![doc[@"animationCodec"] isEqual:@"offset-cpk1"]||!Sha(doc[@"sourceRigSHA256"])))) return nil;
    SkeletalOffsetRig *rig = [[SkeletalOffsetRig alloc] initWithNames:doc[@"names"] parents:doc[@"parents"] bindWorld:doc[@"bindWorld"]];
    SkeletalCompactClipPreparation *preparation=compact&&rig?[[SkeletalCompactClipPreparation alloc]initWithRig:rig]:nil;
    NSDictionary *clips = rig ? DecodeClips(rig,preparation,Dictionary(doc[@"clips"])) : nil;
    if (!clips[@"idle"] || !clips[@"walk"] || !clips[@"run"]) return nil;
    NSDictionary *sets = doc[@"actionSets"] ? Dictionary(doc[@"actionSets"]) : @{};
    if (!sets || sets.count > 32) return nil;
    NSMutableDictionary *decoded = [NSMutableDictionary dictionary];
    for (NSString *key in sets) {
        if (!LocalName(key)) return nil;
        NSDictionary *overrides = DecodeClips(rig,preparation,Dictionary(sets[key]));
        if (!overrides || overrides[@"idle"] || overrides[@"walk"] || overrides[@"run"]) return nil;
        NSMutableDictionary *merged = [clips mutableCopy];
        [merged addEntriesFromDictionary:overrides];
        decoded[key] = merged.copy;
    }
    NSDictionary *motions = doc[@"motionSets"] ? Dictionary(doc[@"motionSets"]) : @{};
    if (!motions || motions.count > 16) return nil;
    NSMutableDictionary *decodedMotion = [NSMutableDictionary dictionary];
    NSSet *ordinary = [NSSet setWithArray:@[@"idle",@"walk",@"run"]];
    for (NSString *key in motions) {
        if (!LocalName(key) || [key isEqual:@"default"]) return nil;
        NSDictionary *overrides = DecodeClips(rig,preparation,Dictionary(motions[key]));
        if (!overrides.count || ![[NSSet setWithArray:overrides.allKeys] isSubsetOfSet:ordinary]) return nil;
        decodedMotion[key]=overrides;
    }
    if ((self = [super init])) {
        _rig = rig;
        _clips = clips;
        _sets = decoded.copy;
        _motionSets = decodedMotion.copy;
        _resolvedSets = [NSMutableDictionary dictionary];
    }
    return self;
}
- (NSDictionary *)clipsForMotionSet:(NSString *)motion actionSet:(NSString *)action {
    NSDictionary *base = action.length ? _sets[action] : _clips;
    if (!base || !motion.length) return base;
    NSDictionary *ordinary = _motionSets[motion];
    if (!ordinary) return nil;
    // Distinct legitimate garment/motion families may select another whole
    // authored clip, never a per-character joint override. All clips still
    // share this exact ordered rig and its physical action calibration.
    NSString *key=[NSString stringWithFormat:@"%@/%@",motion,action?:@""];
    NSDictionary *cached=_resolvedSets[key];
    if (cached) return cached;
    NSMutableDictionary *merged=base.mutableCopy;
    [merged addEntriesFromDictionary:ordinary];
    _resolvedSets[key]=merged.copy;
    return _resolvedSets[key];
}
@end

static SCNGeometrySource *Stream(NSData *data, NSString *semantic, NSUInteger count, int components) {
    return [SCNGeometrySource geometrySourceWithData:data semantic:semantic vectorCount:count
        floatComponents:YES componentsPerVector:components bytesPerComponent:sizeof(float)
        dataOffset:0 dataStride:components*sizeof(float)];
}
// A pack's material format: fixed Lambert/clamp/linear sampling plus only
// these two variable render flags. Decode the effective diffuse source before
// interning; never merge different rasters, color spaces or alpha/depth states.
enum { LocalElementLimit = 128, LocalTwoSided = 1, LocalAlphaBlend = 2 };
// Only the embedded atlas recipe verified by the native character material
// witness. Keep ImageIO's source color space and real alpha. A CGImage can be
// given directly to SceneKit; AppKit should not be retained just to unwrap it.
// No device is required, and no global raster/sampler cache is introduced.
static id EmbeddedAtlas(NSData *bytes) {
    const uint8_t *p=bytes.bytes;
    static const uint8_t png[] = {137,80,78,71,13,10,26,10};
    if (bytes.length>=33 && !memcmp(p,png,8) && !memcmp(p+12,"IHDR",4) &&
        p[24]==8 && (p[25]==2 || p[25]==6)) {
        NSDictionary *read=@{(__bridge NSString *)kCGImageSourceShouldCache:@NO};
        CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)bytes,(__bridge CFDictionaryRef)read);
        if(src) {
            CGImageRef image=NULL;
            if(CGImageSourceGetCount(src)==1) {
                NSDictionary *props=CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src,0,(__bridge CFDictionaryRef)read));
                NSNumber *o=props[(__bridge NSString *)kCGImagePropertyOrientation];
                if(!o || o.integerValue==1)image=CGImageSourceCreateImageAtIndex(src,0,(__bridge CFDictionaryRef)read);
            }
            CFRelease(src);
            if(image) {
                CGColorSpaceRef space=CGImageGetColorSpace(image);
                if(space && CGColorSpaceGetModel(space)==kCGColorSpaceModelRGB &&
                   CGImageGetWidth(image)>0 && CGImageGetHeight(image)>0 &&
                   CGImageGetBitsPerComponent(image)==8) return CFBridgingRelease(image);
                CGImageRelease(image);
            }
        }
    }
#if TARGET_OS_OSX
    // AppKit supports additional image formats, multiple representations and
    // orientation metadata used by other consumers of the plugin.
    NSImage *compat=[[NSImage alloc] initWithData:bytes];
    return compat.size.width>0 && compat.size.height>0 ? compat : nil;
#else
    return nil;
#endif
}
static id DiffuseKey(NSDictionary *element, NSMutableDictionary<NSData *,id> *images) {
    NSArray *c = Array(element[@"color"]);
    if (element[@"color"] && (c.count != 3 || !Number(c[0]) || !Number(c[1]) || !Number(c[2]))) return nil;
    for (NSNumber *v in c) if (v.doubleValue < 0 || v.doubleValue > 255) return nil;

    NSData *image = element[@"imageBytes"];
    if (!image) return c ? (id)c : NSNull.null; // distinguish implicit white from authored RGB
    if (!Bytes(image) || !image.length || image.length > 16*1024*1024) return nil;
    // The existing pack-scoped exact-byte table resolves a raster, not its
    // mutable sampler. An authored fallback color is unused when an image exists.
    id raster = images[image];
    if (!raster) {
        raster = EmbeddedAtlas(image);
        if (!raster) return nil;
        images[image] = raster;
    }
    return raster;
}
static BOOL SameDiffuseKey(id left, id right) {
    // Raster identity was established by exact encoded bytes. Authored color
    // keeps its numeric channels, including fractional input, without packing.
    return left == right || ([left isKindOfClass:NSArray.class] && [left isEqual:right]);
}
static id DiffuseContents(id key) {
    if (key == NSNull.null) return [PackColor whiteColor];
    NSArray *c = Array(key);
    return c ? [PackColor colorWithRed:[c[0] doubleValue]/255 green:[c[1] doubleValue]/255
                               blue:[c[2] doubleValue]/255 alpha:1] : key;
}
static uint8_t MaterialFlags(NSDictionary *element) {
    return ([element[@"doubleSided"] boolValue] ? LocalTwoSided : 0) |
           ([element[@"alpha"] isEqual:@"blend"] ? LocalAlphaBlend : 0);
}
static SCNMaterial *MakeActorMaterial(id contents, uint8_t flags) {
    SCNMaterial *m = [SCNMaterial material];
    SkeletalConfigureCharacterMaterial(m);
    m.doubleSided = (flags & LocalTwoSided) != 0;
    m.diffuse.wrapS = m.diffuse.wrapT = SCNWrapModeClamp;
    m.diffuse.minificationFilter = m.diffuse.mipFilter = m.diffuse.magnificationFilter = SCNFilterModeLinear;
    m.diffuse.contents = contents;
    if (flags & LocalAlphaBlend) {
        m.transparencyMode = SCNTransparencyModeAOne;
        m.blendMode = SCNBlendModeAlpha;
        m.writesToDepthBuffer = NO;
    }
    return m;
}

@interface SkeletalLocalDrawElement ()
@property(nonatomic,strong,readwrite) NSData *indices;
@property(nonatomic,readwrite) NSUInteger indexCount;
@property(nonatomic,strong,readwrite,nullable) id textureContents;
@property(nonatomic,readwrite) BOOL textured;
@property(nonatomic,readwrite) simd_float4 baseColor;
@property(nonatomic,readwrite) BOOL doubleSided;
@property(nonatomic,readwrite) BOOL alphaBlend;
@end
@implementation SkeletalLocalDrawElement
@end

@interface SkeletalLocalDirectDrawData ()
@property(nonatomic,strong,readwrite) id<MTLBuffer> vertexBuffer;
@property(nonatomic,readwrite) NSUInteger vertexCount;
@property(nonatomic,strong,readwrite) NSData *staticVertexData;
@property(nonatomic,readwrite) NSUInteger staticVertexStride;
@property(nonatomic,readwrite) BOOL colorsAreUnorm8;
@property(nonatomic,strong,readwrite) NSArray<SkeletalLocalDrawElement *> *elements;
@property(nonatomic,strong,readwrite) NSData *worldPose;
@property(nonatomic,readwrite) double scale;
@property(nonatomic,readwrite) float supportY;
@property(nonatomic,readwrite) float placementY;
@property(nonatomic,weak,readwrite,nullable) id<MeshShadowPose> shadowPose;
@end
@implementation SkeletalLocalDirectDrawData
@end

// MARK: - Metal skinning

// The pack stores a different point and normal in each bone's local frame.
// Preserve those offsets (including seams) through both scene and shadow draws.
static NSString *const SkinSource =
    @"#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct Row { uint bone; float weight; packed_float3 p, n; };\n"
    "struct Compact { float weight; ushort bone; packed_ushort3 p; packed_char3 n; uchar pad; };\n"
    "struct Range { packed_float3 lo, hi; float normalScale; };\n"
    "struct Bone { float4 x, y, z; };\n"
    "struct Vertex { packed_float3 p, n; };\n"
    "kernel void poseVertices(device const uint *starts [[buffer(0)]], device const Row *rows [[buffer(1)]],\n"
    "                         device const Range *ranges [[buffer(2)]], constant uint& compact [[buffer(3)]],\n"
    "                         constant Bone *pose [[buffer(4)]], device Vertex *out [[buffer(5)]],\n"
    "                         uint i [[thread_position_in_grid]]) {\n"
    "    float3 pos = 0, normal = 0;\n"
    "    for (uint j = starts[i]; j < starts[i+1]; ++j) {\n"
    "        Row r;\n"
    "        if (compact) {\n"
    "            Compact c = reinterpret_cast<device const Compact *>(rows)[j];\n"
    "            Range b = ranges[c.bone];\n"
    "            r.bone = c.bone; r.weight = c.weight;\n"
    "            r.p = mix(float3(b.lo), float3(b.hi), float3(c.p) / 65535.f);\n"
    "            r.n = float3(c.n) * (b.normalScale / 127.f);\n"
    "        } else r = rows[j];\n"
    "        Bone m = pose[r.bone];\n"
    "        float4 p = float4(float3(r.p), 1);\n"
    "        float3 n = float3(r.n);\n"
    "        pos += float3(dot(m.x,p), dot(m.y,p), dot(m.z,p)) * r.weight;\n"
    "        normal += float3(dot(m.x.xyz,n), dot(m.y.xyz,n), dot(m.z.xyz,n)) * r.weight;\n"
    "    }\n"
    "    out[i].p = pos; out[i].n = normalize(normal);\n"
    "}\n";

typedef struct { simd_float4 x, y, z; } SkinBone;
enum { SkinVertexStride = 6 * sizeof(float) };

// One lazy batch per presentation. Queue order protects the shared outputs
// from the preceding draw and makes them available to all passes of this draw.
@interface SkeletalSkinBatch : NSObject
@property(nonatomic,readonly) id<MTLCommandQueue> queue;
- (instancetype)initWithQueue:(id<MTLCommandQueue>)queue;
- (id<MTLComputeCommandEncoder>)encoder;
- (void)commit;
- (void)wait;
@end
@implementation SkeletalSkinBatch {
    id<MTLComputePipelineState> _pipeline;
    id<MTLCommandBuffer> _commands, _last;
    id<MTLComputeCommandEncoder> _encoder;
}
- (instancetype)initWithQueue:(id<MTLCommandQueue>)queue {
    if (!(self = [super init])) return nil;
    _queue = queue;
    NSError *error = nil;
    id<MTLLibrary> library = [queue.device newLibraryWithSource:SkinSource options:nil error:&error];
    id<MTLFunction> kernel = [library newFunctionWithName:@"poseVertices"];
    if (kernel) _pipeline = [queue.device newComputePipelineStateWithFunction:kernel error:&error];
    if (!_pipeline) { NSLog(@"Metal skinning: %@",error); return nil; }
    return self;
}
- (id<MTLComputeCommandEncoder>)encoder {
    if (!_encoder) {
        _commands = [_queue commandBuffer];
        _commands.label = @"Character skinning";
        _encoder = [_commands computeCommandEncoder];
        [_encoder setComputePipelineState:_pipeline];
    }
    return _encoder;
}
- (void)commit {
    if (!_encoder) return;
    [_encoder endEncoding];
    [_commands commit];
    _last = _commands;
    _encoder = nil;
    _commands = nil;
}
- (void)wait {
    [self commit];
    [_last waitUntilCompleted];
}
@end

static id<MTLBuffer> Upload(id<MTLDevice> device, NSData *bytes) {
    return [device newBufferWithBytes:bytes.bytes length:bytes.length options:MTLResourceStorageModeShared];
}

// Only project the designated support points onto Y. Gameplay receives this
// frame's contact before submission, without a GPU readback or a frame of lag.
static float SupportHeight(NSData *support, const uint32_t *starts, const void *records,
                           const FSSkinBoneRange *ranges, const SkinBone *pose) {
    if (!support.length) return 0;
    const uint16_t *indices = support.bytes;
    float lowest = INFINITY;
    for (NSUInteger k=0; k<support.length/sizeof(uint16_t); ++k) {
        uint16_t i = indices[k];
        float y = 0;
        for (uint32_t j=starts[i]; j<starts[i+1]; ++j) {
            if (ranges) {
                const FSSkinInfluence16 *r = (const FSSkinInfluence16 *)records+j;
                const FSSkinBoneRange *b = ranges+r->bone;
                simd_float4 p = {0,0,0,1};
                for (unsigned c=0; c<3; ++c)
                    p[c] = b->minimum[c]+(b->maximum[c]-b->minimum[c])*(r->position[c]/65535.f);
                y += simd_dot(pose[r->bone].y,p) * r->weight;
            } else {
                const FSSkinInfluence32 *r = (const FSSkinInfluence32 *)records+j;
                y += simd_dot(pose[r->bone].y,(simd_float4){r->x,r->y,r->z,1}) * r->weight;
            }
        }
        lowest = fminf(lowest,y);
    }
    return lowest;
}

@interface SkeletalLocalProfile : NSObject
@property(nonatomic,strong) SkeletalSkinBatch *batch;
- (NSUInteger)influenceBytes;
- (id<MTLBuffer>)newVertexBuffer;
- (SCNGeometry *)geometryForBuffer:(id<MTLBuffer>)buffer materials:(NSArray *)materials;
- (BOOL)encodePose:(NSData *)pose into:(id<MTLBuffer>)vertices supportY:(float *)supportY;
@property(nonatomic,readonly) NSString *key;
@property(nonatomic,readonly) SkeletalLocalRig *rig;
@property(nonatomic,readonly) double height;
@property(nonatomic,readonly,nullable) NSString *motionSet;
@property(nonatomic,readonly) SkeletalOffsetSkin *skin;
@property(nonatomic,readonly) SkeletalBindSupport bindSupport;
@property(nonatomic,readonly) NSData *supportVertices;
@property(nonatomic,readonly) simd_double4x4 basis;
@property(nonatomic,readonly) NSArray<SCNGeometryElement *> *elements;
- (NSArray<SCNMaterial *> *)makeActorMaterialSlots;
@property(nonatomic,readonly) NSArray<SCNGeometrySource *> *staticSources;
@property(nonatomic,readonly) NSData *directStaticVertexData;
@property(nonatomic,readonly) NSUInteger directStaticVertexStride;
@property(nonatomic,readonly) BOOL directColorsAreUnorm8;
@property(nonatomic,readonly) NSArray<SkeletalLocalDrawElement *> *directElements;
@property(nonatomic,readonly) NSUInteger directVertexCount;
- (instancetype)initWithDocument:(NSDictionary *)doc key:(NSString *)key rig:(SkeletalLocalRig *)rig height:(double)height motionSet:(NSString *)motionSet compactSkin:(BOOL)compactSkin images:(NSMutableDictionary<NSData *,id> *)images;
- (SCNGeometry *)geometry:(NSData *)pose materials:(NSArray<SCNMaterial *> *)materials supportY:(float *)supportY;
- (BOOL)copyJointPositionsFromPose:(NSData *)pose scale:(double)scale into:(simd_float3 *)positions capacity:(NSUInteger)capacity;
@end
@implementation SkeletalLocalProfile {
    NSArray *_diffuseByRecipe;
    // One byte per element (recipe ordinal), then one flag byte per recipe.
    // The immutable layout belongs to this profile, not to every actor.
    NSData *_materialLayout;
    NSData *_supportVertices;
    id<MTLBuffer> _starts, _records, _ranges;
    simd_double4x4 _basis;
    NSUInteger _vertexCount;
    BOOL _hasVertexColors;
    NSData *_directStaticVertexData;
    NSUInteger _directStaticVertexStride;
    BOOL _directColorsAreUnorm8;
    NSArray<SkeletalLocalDrawElement *> *_directElements;
    NSArray<SCNGeometryElement *> *_elements;
    NSArray<SCNGeometrySource *> *_staticSources;
}
- (NSArray<SkeletalLocalDrawElement *> *)directElements { return _directElements; }
- (NSArray<SCNGeometryElement *> *)elements {
    if (!_elements) {
        NSMutableArray *out=[NSMutableArray arrayWithCapacity:_directElements.count];
        for (SkeletalLocalDrawElement *draw in _directElements)
            [out addObject:[SCNGeometryElement geometryElementWithData:draw.indices
                primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:draw.indexCount/3 bytesPerIndex:sizeof(uint16_t)]];
        _elements=out.copy;
    }
    return _elements;
}
- (NSArray<SCNGeometrySource *> *)staticSources {
    if (!_staticSources) {
        SCNGeometrySource *uv=[SCNGeometrySource geometrySourceWithData:_directStaticVertexData
            semantic:SCNGeometrySourceSemanticTexcoord vectorCount:_vertexCount floatComponents:YES
            componentsPerVector:2 bytesPerComponent:4 dataOffset:0 dataStride:_directStaticVertexStride];
        NSMutableArray *out=[NSMutableArray arrayWithObject:uv];
        if (_hasVertexColors) {
            [out addObject:[SCNGeometrySource geometrySourceWithData:_directStaticVertexData
                semantic:SCNGeometrySourceSemanticColor vectorCount:_vertexCount floatComponents:!_directColorsAreUnorm8
                componentsPerVector:4 bytesPerComponent:_directColorsAreUnorm8?1:4 dataOffset:8 dataStride:_directStaticVertexStride]];
        }
        _staticSources=out.copy;
    }
    return _staticSources;
}
- (NSUInteger)directVertexCount { return _vertexCount; }
- (NSData *)directStaticVertexData { return _directStaticVertexData; }
- (NSUInteger)directStaticVertexStride { return _directStaticVertexStride; }
- (BOOL)directColorsAreUnorm8 { return _directColorsAreUnorm8; }
- (instancetype)initWithDocument:(NSDictionary *)doc key:(NSString *)key rig:(SkeletalLocalRig *)rig height:(double)height motionSet:(NSString *)motionSet compactSkin:(BOOL)compactSkin images:(NSMutableDictionary<NSData *,id> *)images {
    NSUInteger n, triangleCount;
    if (!doc || !rig || !LocalName(key) || !isfinite(height) || height < 1.4 || height > 2.2 ||
        (motionSet && (!LocalName(motionSet) || !rig.motionSets[motionSet])) ||
        ![doc[@"privateLocalOnly"] isEqual:@YES] || ![doc[@"names"] isEqual:rig.rig.names] ||
        ![doc[@"parents"] isEqual:rig.rig.parents] || ![doc[@"bindWorldSHA256"] isEqual:Digest(rig.rig.bindWorld)] ||
        !Integer(doc[@"vertexCount"],50000,&n) || !n || !Integer(doc[@"triangleCount"],100000,&triangleCount) ||
        !triangleCount || !FloatStream(doc[@"uv"], n*2) ||
        (doc[@"colors"] && !FloatStream(doc[@"colors"], n*4))) return nil;
    SkeletalOffsetSkin *skin = compactSkin
        ? [[SkeletalOffsetSkin alloc] initCompactWithRig:rig.rig starts:doc[@"starts"] records:doc[@"records"]
                                                  basis:doc[@"rawToScene"] vertexCount:n]
        : [[SkeletalOffsetSkin alloc] initWithRig:rig.rig starts:doc[@"starts"] records:doc[@"records"]
                                            basis:doc[@"rawToScene"] vertexCount:n];
    NSArray *rows = Array(doc[@"elements"]);
    if (!skin || !rows.count || rows.count > LocalElementLimit) return nil;
    NSMutableArray *elements = [NSMutableArray arrayWithCapacity:rows.count], *keys = [NSMutableArray array];
    uint8_t slots[LocalElementLimit], recipeFlags[LocalElementLimit];
    NSUInteger triangles = 0;
    NSMutableIndexSet *support = [NSMutableIndexSet indexSet];
    for (NSDictionary *row in rows) {
        if (!Dictionary(row)) return nil;
        if (row[@"groundSupport"] && !Flag(row[@"groundSupport"])) return nil;
        BOOL supports = [row[@"groundSupport"] boolValue];
        NSData *bytes = row[@"triangles"];
        if (!Bytes(bytes) || !bytes.length || bytes.length % (3*sizeof(uint32_t))) return nil;
        const NSUInteger count = bytes.length / sizeof(uint32_t);
        if (count/3 > triangleCount-triangles) return nil;
        // The hash-pinned source packet stays U32. This profile admits at most 50,000
        // vertices, so its immutable runtime index stream is losslessly U16.
        NSMutableData *packed = [NSMutableData dataWithLength:count*sizeof(uint16_t)];
        uint16_t *out = packed.mutableBytes;
        const uint8_t *indices = bytes.bytes;
        for (NSUInteger i = 0; i < count; ++i) {
            uint32_t value;
            memcpy(&value,indices+i*sizeof(value),sizeof(value));
            if (value >= n || value > UINT16_MAX) return nil;
            out[i] = (uint16_t)value;
            if (supports) [support addIndex:value];
        }
        triangles += count / 3;
        id diffuseKey = DiffuseKey(row,images);
        if (!diffuseKey) return nil;
        const uint8_t flags = MaterialFlags(row);
        NSUInteger recipe = 0;
        while (recipe < keys.count && (recipeFlags[recipe] != flags || !SameDiffuseKey(keys[recipe],diffuseKey))) ++recipe;
        if (recipe == keys.count) {
            recipeFlags[recipe] = flags;
            [keys addObject:diffuseKey];
        }
        slots[elements.count] = (uint8_t)recipe;
        [elements addObject:packed];
    }
    if (triangles != triangleCount) return nil;
    NSData *positions = nil, *normals = nil;
    if (![skin evaluate:rig.rig.bindWorld positions:&positions normals:&normals]) return nil;
    if ((self = [super init])) {
        _key = key.copy;
        _rig = rig;
        _height = height;
        _motionSet = motionSet.copy;
        _bindSupport = (SkeletalBindSupport){.floorY=INFINITY, .backZ=INFINITY, .frontZ=-INFINITY};
        if (support.count) {
            NSMutableData *indices = [NSMutableData dataWithLength:support.count*sizeof(uint16_t)];
            uint16_t *dst = indices.mutableBytes;
            // Keep the low points for shallow and steep rolls on each side.
            // A boot's most distant vertex is often above its contact patch.
            const float slopes[SkeletalOutsolePoints] = {-.35f, -.13f, -.01f, .01f, .35f, 1.3f};
            for (int side=0; side<2; ++side)
                for (int j=0; j<SkeletalOutsolePoints; ++j) _bindSupport.outsole[side][j].y = INFINITY;
            for (NSUInteger i=support.firstIndex; i!=NSNotFound; i=[support indexGreaterThanIndex:i]) {
                *dst++ = (uint16_t)i;
                const float *v = (const float *)positions.bytes + 3*i;
                for (int j=0; j<SkeletalOutsolePoints; ++j) {
                    simd_float2 *contact = &_bindSupport.outsole[v[0]<0][j];
                    if (v[1]-slopes[j]*v[2] < contact->y-slopes[j]*contact->x)
                        *contact = (simd_float2){v[2],v[1]};
                }
                _bindSupport.floorY = fminf(_bindSupport.floorY, v[1]);
                _bindSupport.backZ = fminf(_bindSupport.backZ, v[2]);
                _bindSupport.frontZ = fmaxf(_bindSupport.frontZ, v[2]);
            }
            _supportVertices = indices;
        }
        _skin = skin;
        _vertexCount = n;
        _hasVertexColors=doc[@"colors"]!=nil;
        _directStaticVertexData = DirectStaticVertexData(doc[@"uv"],doc[@"colors"],n,
                                                         &_directStaticVertexStride,&_directColorsAreUnorm8);
        // Joint queries also run on hosts that skin directly on the CPU.
        _basis = skin.basis;
        NSMutableArray *contents = [NSMutableArray arrayWithCapacity:keys.count];
        for (id diffuseKey in keys) [contents addObject:DiffuseContents(diffuseKey)];
        _diffuseByRecipe = contents.copy;
        NSMutableData *layout = [NSMutableData dataWithCapacity:rows.count + keys.count];
        [layout appendBytes:slots length:rows.count];
        [layout appendBytes:recipeFlags length:keys.count];
        _materialLayout = layout;
        NSMutableArray *drawElements = [NSMutableArray arrayWithCapacity:rows.count];
        const uint8_t *materialSlots = _materialLayout.bytes;
        for (NSUInteger i=0; i<rows.count; ++i) {
            uint8_t flags = MaterialFlags(rows[i]);
            SkeletalLocalDrawElement *draw = [SkeletalLocalDrawElement new];
            draw.indices = elements[i];
            draw.indexCount = draw.indices.length / sizeof(uint16_t);
            draw.textureContents = _diffuseByRecipe[materialSlots[i]];
            id diffuse = draw.textureContents;
            draw.textured = ![diffuse isKindOfClass:[PackColor class]];
            if (draw.textured) draw.baseColor = (simd_float4){1,1,1,1};
            else {
#if TARGET_OS_OSX
                PackColor *color = [diffuse colorUsingColorSpace:[NSColorSpace deviceRGBColorSpace]] ?: diffuse;
#else
                PackColor *color = diffuse;
#endif
                CGFloat r=1,g=1,b=1,a=1;
                [color getRed:&r green:&g blue:&b alpha:&a];
                draw.baseColor = (simd_float4){r,g,b,a};
            }
            draw.doubleSided = (flags & LocalTwoSided) != 0;
            draw.alphaBlend = (flags & LocalAlphaBlend) != 0;
            [drawElements addObject:draw];
        }
        _directElements = drawElements.copy;
    }
    return self;
}
- (simd_double4x4)basis { return _basis; }
- (NSArray<SCNMaterial *> *)makeActorMaterialSlots {
    NSUInteger count = _directElements.count;
    const uint8_t *slots = _materialLayout.bytes, *flags = slots + count;
    NSMutableArray *states = [NSMutableArray arrayWithCapacity:_diffuseByRecipe.count];
    for (NSUInteger i = 0; i < _diffuseByRecipe.count; ++i)
        [states addObject:MakeActorMaterial(_diffuseByRecipe[i],flags[i])];
    if (states.count == count) return states.copy; // first-use order
    NSMutableArray *ordered = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; ++i) [ordered addObject:states[slots[i]]];
    return ordered.copy;
}
- (NSUInteger)influenceBytes {
    return _skin ? _skin.retainedInfluenceBytes : _starts.length + _records.length + _ranges.length;
}
- (id<MTLBuffer>)newVertexBuffer {
    id<MTLDevice> device = _batch.queue.device;
    if (_skin) {
        // Migrate on first presentation. One immutable copy per model across
        // all actors, with no second CPU backing for the GPU streams.
        id<MTLBuffer> starts = Upload(device,_skin.starts), records = Upload(device,_skin.records);
        id<MTLBuffer> ranges = _skin.ranges ? Upload(device,_skin.ranges) : nil;
        if (!starts || !records || (_skin.ranges && !ranges)) return nil;
        _starts = starts;
        _records = records;
        _ranges = ranges;
        _vertexCount = _skin.vertexCount;
        _skin = nil;
    }
    return [device newBufferWithLength:_vertexCount*SkinVertexStride options:MTLResourceStorageModeShared];
}
- (SCNGeometry *)geometryForBuffer:(id<MTLBuffer>)buffer materials:(NSArray *)materials {
    NSMutableArray *sources = [NSMutableArray arrayWithObjects:
        [SCNGeometrySource geometrySourceWithBuffer:buffer vertexFormat:MTLVertexFormatFloat3
            semantic:SCNGeometrySourceSemanticVertex vertexCount:_vertexCount dataOffset:0 dataStride:SkinVertexStride],
        [SCNGeometrySource geometrySourceWithBuffer:buffer vertexFormat:MTLVertexFormatFloat3
            semantic:SCNGeometrySourceSemanticNormal vertexCount:_vertexCount dataOffset:3*sizeof(float) dataStride:SkinVertexStride],nil];
    [sources addObjectsFromArray:self.staticSources];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:self.elements];
    geometry.materials = materials;
    // GPU buffers have no initial CPU bounds. Cover limb reach, crouches and
    // vertical action tracks without querying the previous frame's vertices.
    SCNVector3 lo = SCNVector3Make(-_height,-_height,-_height);
    SCNVector3 hi = SCNVector3Make(_height,2*_height,_height);
    [geometry setBoundingBoxMin:&lo max:&hi];
    return geometry;
}
- (BOOL)encodePose:(NSData *)pose into:(id<MTLBuffer>)vertices supportY:(float *)supportY {
    NSUInteger count = _rig.rig.names.count;
    if (pose.length != count*sizeof(simd_double4x4)) return NO;
    SkinBone palette[count];
    const uint8_t *bytes = pose.bytes;
    for (NSUInteger i=0; i<count; ++i) {
        simd_double4x4 world;
        memcpy(&world,bytes+i*sizeof(world),sizeof(world));
        simd_double4x4 rows = simd_transpose(simd_mul(_basis,world));
        palette[i] = (SkinBone){__builtin_convertvector(rows.columns[0],simd_float4),
                                __builtin_convertvector(rows.columns[1],simd_float4),
                                __builtin_convertvector(rows.columns[2],simd_float4)};
    }
    *supportY = SupportHeight(_supportVertices,_starts.contents,_records.contents,_ranges.contents,palette);
    id<MTLComputeCommandEncoder> encoder = _batch.encoder;
    if (!encoder) return NO;
    uint32_t compact = _ranges != nil;
    [encoder setBuffer:_starts offset:0 atIndex:0];
    [encoder setBuffer:_records offset:0 atIndex:1];
    [encoder setBuffer:_ranges ?: _records offset:0 atIndex:2];
    [encoder setBytes:&compact length:sizeof(compact) atIndex:3];
    // 65 bones fit in 3,120 bytes. Larger imported rigs exceed setBytes' limit.
    if (sizeof(palette) <= 4096) {
        [encoder setBytes:palette length:sizeof(palette) atIndex:4];
    } else {
        id<MTLBuffer> large = [_batch.queue.device newBufferWithBytes:palette length:sizeof(palette)
                                                            options:MTLResourceStorageModeShared];
        if (!large) return NO;
        [encoder setBuffer:large offset:0 atIndex:4];
    }
    [encoder setBuffer:vertices offset:0 atIndex:5];
    [encoder dispatchThreads:MTLSizeMake(_vertexCount,1,1) threadsPerThreadgroup:MTLSizeMake(128,1,1)];
    return YES;
}
- (BOOL)copyJointPositionsFromPose:(NSData *)pose scale:(double)scale into:(simd_float3 *)positions capacity:(NSUInteger)capacity {
    NSUInteger count = _rig.rig.names.count;
    if (!positions || capacity < count || pose.length != count*sizeof(simd_double4x4) || !isfinite(scale) || scale <= 0) return NO;
    const uint8_t *bytes = pose.bytes;
    for (NSUInteger i=0; i<count; ++i) {
        simd_double4x4 world;
        memcpy(&world, bytes+i*sizeof(world), sizeof(world));
        simd_double4 transformed = simd_mul(_basis, (simd_double4){world.columns[3].x,world.columns[3].y,world.columns[3].z,1});
        simd_float3 point = __builtin_convertvector(transformed.xyz,simd_float3) * (float)scale;
        if (!isfinite(point.x) || !isfinite(point.y) || !isfinite(point.z)) return NO;
        positions[i] = point;
    }
    return YES;
}
- (SCNGeometry *)geometry:(NSData *)pose materials:(NSArray<SCNMaterial *> *)materials supportY:(float *)supportY {
    NSData *positions = nil, *normals = nil;
    if (![_skin evaluate:pose positions:&positions normals:&normals]) return nil;
    // Use the same posed positions the renderer consumes, including during
    // transitions. Accessories and fingers cannot become ground anchors.
    *supportY = LocomotionSoleHeight(positions.bytes,_supportVertices.bytes,
                                     _supportVertices.length/sizeof(uint16_t));
    NSUInteger n = _skin.vertexCount;
    NSMutableArray *sources = [NSMutableArray arrayWithObjects:
        Stream(positions,SCNGeometrySourceSemanticVertex,n,3),
        Stream(normals,SCNGeometrySourceSemanticNormal,n,3),nil];
    [sources addObjectsFromArray:self.staticSources];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:self.elements];
    geometry.materials = materials;
    return geometry;
}
@end

static BOOL OrdinaryClips(NSDictionary *clips) {
    SkeletalOffsetClip *idle=clips[@"idle"],*walk=clips[@"walk"],*run=clips[@"run"];
    return idle.looping && idle.distanceMetresPerCycle==0 && walk.looping && run.looping &&
           walk.distanceMetresPerCycle>0 && run.distanceMetresPerCycle>0;
}

@interface SkeletalLocalPack ()
@property(nonatomic,readonly) NSDictionary<NSString *, SkeletalLocalRig *> *rigs;
@property(nonatomic,readonly) NSDictionary<NSString *, SkeletalLocalProfile *> *profiles;
@property(nonatomic,readonly) NSDictionary *appearances;
@end
@interface SkeletalLocalCharacter ()
- (float)placementY;
- (instancetype)initWithProfile:(SkeletalLocalProfile *)profile clips:(NSDictionary *)clips
                        identity:(NSString *)identity targetHeight:(double)height presented:(BOOL)presented
                    groundMotion:(id<SkeletalLocalGroundMotion>)motion;
@end
@implementation SkeletalLocalPack {
    SkeletalSkinBatch *_batch;
}
- (BOOL)prepareForCommandQueue:(id<MTLCommandQueue>)queue {
    if (_batch) return _batch.queue == queue;
    _batch = [[SkeletalSkinBatch alloc] initWithQueue:queue];
    if (!_batch) return NO;
    for (SkeletalLocalProfile *profile in _profiles.objectEnumerator) profile.batch = _batch;
    return YES;
}
- (void)commitSkinning { [_batch commit]; }
- (void)waitForSkinning { [_batch wait]; }
- (instancetype)initWithURL:(NSURL *)url {
    return [self initWithURL:url manifestSHA256:nil];
}
- (instancetype)initWithURL:(NSURL *)url manifestSHA256:(NSString *)checksum {
    NSURL *file = url.URLByResolvingSymlinksInPath;
    NSNumber *size = nil;
    if (![file getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] || size.unsignedLongLongValue > 256*1024) return nil;
    NSData *bytes = [NSData dataWithContentsOfURL:file];
    if (checksum && (!bytes || !Sha(checksum) || ![Digest(bytes) isEqual:checksum])) return nil;
    NSDictionary *m = bytes ? Dictionary([NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL]) : nil;
    BOOL compact=[m[@"schema"] isEqual:@3];
    if ((!compact&&![m[@"schema"] isEqual:@2]) || ![m[@"privateLocalOnly"] isEqual:@YES]) return nil;
    // Schema 3 is an explicitly cooked numeric approximation of the private
    // authored schema 2 source. Never silently mix or downselect formats.
    if(compact&&(!Flag(m[@"privateLocalOnly"])||![m[@"animationCodec"] isEqual:@"offset-cpk1"]||!Sha(m[@"authoredSourceManifestSHA256"])))return nil;
    if (m[@"comparisonOnly"] && !Flag(m[@"comparisonOnly"])) return nil;
    BOOL comparison = [m[@"comparisonOnly"] boolValue];
    NSDictionary *rigRows = Dictionary(m[@"rigs"]), *profileRows = Dictionary(m[@"profiles"]), *appearances = Dictionary(m[@"appearances"]);
    if (!rigRows.count || rigRows.count > 16 || !profileRows.count || profileRows.count > 256 || !appearances.count) return nil;
    NSURL *folder = file.URLByDeletingLastPathComponent;
    NSMutableDictionary *rigs = [NSMutableDictionary dictionary], *profiles = [NSMutableDictionary dictionary];
    // The pinned plist and validation scratch are temporary per record; only
    // validated runtime assets survive into the next iteration.
    NSMutableDictionary<NSData *,id> *images = [NSMutableDictionary new];
    for (NSString *key in rigRows) @autoreleasepool {
        NSDictionary *row = Dictionary(rigRows[key]);
        if (!LocalName(key) || !row || (row[@"family"] && !LocalName(row[@"family"]))) return nil;
        NSDictionary *data = PinnedPlist(folder,row,64*1024*1024);
        if(compact&&(!Sha(row[@"sourceRigSHA256"])||![row[@"sourceRigSHA256"] isEqual:data[@"sourceRigSHA256"]]))return nil;
        SkeletalLocalRig *rig = [[SkeletalLocalRig alloc] initWithDocument:data compact:compact];
        if (!rig) { NSLog(@"Local skeletal pack: invalid rig %@",key); return nil; }
        rigs[key] = rig;
    }
    // A skeleton can be shared across cast families. Older manifests declare
    // a single family on the rig. Resolve it once while checking appearances.
    NSMutableDictionary *profileFamilies = [NSMutableDictionary dictionary];
    for (NSString *key in profileRows) @autoreleasepool {
        NSDictionary *row = Dictionary(profileRows[key]);
        if (!row || !LocalName(key) || !LocalName(row[@"rig"]) || !Number(row[@"height"])) return nil;
        SkeletalLocalRig *rig = rigs[row[@"rig"]];
        NSString *rigFamily = rigRows[row[@"rig"]][@"family"];
        NSString *family = row[@"family"] ?: rigFamily;
        if (!LocalName(family) || (rigFamily && ![rigFamily isEqual:family])) return nil;
        profileFamilies[key] = family;
        NSDictionary *doc = PinnedPlist(folder,row,32*1024*1024);
        SkeletalLocalProfile *profile = [[SkeletalLocalProfile alloc] initWithDocument:doc key:key rig:rig height:[row[@"height"] doubleValue] motionSet:row[@"motionSet"] compactSkin:compact && !comparison images:images];
        if (!profile) { NSLog(@"Local skeletal pack: invalid profile %@",key); return nil; }
        profiles[key] = profile;
    }
    for (NSString *appearance in appearances) {
        NSDictionary *row = Dictionary(appearances[appearance]);
        NSArray *variants = Array(row[@"variants"]);
        NSString *set = row[@"actionSet"], *family = row[@"family"];
        if (!row || !LocalName(appearance) || !LocalName(family) ||
            !variants.count || variants.count > 16 || (set && !LocalName(set))) return nil;
        for (id key in variants) {
            if (!LocalName(key)) return nil;
            SkeletalLocalProfile *profile = profiles[key];
            NSDictionary *clips = [profile.rig clipsForMotionSet:profile.motionSet actionSet:set];
            if (!profile || ![profileFamilies[key] isEqual:family] || !OrdinaryClips(clips)) {
                NSLog(@"Local skeletal pack: missing %@ clip/model family for %@",key,appearance);
                return nil;
            }
        }
    }
    if ((self = [super init])) {
        _rigs = rigs.copy;
        _profiles = profiles.copy;
        _appearances = appearances.copy;
        _comparisonOnly = comparison;
        NSLog(@"Local skeletal pack: %lu validated profiles, %lu shared rigs, %@",
              (unsigned long)profiles.count,(unsigned long)rigs.count,comparison?@"comparison only":@"complete");
    }
    return self;
}
- (NSUInteger)retainedSkinInfluenceBytes {
    NSUInteger n=0;
    for (NSString *key in _profiles) n+=_profiles[key].influenceBytes;
    return n;
}
- (NSArray<NSString *> *)appearanceKeys { return [_appearances.allKeys sortedArrayUsingSelector:@selector(compare:)]; }
- (BOOL)matchesAppearance:(NSString *)appearance variants:(NSArray<NSString *> *)variants rig:(NSString *)rig {
    SkeletalLocalRig *expected = _rigs[rig];
    if (!expected || ![_appearances[appearance][@"variants"] isEqual:variants]) return NO;
    for (NSString *model in variants) {
        if (_profiles[model].rig != expected) return NO;
    }
    return YES;
}
- (BOOL)validateAppearance:(NSString *)appearance family:(NSString *)family requiredClips:(NSArray<NSString *> *)required {
    NSDictionary *row=_appearances[appearance];
    if (!row || (family && ![row[@"family"] isEqual:family])) return NO;
    for (NSString *key in row[@"variants"]) {
        SkeletalLocalProfile *profile=_profiles[key];
        NSDictionary *clips=[profile.rig clipsForMotionSet:profile.motionSet actionSet:row[@"actionSet"]];
        if (!OrdinaryClips(clips)) return NO;
        for (NSString *semantic in required) {
            SkeletalOffsetClip *clip=clips[semantic];
            if (!clip || clip.looping || clip.distanceMetresPerCycle>0) return NO;
        }
    }
    return YES;
}
- (SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance variant:(NSUInteger)variant
                                         identity:(NSString *)identity heightOverride:(NSNumber *)height presented:(BOOL)presented
                                     groundMotion:(id<SkeletalLocalGroundMotion>)motion {
    NSDictionary *row=_appearances[appearance];NSArray *variants=row[@"variants"];
    if (!variants.count) return nil;
    SkeletalLocalProfile *profile=_profiles[variants[variant%variants.count]];
    NSDictionary *clips=[profile.rig clipsForMotionSet:profile.motionSet actionSet:row[@"actionSet"]];
    return [[SkeletalLocalCharacter alloc] initWithProfile:profile clips:clips identity:identity
                                            targetHeight:height ? height.doubleValue : profile.height presented:presented groundMotion:motion];
}
- (SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance variant:(NSUInteger)variant
                                         identity:(NSString *)identity targetHeight:(double)height {
    return [self characterForAppearance:appearance variant:variant identity:identity heightOverride:@(height) presented:YES groundMotion:nil];
}
- (SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance variant:(NSUInteger)variant
                                         identity:(NSString *)identity {
    return [self characterForAppearance:appearance variant:variant identity:identity presented:YES];
}
- (SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance variant:(NSUInteger)variant
                                         identity:(NSString *)identity presented:(BOOL)presented {
    return [self characterForAppearance:appearance variant:variant identity:identity presented:presented groundMotion:nil];
}
- (SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance variant:(NSUInteger)variant
                                         identity:(NSString *)identity presented:(BOOL)presented
                                     groundMotion:(id<SkeletalLocalGroundMotion>)motion {
    return [self characterForAppearance:appearance variant:variant identity:identity heightOverride:nil presented:presented groundMotion:motion];
}
@end

static void EnumerateSupport(SkeletalLocalProfile *profile, NSUInteger joint, SkeletalSupportVisit visit) {
    NSData *indices=profile.supportVertices;
    const uint16_t *vertices=indices.bytes;
    SkeletalOffsetSkin *skin=profile.skin;
    const uint32_t *starts=skin.starts.bytes;
    const FSSkinInfluence16 *small=skin.ranges ? skin.records.bytes : NULL;
    const FSSkinInfluence32 *full=small ? NULL : skin.records.bytes;
    for (NSUInteger k=0; k<indices.length/sizeof(uint16_t); ++k) {
        uint16_t i=vertices[k];
        float weight=0;
        for (uint32_t j=starts[i]; j<starts[i+1]; ++j) {
            if ((small ? small[j].bone : full[j].bone)==joint)
                weight+=small ? small[j].weight : full[j].weight;
        }
        visit(i,weight);
    }
}

// Give a motion the undeformed shoes, before it has posed anything.
static BOOL BindMotion(SkeletalLocalProfile *profile, id<SkeletalLocalGroundMotion> motion) {
    SkeletalOffsetRig *rig=profile.rig.rig;
    if (!isfinite(profile.bindSupport.floorY) ||
        ![motion bindRig:rig basis:profile.basis support:profile.bindSupport]) return NO;
    if (![motion respondsToSelector:@selector(bindSkin:support:)]) return YES;
    NSData *positions, *normals;
    if (![profile.skin evaluate:rig.bindWorld positions:&positions normals:&normals]) return NO;
    return [motion bindSkin:positions support:^(NSUInteger joint, SkeletalSupportVisit visit) {
        EnumerateSupport(profile,joint,visit);
    }];
}

@implementation SkeletalLocalCharacter {
    SkeletalLocalProfile *_profile;
    SkeletalOffsetPlayback *_animation;
    SCNNode *_node;
    BOOL _visible;
    double _scale;
    NSString *_identity;
    NSArray<SCNMaterial *> *_materials;
    NSData *_drawnPose;
    id<MTLBuffer> _vertexBuffer;
    float _supportY;
    BOOL _onFoot;
    BOOL _direct, _directMode;
    SkeletalLocalDirectDrawData *_directData;
    NSMutableSet<NSString *> *_missingActions;
}
@synthesize node = _node;
- (void)enumerateSupportForJoint:(NSUInteger)joint usingBlock:(SkeletalSupportVisit)visit {
    EnumerateSupport(_profile,joint,visit);
}
- (double)height { return _profile.height * _scale; }
- (instancetype)initWithProfile:(SkeletalLocalProfile *)profile clips:(NSDictionary *)clips
                        identity:(NSString *)identity targetHeight:(double)height presented:(BOOL)presented
                    groundMotion:(id<SkeletalLocalGroundMotion>)motion {
    if (!profile || !clips || !isfinite(height) || height<1.4 || height>2.2) return nil;
    double scale = height/profile.height;
    if (motion && !BindMotion(profile,motion)) return nil;
    SkeletalOffsetPlayback *animation = [[SkeletalOffsetPlayback alloc] initWithRig:profile.rig.rig
        clips:clips identity:identity scale:scale groundMotion:motion];
    if (!animation) return nil;
    if ((self = [super init])) {
        _profile = profile;
        _animation = animation;
        _identity = identity.copy;
        _scale = scale;
        _onFoot = YES;
        _visible = presented;
        _missingActions = [NSMutableSet set];
        if (presented && ![self resumePresentation]) return nil;
    }
    return self;
}
- (BOOL)suspendPresentation {
    if (_direct) {
        _direct=NO;
        _directData=nil;
        _vertexBuffer=nil;
        _drawnPose=nil;
        return YES;
    }
    if (!_node) return NO;
    [_node removeFromParentNode];
    _node=nil;
    _materials=nil;
    _vertexBuffer=nil;
    _direct=NO;
    _directData=nil;
    _drawnPose=nil;
    return YES;
}
- (float)placementY {
    if (!_onFoot || (_animation.procedural && !_animation.transitioning)) return 0;
    return LocomotionSoleOffset(_supportY,_animation.groundContactWeight,_scale);
}
- (void)selectDirectPresentation { _directMode=YES; }
- (BOOL)beginDirectPresentation {
    if (_direct) return YES;
    if (_node || !_profile.batch) return NO;
    _vertexBuffer = [_profile newVertexBuffer];
    if (!_vertexBuffer || ![_profile encodePose:_animation.worldPose into:_vertexBuffer supportY:&_supportY]) {
        _vertexBuffer = nil;
        return NO;
    }
    SkeletalLocalDirectDrawData *data = [SkeletalLocalDirectDrawData new];
    data.vertexBuffer = _vertexBuffer;
    data.vertexCount = _profile.directVertexCount;
    data.staticVertexData = _profile.directStaticVertexData;
    data.staticVertexStride = _profile.directStaticVertexStride;
    data.colorsAreUnorm8 = _profile.directColorsAreUnorm8;
    data.elements = _profile.directElements;
    data.worldPose = _animation.worldPose;
    data.scale = _scale;
    data.supportY = _supportY;
    data.placementY = self.placementY;
    data.shadowPose = self;
    _directData = data;
    _direct = YES;
    _drawnPose = _animation.worldPose;
    return YES;
}
- (SkeletalLocalDirectDrawData *)directDrawData { return _direct ? _directData : nil; }
- (void)placeOnGround {
    // The parent owns terrain height and facing. Only place the visual in
    // that frame. Free-flight cycles may lift off; seat and action anchors
    // never inherit a correction from a previous locomotion sample.
    simd_float3 position = _node.simdPosition;
    float y = self.placementY;
    if (position.y != y) { position.y = y; _node.simdPosition = position; }
}
- (BOOL)resumePresentation {
    if (_node) return NO;
    if (_directMode) return [self beginDirectPresentation];
    // Each mounted lease owns independent materials. Light-grid uniforms
    // are reapplied by the current world, never retained from the old map.
    NSArray *owned=[_profile makeActorMaterialSlots];
    NSData *pose=_animation.worldPose;
    SCNGeometry *geometry;
    if (_profile.batch) {
        _vertexBuffer = [_profile newVertexBuffer];
        if (!_vertexBuffer || ![_profile encodePose:pose into:_vertexBuffer supportY:&_supportY]) return NO;
        geometry = [_profile geometryForBuffer:_vertexBuffer materials:owned];
    } else {
        geometry = [_profile geometry:pose materials:owned supportY:&_supportY];
    }
    if (!geometry) return NO;
    _materials=owned;
    _node=[SCNNode nodeWithGeometry:geometry];
    _node.name=@"Skeletal:character:external";
    _node.simdScale=(simd_float3){_scale,_scale,_scale};
    [self placeOnGround];
    _node.hidden=!_visible;
    _drawnPose=pose;
    return YES;
}
- (NSArray<SCNMaterial *> *)materials { return _materials; }
- (NSArray<NSString *> *)posedJointNames { return _profile.rig.rig.names; }
- (BOOL)copyPosedJointPositions:(simd_float3 *)positions capacity:(NSUInteger)capacity {
    NSData *pose = _animation.worldPose;
    return [_profile copyJointPositionsFromPose:pose scale:_scale into:positions capacity:capacity];
}
- (int)footContacts { return (int)_animation.footContacts; }
- (void)setVisible:(BOOL)visible { _visible = visible; }
- (BOOL)applyRequest:(SkeletalMotionRequest)action deltaTime:(double)dt {
    if (!_node && !_direct && _visible) return NO;
    if (![_animation applyRequest:action deltaTime:dt evaluatePose:_visible]) {
        NSString *semantic = action.semantic ?: @"invalid";
        if (![_missingActions containsObject:semantic]) {
            [_missingActions addObject:semantic];
            NSLog(@"Local skeletal character %@ (%@): unsupported action %@",_identity,_profile.key,semantic);
        }
        // Comparison packs may deliberately contain only locomotion. A
        // missing action is visible to the caller, never an old body swap.
        _node.hidden = YES;
        return NO;
    }
    _onFoot = action.ground && (action.clock==SkeletalMotionClockTime || action.clock==SkeletalMotionClockDistance);
    _node.hidden = !_visible;
    if (!_visible) return YES;
    NSData *pose = _animation.worldPose;
    if (![pose isEqual:_drawnPose]) {
        if (_direct) {
            if (![_profile encodePose:pose into:_vertexBuffer supportY:&_supportY]) return NO;
            _directData.worldPose = pose;
            _directData.supportY = _supportY;
            _directData.placementY = self.placementY;
        } else if (_vertexBuffer) {
            if (![_profile encodePose:pose into:_vertexBuffer supportY:&_supportY]) { _node.hidden = YES; return NO; }
        } else {
            SCNGeometry *geometry = [_profile geometry:pose materials:_materials supportY:&_supportY];
            if (!geometry) { _node.hidden = YES; return NO; }
            _node.geometry = geometry;
        }
        _drawnPose = pose;
    }
    if (_direct)
        _directData.placementY = self.placementY;
    if (_node) [self placeOnGround];
    return YES;
}
- (NSDictionary *)animationReceipt {
    return @{@"provider":@"external",@"procedural":@(_animation.procedural),@"model":_profile.key,@"motionSet":_profile.motionSet?:@"default",@"semantic":_animation.semantic?:@"",
        @"phase":@(_animation.sourcePhase),@"blend":@(_animation.blendFraction),
        @"outgoing":_animation.outgoingSemantic?:@"",@"outgoingPhase":@(_animation.outgoingPhase),
        @"transitioning":@(_animation.transitioning),@"footContacts":@(_animation.footContacts),
        @"supportY":@(_supportY),@"placementY":@(_node ? _node.simdPosition.y : self.placementY),
        @"groundContactWeight":@(_animation.groundContactWeight),
        @"worldPose":_animation.worldPose,@"visible":@((_node || _direct) && _visible && (!_node || !_node.hidden))};
}
- (double)verticalMotionDuration:(NSString *)semantic {
    return [_animation verticalMotionDuration:semantic];
}
@end
