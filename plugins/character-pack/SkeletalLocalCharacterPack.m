#import "SkeletalLocalCharacterPack.h"
#import "SkeletalCharacterMotion.h"
#import <TargetConditionals.h>

#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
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

@interface SkeletalLocalRig : NSObject
@property(nonatomic,readonly) SkeletalOffsetRig *rig;
@property(nonatomic,readonly) NSString *family;
@property(nonatomic,readonly) NSDictionary<NSString *, SkeletalOffsetClip *> *clips;
@property(nonatomic,readonly) NSDictionary<NSString *, NSDictionary<NSString *,SkeletalOffsetClip *> *> *sets;
@property(nonatomic,readonly) NSDictionary<NSString *, NSDictionary<NSString *,SkeletalOffsetClip *> *> *motionSets;
- (instancetype)initWithDocument:(NSDictionary *)document family:(NSString *)family;
- (NSDictionary<NSString *,SkeletalOffsetClip *> *)clipsForMotionSet:(NSString *)motion actionSet:(NSString *)action;
@end
static NSDictionary *DecodeClips(SkeletalOffsetRig *rig, NSDictionary *rows) {
    if (!rows || rows.count > 96) return nil;
    NSMutableDictionary *clips = [NSMutableDictionary dictionary];
    for (NSString *semantic in rows) {
        if (!LocalName(semantic)) return nil;
        SkeletalOffsetClip *clip = [[SkeletalOffsetClip alloc] initWithSemantic:semantic rig:rig record:rows[semantic]];
        if (!clip) return nil;
        clips[semantic] = clip;
    }
    return clips.copy;
}
@implementation SkeletalLocalRig {
    NSMutableDictionary<NSString *,NSDictionary *> *_resolvedSets;
}
- (instancetype)initWithDocument:(NSDictionary *)doc family:(NSString *)family {
    if (!doc || !LocalName(family)) return nil;
    SkeletalOffsetRig *rig = [[SkeletalOffsetRig alloc] initWithNames:doc[@"names"] parents:doc[@"parents"] bindWorld:doc[@"bindWorld"]];
    NSDictionary *clips = rig ? DecodeClips(rig, Dictionary(doc[@"clips"])) : nil;
    if (!clips[@"idle"] || !clips[@"walk"] || !clips[@"run"]) return nil;
    NSDictionary *sets = doc[@"actionSets"] ? Dictionary(doc[@"actionSets"]) : @{};
    if (!sets || sets.count > 32) return nil;
    NSMutableDictionary *decoded = [NSMutableDictionary dictionary];
    for (NSString *key in sets) {
        if (!LocalName(key)) return nil;
        NSDictionary *overrides = DecodeClips(rig, Dictionary(sets[key]));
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
        NSDictionary *overrides = DecodeClips(rig,Dictionary(motions[key]));
        if (!overrides.count || ![[NSSet setWithArray:overrides.allKeys] isSubsetOfSet:ordinary]) return nil;
        decodedMotion[key]=overrides;
    }
    if ((self = [super init])) {
        _rig = rig;
        _family = family.copy;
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
// Keep the verified encoded source, not a decoded raster, in the pack's
// immutable asset graph. A mounted template/actor owns the actual NSImage;
// identical local source bytes can reuse it for as long as that owner lives.
static NSImage *DecodeRaster(NSData *bytes) {
    NSImage *image=[[NSImage alloc] initWithData:bytes];
    return image && image.size.width>0 && image.size.height>0 ? image : nil;
}
@interface SkeletalLocalRaster : NSObject
@property(nonatomic,readonly) NSData *encoded;
- (nullable instancetype)initWithEncodedBytes:(NSData *)bytes;
- (nullable NSImage *)image;
@end
@implementation SkeletalLocalRaster {
    NSData *_encoded;
    __weak NSImage *_liveImage;
}
- (instancetype)initWithEncodedBytes:(NSData *)bytes {
    if (!Bytes(bytes) || !bytes.length || bytes.length>16*1024*1024) return nil;
    // Detach the one canonical encoded snapshot from the parsed packet's
    // storage. An immutable NSData copy can otherwise alias mapped bytes.
    NSData *encoded=[NSData dataWithBytes:bytes.bytes length:bytes.length];
    // Every distinct source must pass the same native image/extent admission
    // check before a pack is valid, including unselected dormant profiles.
    // Only the encoded immutable source survives this validation pool.
    @autoreleasepool { if (!DecodeRaster(encoded)) return nil; }
    if ((self=[super init])) _encoded=encoded;
    return self;
}
- (NSImage *)image {
    @synchronized(self) {
        NSImage *image=_liveImage;
        if (!image) {
            image=DecodeRaster(_encoded);
            _liveImage=image;
        }
        return image;
    }
}
@end

// A recipe has only the previously validated immutable material settings
// and canonical encoded image reference. No SceneKit template or decoded
// raster is needed until a live character requests this profile.
@interface SkeletalLocalMaterialRecipe : NSObject
- (nullable instancetype)initWithElement:(NSDictionary *)element rasters:(NSMutableDictionary<NSData *,SkeletalLocalRaster *> *)rasters;
- (nullable SCNMaterial *)material;
@end
@implementation SkeletalLocalMaterialRecipe {
    NSColor *_color;
    SkeletalLocalRaster *_raster;
    BOOL _doubleSided,_blend;
}
- (instancetype)initWithElement:(NSDictionary *)element rasters:(NSMutableDictionary<NSData *,SkeletalLocalRaster *> *)rasters {
    NSArray *c=Array(element[@"color"]);
    if (element[@"color"] && (c.count!=3 || !Number(c[0]) || !Number(c[1]) || !Number(c[2]))) return nil;
    NSColor *color=NSColor.whiteColor;
    if (c.count==3) {
        for (NSNumber *v in c) if (v.doubleValue<0 || v.doubleValue>255) return nil;
        color=[NSColor colorWithRed:[c[0] doubleValue]/255 green:[c[1] doubleValue]/255 blue:[c[2] doubleValue]/255 alpha:1];
    }
    NSData *image=element[@"imageBytes"];
    SkeletalLocalRaster *raster=nil;
    if (image) {
        if (!Bytes(image) || !image.length || image.length>16*1024*1024) return nil;
        // Exact encoded bytes, not a filename, dimension or short hash,
        // canonicalize one source per pack. All distinct images still pass
        // native validation; no sampler, side or blend state is shared.
        raster=rasters[image];
        if (!raster) {
            raster=[[SkeletalLocalRaster alloc]initWithEncodedBytes:image];
            if (!raster) return nil;
            rasters[raster.encoded]=raster;
        }
    }
    id side=element[@"doubleSided"];
    if (side && ![side respondsToSelector:@selector(boolValue)]) return nil;
    if ((self=[super init])) {
        _color=color;_raster=raster;
        _doubleSided=[side boolValue];_blend=[element[@"alpha"] isEqual:@"blend"];
    }
    return self;
}
- (SCNMaterial *)material {
    // Same native material construction, assignment order and exact image
    // decoder as the eager backend. A profile still shares its immutable
    // templates among associated actors; each actor copies mutable state.
    SCNMaterial *m=[SCNMaterial material];
    m.lightingModelName=SCNLightingModelLambert;
    m.doubleSided=_doubleSided;
    m.diffuse.wrapS=m.diffuse.wrapT=SCNWrapModeClamp;
    m.diffuse.minificationFilter=m.diffuse.mipFilter=m.diffuse.magnificationFilter=SCNFilterModeLinear;
    m.diffuse.contents=_color;
    if (_raster) {
        NSImage *image=_raster.image;
        if (!image) return nil;
        m.diffuse.contents=image;
    }
    if (_blend) {
        m.transparencyMode=SCNTransparencyModeAOne;
        m.blendMode=SCNBlendModeAlpha;
        m.writesToDepthBuffer=NO;
    }
    return m;
}
@end

@interface SkeletalLocalProfile : NSObject
@property(nonatomic,readonly) NSString *key;
@property(nonatomic,readonly) SkeletalLocalRig *rig;
@property(nonatomic,readonly) double height;
@property(nonatomic,readonly,nullable) NSString *motionSet;
@property(nonatomic,readonly) SkeletalOffsetSkin *skin;
@property(nonatomic,readonly) NSArray<SCNGeometryElement *> *elements;
@property(nonatomic,readonly,nullable) NSArray<SCNMaterial *> *materials;
@property(nonatomic,readonly) NSArray<SCNGeometrySource *> *staticSources;
- (instancetype)initWithDocument:(NSDictionary *)doc key:(NSString *)key rig:(SkeletalLocalRig *)rig height:(double)height motionSet:(NSString *)motionSet rasters:(NSMutableDictionary<NSData *,SkeletalLocalRaster *> *)rasters;
- (SCNGeometry *)geometry:(NSData *)pose materials:(NSArray<SCNMaterial *> *)materials;
@end
@implementation SkeletalLocalProfile {
    NSArray<SkeletalLocalMaterialRecipe *> *_materialRecipes;
    // This cache never creates a process/session-retained raster. Actor
    // wrappers hold the array exactly while a profile is actually mounted.
    __weak NSArray<SCNMaterial *> *_liveMaterials;
}
- (instancetype)initWithDocument:(NSDictionary *)doc key:(NSString *)key rig:(SkeletalLocalRig *)rig height:(double)height motionSet:(NSString *)motionSet rasters:(NSMutableDictionary<NSData *,SkeletalLocalRaster *> *)rasters {
    NSUInteger n, triangleCount;
    if (!doc || !rig || !LocalName(key) || !isfinite(height) || height < 1.4 || height > 2.2 ||
        (motionSet && (!LocalName(motionSet) || !rig.motionSets[motionSet])) ||
        ![doc[@"privateLocalOnly"] isEqual:@YES] || ![doc[@"names"] isEqual:rig.rig.names] ||
        ![doc[@"parents"] isEqual:rig.rig.parents] || ![doc[@"bindWorldSHA256"] isEqual:Digest(rig.rig.bindWorld)] ||
        !Integer(doc[@"vertexCount"],50000,&n) || !n || !Integer(doc[@"triangleCount"],100000,&triangleCount) ||
        !triangleCount || !FloatStream(doc[@"uv"], n*2) ||
        (doc[@"colors"] && !FloatStream(doc[@"colors"], n*4))) return nil;
    SkeletalOffsetSkin *skin = [[SkeletalOffsetSkin alloc] initWithRig:rig.rig starts:doc[@"starts"] records:doc[@"records"]
                                                        basis:doc[@"rawToScene"] vertexCount:n];
    NSArray *rows = Array(doc[@"elements"]);
    if (!skin || !rows.count || rows.count > 128) return nil;
    NSMutableArray *elements = [NSMutableArray array], *recipes = [NSMutableArray array];
    NSUInteger triangles = 0;
    for (NSDictionary *row in rows) {
        if (!Dictionary(row)) return nil;
        NSData *bytes = row[@"triangles"];
        if (!Bytes(bytes) || !bytes.length || bytes.length % 12) return nil;
        NSUInteger count = bytes.length / 4;
        const uint8_t *indices = bytes.bytes;
        for (NSUInteger i = 0; i < count; ++i) {
            uint32_t value;
            memcpy(&value,indices+i*sizeof(value),sizeof(value));
            if (value >= n) return nil;
        }
        triangles += count / 3;
        SkeletalLocalMaterialRecipe *recipe=[[SkeletalLocalMaterialRecipe alloc]initWithElement:row rasters:rasters];
        if (!recipe) return nil;
        SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:bytes
            primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:count/3 bytesPerIndex:4];
        [elements addObject:element];
        [recipes addObject:recipe];
    }
    if (triangles != triangleCount) return nil;
    NSData *positions = nil, *normals = nil;
    if (![skin evaluate:rig.rig.bindWorld positions:&positions normals:&normals]) return nil;
    if ((self = [super init])) {
        _key = key.copy;
        _rig = rig;
        _height = height;
        _motionSet = motionSet.copy;
        _skin = skin;
        _elements = elements.copy;
        _materialRecipes = recipes.copy;
        NSMutableArray *streams = [NSMutableArray arrayWithObject:Stream(doc[@"uv"],SCNGeometrySourceSemanticTexcoord,n,2)];
        if (doc[@"colors"]) [streams addObject:Stream(doc[@"colors"],SCNGeometrySourceSemanticColor,n,4)];
        _staticSources = streams.copy;
    }
    return self;
}
- (NSArray<SCNMaterial *> *)materials {
    @synchronized(self) {
        NSArray<SCNMaterial *> *templates=_liveMaterials;
        if (!templates) {
            NSMutableArray<SCNMaterial *> *built=[NSMutableArray arrayWithCapacity:_materialRecipes.count];
            for (SkeletalLocalMaterialRecipe *recipe in _materialRecipes) {
                SCNMaterial *material=recipe.material;
                if (!material) return nil;
                [built addObject:material];
            }
            templates=built.copy;
            _liveMaterials=templates;
        }
        return templates;
    }
}
- (SCNGeometry *)geometry:(NSData *)pose materials:(NSArray<SCNMaterial *> *)materials {
    NSData *positions = nil, *normals = nil;
    if (![_skin evaluate:pose positions:&positions normals:&normals]) return nil;
    NSUInteger n = _skin.vertexCount;
    NSMutableArray *sources = [NSMutableArray arrayWithObjects:
        Stream(positions,SCNGeometrySourceSemanticVertex,n,3),
        Stream(normals,SCNGeometrySourceSemanticNormal,n,3),nil];
    [sources addObjectsFromArray:_staticSources];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:_elements];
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
@property(nonatomic,readonly) NSDictionary<NSString *, SkeletalLocalProfile *> *profiles;
@property(nonatomic,readonly) NSDictionary *appearances;
@end
@interface SkeletalLocalCharacter ()
- (instancetype)initWithProfile:(SkeletalLocalProfile *)profile clips:(NSDictionary *)clips
                        identity:(NSString *)identity targetHeight:(double)height;
@end
@implementation SkeletalLocalPack
- (instancetype)initWithURL:(NSURL *)url {
    NSURL *file = url.URLByResolvingSymlinksInPath;
    NSNumber *size = nil;
    if (![file getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] || size.unsignedLongLongValue > 256*1024) return nil;
    NSData *bytes = [NSData dataWithContentsOfURL:file];
    NSDictionary *m = bytes ? Dictionary([NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL]) : nil;
    if (![m[@"schema"] isEqual:@2] || ![m[@"privateLocalOnly"] isEqual:@YES]) return nil;
    if (m[@"comparisonOnly"] && !Flag(m[@"comparisonOnly"])) return nil;
    BOOL comparison = [m[@"comparisonOnly"] boolValue];
    NSDictionary *rigRows = Dictionary(m[@"rigs"]), *profileRows = Dictionary(m[@"profiles"]), *appearances = Dictionary(m[@"appearances"]);
    if (!rigRows.count || rigRows.count > 16 || !profileRows.count || profileRows.count > 256 || !appearances.count) return nil;
    NSURL *folder = file.URLByDeletingLastPathComponent;
    NSMutableDictionary *rigs = [NSMutableDictionary dictionary], *profiles = [NSMutableDictionary dictionary];
    // The pinned plist and validation scratch are temporary per record; only
    // validated runtime assets survive into the next iteration.
    NSMutableDictionary<NSData *,SkeletalLocalRaster *> *rasters = [NSMutableDictionary new];
    for (NSString *key in rigRows) @autoreleasepool {
        NSDictionary *row = Dictionary(rigRows[key]);
        if (!LocalName(key) || !row) return nil;
        NSDictionary *data = PinnedPlist(folder,row,64*1024*1024);
        SkeletalLocalRig *rig = [[SkeletalLocalRig alloc] initWithDocument:data family:row[@"family"]];
        if (!rig) { NSLog(@"Local skeletal pack: invalid rig %@",key); return nil; }
        rigs[key] = rig;
    }
    for (NSString *key in profileRows) @autoreleasepool {
        NSDictionary *row = Dictionary(profileRows[key]);
        if (!row || !LocalName(key) || !LocalName(row[@"rig"]) || !Number(row[@"height"])) return nil;
        SkeletalLocalRig *rig = rigs[row[@"rig"]];
        NSDictionary *doc = PinnedPlist(folder,row,32*1024*1024);
        SkeletalLocalProfile *profile = [[SkeletalLocalProfile alloc] initWithDocument:doc key:key rig:rig height:[row[@"height"] doubleValue] motionSet:row[@"motionSet"] rasters:rasters];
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
            if (!profile || ![profile.rig.family isEqual:family] || !OrdinaryClips(clips)) {
                NSLog(@"Local skeletal pack: missing %@ clip/model family for %@",key,appearance);
                return nil;
            }
        }
    }
    if ((self = [super init])) {
        _profiles = profiles.copy;
        _appearances = appearances.copy;
        _comparisonOnly = comparison;
        NSLog(@"Local skeletal pack: %lu validated profiles, %lu shared rigs, %@",
              (unsigned long)profiles.count,(unsigned long)rigs.count,comparison?@"comparison only":@"complete");
    }
    return self;
}
- (NSArray<NSString *> *)appearanceKeys { return [_appearances.allKeys sortedArrayUsingSelector:@selector(compare:)]; }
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
                                             identity:(NSString *)identity targetHeight:(double)height {
    NSDictionary *row=_appearances[appearance];NSArray *variants=row[@"variants"];
    if (!variants.count) return nil;
    SkeletalLocalProfile *profile=_profiles[variants[variant%variants.count]];
    NSDictionary *clips=[profile.rig clipsForMotionSet:profile.motionSet actionSet:row[@"actionSet"]];
    return [[SkeletalLocalCharacter alloc]initWithProfile:profile clips:clips identity:identity targetHeight:height];
}
@end

@implementation SkeletalLocalCharacter {
    SkeletalLocalProfile *_profile;
    SkeletalOffsetPlayback *_animation;
    SCNNode *_node;
    BOOL _visible;
    NSString *_identity;
    // A live actor owns its profile's immutable template set in addition to
    // the independent mutable per-actor material copies. The profile only
    // has a weak reference; the final mounted actor releases both.
    NSArray<SCNMaterial *> *_materialTemplates;
    NSArray<SCNMaterial *> *_materials;
    NSData *_drawnPose;
    NSMutableSet<NSString *> *_missingActions;
}
@synthesize node = _node;
- (instancetype)initWithProfile:(SkeletalLocalProfile *)profile clips:(NSDictionary *)clips
                        identity:(NSString *)identity targetHeight:(double)height {
    if (!profile || !clips || !isfinite(height) || height<1.4 || height>2.2) return nil;
    double scale = height/profile.height;
    SkeletalOffsetPlayback *animation = [[SkeletalOffsetPlayback alloc] initWithRig:profile.rig.rig clips:clips identity:identity scale:scale];
    // One stable independent material set per actor. Dynamic light-grid
    // sampling can update these without cross-actor changes or losing the
    // shader on subsequent exact skinned geometry updates.
    NSArray<SCNMaterial *> *templates=profile.materials;
    if (templates.count!=profile.elements.count) return nil;
    NSMutableArray *materials=[NSMutableArray arrayWithCapacity:templates.count];
    for(SCNMaterial *material in templates)[materials addObject:material.copy];
    SCNGeometry *geometry = animation ? [profile geometry:animation.worldPose materials:materials] : nil;
    if (!geometry) return nil;
    if ((self = [super init])) {
        _profile = profile;
        _animation = animation;
        _identity = identity.copy;
        _materialTemplates=templates;
        _materials = materials.copy;
        _node = [SCNNode nodeWithGeometry:geometry];
        _node.name = @"Skeletal:character:external";
        _node.simdScale = (simd_float3){scale,scale,scale};
        _drawnPose = animation.worldPose;
        _visible = YES;
        _missingActions = [NSMutableSet set];
    }
    return self;
}
- (NSArray<SCNMaterial *> *)materials { return _materials; }
- (int)footContacts { return (int)_animation.footContacts; }
- (void)setVisible:(BOOL)visible { _visible = visible; }
- (BOOL)applyRequest:(SkeletalMotionRequest)action deltaTime:(double)dt {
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
    _node.hidden = !_visible;
    if (!_visible) return YES;
    NSData *pose = _animation.worldPose;
    if ([pose isEqual:_drawnPose]) return YES;
    SCNGeometry *geometry = [_profile geometry:pose materials:_materials];
    if (!geometry) { _node.hidden = YES; return NO; }
    _node.geometry = geometry;
    _drawnPose = pose;
    return YES;
}
- (NSDictionary *)animationReceipt {
    return @{@"provider":@"external",@"model":_profile.key,@"motionSet":_profile.motionSet?:@"default",@"semantic":_animation.semantic?:@"",
        @"phase":@(_animation.sourcePhase),@"blend":@(_animation.blendFraction),
        @"outgoing":_animation.outgoingSemantic?:@"",@"outgoingPhase":@(_animation.outgoingPhase),
        @"transitioning":@(_animation.transitioning),@"footContacts":@(_animation.footContacts),
        @"worldPose":_animation.worldPose,@"visible":@(_visible && !_node.hidden)};
}
@end
#endif
