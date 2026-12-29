#import "Harbor.h"
#import <ImageIO/ImageIO.h>
#import <Metal/Metal.h>
#import "SkeletalSceneMotion.h"
#import "HCharacterVisual.h"
#import "HCharacterAnimation.h"
#import "../../../sources/render/ReviewModels.h"

@interface HStockMotionTakes : NSObject
- (instancetype)initWithDirectory:(NSURL *)directory appearance:(NSString *)appearance family:(HMotionSet *)family skipMotion:(BOOL)skipMotion;
- (SkeletalSceneTake *)takeForSemantic:(NSString *)semantic;
@property(nonatomic, copy) NSDictionary<NSNumber *, SkeletalClip *> *typedClips;
@end

@interface HPersonRecipe : NSObject
@property(nonatomic, strong) SCNNode *templateNode;
@property(nonatomic, strong) SCNNode *clothMesh;
@property(nonatomic, strong) SCNGeometry *clothGeometry;
@property(nonatomic, strong) SCNMaterialProperty *clothMask;
@property(nonatomic, strong) HStockMotionTakes *motionTakes;
@property(nonatomic) BOOL motionSkipped;
@property(nonatomic) float scale;
@property(nonatomic) NSUInteger clothVariant;
@end
@implementation HPersonRecipe
@end

static NSError *HCharacterError(NSInteger code) {
    return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:nil];
}

static void HStripTemplateAnimations(SCNNode *node) {
    for (NSString *key in node.animationKeys.copy) [node removeAnimationForKey:key];
    for (SCNNode *child in node.childNodes) HStripTemplateAnimations(child);
}

static NSArray<NSString *> *HClipSlots(void) {
    static NSArray<NSString *> *slots;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *names=[@[@"idle",@"walk",@"run",@"jump",@"punch"] mutableCopy];
        for(NSString *profile in HVehicleEntryProfiles())
            for(HCarSide side=HCarSideLeft;side<=HCarSideRight;++side)
                [names addObject:HVehicleTake(HCarEntryTake(side),profile)];
        for(NSString *profile in HVehicleSeatProfiles())
            for(NSString *base in @[@"seat-driver",@"seat-passenger"])
                [names addObject:HVehicleTake(base,profile)];
        [names addObject:@"bench"];
        slots=names.copy;
    });
    return slots;
}

static SkeletalClipLibrary *HAuthoredClipLibrary(void) {
    static SkeletalClipLibrary *library;
    static dispatch_once_t once;
    dispatch_once(&once,^{ library=[SkeletalClipLibrary new]; });
    return library;
}

static SkeletalClipLibrary *HStockClipLibrary(NSURL *people) {
    static SkeletalClipLibrary *library;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        // Resolve beside the selected motion manifest, never in another
        // game's pack. An explicit empty override selects the USDZ control.
        NSString *override=NSProcessInfo.processInfo.environment[@"HARBOR_STOCK_TRACKS_DIR"];
        if (override && !override.isAbsolutePath) return;
        NSURL *tracks=override ? [NSURL fileURLWithPath:override isDirectory:YES]
                               : [people URLByAppendingPathComponent:@"stock-tracks" isDirectory:YES];
        BOOL folder=NO;
        if ([NSFileManager.defaultManager fileExistsAtPath:tracks.path isDirectory:&folder] && folder)
            library=[[SkeletalClipLibrary alloc] initWithStockTracksDirectory:tracks];
    });
    return library;
}

static SkeletalClip *HUSDClip(NSString *slot, NSURL *url, NSError **error) {
    BOOL looping=[@[@"idle",@"walk",@"run"] containsObject:slot];
    // The recipe retains the registered clip; each actor samples its own
    // simulation timeline with independently owned animation tracks.
    return [HAuthoredClipLibrary() clipAtURL:url armature:@"Armature" looping:looping
        blendDuration:SkeletalMotionTransitionSeconds
        trackKey:[@"Harbor:locomotion:" stringByAppendingString:slot]
        usesPlayerClock:NO error:error];
}

static NSDictionary<NSNumber *,SkeletalClip *> *HLoadStockClips(SkeletalClipLibrary *library, NSURL *directory,
    NSString *appearance, HMotionSet *family, NSError **error) {
    if (!library) return nil;
    BOOL player=[appearance isEqual:@"player"];
    NSMutableDictionary *clips=[NSMutableDictionary dictionary];
    NSArray<NSString *> *slots=HClipSlots();
    for (NSUInteger index=0; index<slots.count; ++index) {
        NSString *slot=slots[index];
        if (!player && [slot isEqual:@"jump"]) continue;
        HBenchMotion *bench=[slot isEqual:@"bench"]?HBenchMotionForAppearance(appearance):nil;
        if ([slot isEqual:@"bench"] && !bench) continue;
        NSString *take=bench.take?:[family movement:slot].take ?: ([slot isEqual:@"idle"] ? family.idle : slot);
        NSURL *url=[directory URLByAppendingPathComponent:[take stringByAppendingPathExtension:@"usdz"]];
        BOOL looping=[@[@"idle",@"walk",@"run"] containsObject:slot];
        SkeletalClip *clip=[library clipAtURL:url armature:@"Armature" looping:looping
            blendDuration:SkeletalMotionTransitionSeconds trackKey:[@"Harbor:locomotion:" stringByAppendingString:slot]
            usesPlayerClock:NO error:error];
        if (!clip) return nil;
        clips[@(index)]=clip;
    }
    return clips.copy;
}

@implementation HStockMotionTakes {
    NSURL *_directory;
    NSString *_appearance;
    HMotionSet *_family;
    HBenchMotion *_bench;
    NSMutableDictionary<NSString *, SkeletalSceneTake *> *_takes;
    NSMutableSet<NSString *> *_failedTakes;
    BOOL _skipMotion;
}

- (instancetype)initWithDirectory:(NSURL *)directory appearance:(NSString *)appearance family:(HMotionSet *)family skipMotion:(BOOL)skipMotion {
    if ((self = [super init])) {
        _directory = directory;
        _appearance = [appearance copy];
        _family = family;
        _bench = HBenchMotionForAppearance(appearance);
        _takes = [NSMutableDictionary dictionary];
        _skipMotion = skipMotion;
    }
    return self;
}

- (SkeletalSceneTake *)takeForSemantic:(NSString *)semantic {
    if (_skipMotion) return nil;
    NSUInteger slot = [HClipSlots() indexOfObject:semantic];
    if (slot == NSNotFound || ([semantic isEqualToString:@"jump"] && ![_appearance isEqualToString:@"player"]) ||
        ([semantic isEqualToString:@"bench"] && !_bench)) return nil;
    @synchronized (self) {
        SkeletalSceneTake *take = _takes[semantic];
        if (take || [_failedTakes containsObject:semantic]) return take;
        HMovement *movement = [_family movement:semantic];
        BOOL idle = [semantic isEqualToString:@"idle"];
        NSString *name = [semantic isEqualToString:@"bench"] ? _bench.take : movement.take ?: (idle ? _family.idle : semantic);
        NSURL *url = [_directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"usdz"]];
        NSError *error = nil;
        SkeletalClip *clip = _typedClips[@(slot)] ?: HUSDClip(semantic, url, &error);
        if (!clip) {
            if (!_failedTakes) _failedTakes = [NSMutableSet set];
            [_failedTakes addObject:semantic];
            NSLog(@"Harbor character %@ motion %@: %@", _appearance, semantic,
                  error ?: HCharacterError(NSFileReadCorruptFileError));
            return nil;
        }
        NSUInteger strides=movement?movement.strides:1;
        SkeletalMotionTiming timing={clip.duration,movement?movement.metresPerSecond*clip.duration/strides:0,
            movement?movement.leftStance:0,strides,movement!=nil||idle};
        NSMutableArray *contacts=[NSMutableArray array];
        // Existing licensed wardrobe metadata specifies the left stance
        // and cadence; its audio contract has two contacts per cycle.
        if (movement) for (NSUInteger i=0;i<2*strides;i++) {
            double phase=timing.stancePhase+(double)i/(2*strides);
            [contacts addObject:@(phase-floor(phase))];
        }
        take=[[SkeletalSceneTake alloc]initWithSlot:slot
            clip:clip timing:timing contactPhases:[contacts sortedArrayUsingSelector:@selector(compare:)]];
        if (take) _takes[semantic] = take;
        else {
            if (!_failedTakes) _failedTakes = [NSMutableSet set];
            [_failedTakes addObject:semantic];
            NSLog(@"Harbor character %@ motion %@: %@", _appearance, semantic,
                  error ?: HCharacterError(NSFileReadCorruptFileError));
        }
        return take;
    }
}
@end

static HPersonRecipe *HLoadCharacter(NSString *appearance, NSError **error) {
    static NSURL *directory;
    static HMotionSet *motions;
    static NSError *libraryError;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSURL *root in HDataDirectories()) {
            NSURL *candidate = [root URLByAppendingPathComponent:@"people"];
            if ([NSFileManager.defaultManager fileExistsAtPath:[candidate URLByAppendingPathComponent:@"motions.json"].path]) {
                directory = candidate;
                break;
            }
        }
        if (directory) {
            NSError *error = nil;
            motions = [HMotionSet load:directory error:&error];
            libraryError = error;
        }
        else libraryError = HCharacterError(NSFileNoSuchFileError);
    });
    if (!motions) {
        *error = libraryError;
        return nil;
    }
    HMotionSet *family=[motions motionForAppearance:appearance];
    float height=[motions heightForAppearance:appearance];
    if (!family || height<=0) {*error=HCharacterError(NSFileReadCorruptFileError);return nil;}
    BOOL skipMotion=HReviewSkip(HReviewMotions);
    SkeletalClipLibrary *typedLibrary=skipMotion?nil:HStockClipLibrary(directory);
    NSDictionary<NSNumber *,SkeletalClip *> *clips=skipMotion?nil:HLoadStockClips(typedLibrary,directory,appearance,family,NULL);
    BOOL typed=clips!=nil;
    NSURL *model = [directory URLByAppendingPathComponent:[appearance stringByAppendingString:@".usdz"]];
    BOOL lean = HReviewExperiment("HARBOR_LEAN_RIG");
    NSDictionary *options = lean
        ? @{SCNSceneSourceAnimationImportPolicyKey: SCNSceneSourceAnimationImportPolicyDoNotPlay}
        : nil;
    SCNNode *templateNode = [SCNScene sceneWithURL:model options:options error:error].rootNode;
    if (!templateNode) return nil;
#if defined(HARBOR_EMPTY_MODELS)
    // Only the stock actor's atlas, leaving every other pass and HUD intact.
    if (HReviewExperiment("HARBOR_WHITE_CLOTH")) {
        [templateNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop) {
            for (SCNMaterial *material in (n.skinner.baseGeometry ?: n.geometry).materials)
                material.diffuse.contents=HReviewWhitePixel();
        }];
    }
#endif
    if (lean) HStripTemplateAnimations(templateNode);
    SCNNode *rig = [templateNode childNodeWithName:@"Armature" recursively:YES];
    if (![rig childNodeWithName:@"L_Foot" recursively:YES]) {
        *error = HCharacterError(NSFileReadCorruptFileError);
        return nil;
    }
    [templateNode enumerateChildNodesUsingBlock:^(SCNNode *part, BOOL *stop) {
        if (!part.skinner) return;
        SCNGeometry *mesh = part.skinner.baseGeometry ?: part.geometry;
        for (SCNMaterial *material in mesh.materials) SkeletalConfigureCharacterMaterial(material);
    }];
    if (typed && !SkeletalStockClipsFitArmature(clips.allValues,rig)) typed=NO;
    HPersonRecipe *recipe = [HPersonRecipe new];
    recipe.templateNode = templateNode;
    recipe.motionSkipped=skipMotion;
    recipe.motionTakes = [[HStockMotionTakes alloc] initWithDirectory:directory appearance:appearance family:family skipMotion:skipMotion];
    if (typed) recipe.motionTakes.typedClips=clips;
    recipe.scale = height / 1.88f;
    return recipe;
}

static NSDictionary *HClothPalette(NSURL **folder) {
    static NSURL *directory;
    static NSDictionary *looks;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSURL *root in HDataDirectories()) {
            NSURL *people=[root URLByAppendingPathComponent:@"people"];
            if (![NSFileManager.defaultManager fileExistsAtPath:[people URLByAppendingPathComponent:@"motions.json"].path]) continue;
            directory=[people URLByAppendingPathComponent:@"wardrobe-colors" isDirectory:YES];
            NSData *data=[NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"wardrobe-colors.json"]];
            id doc=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
            if ([doc isKindOfClass:NSDictionary.class] && [doc[@"version"] isEqual:@2] &&
                [doc[@"atlasSize"] isEqual:@256] && [doc[@"maskSize"] isEqual:@256] &&
                [doc[@"variantCount"] isEqual:@4] && [doc[@"looks"] isKindOfClass:NSDictionary.class])
                looks=[doc[@"looks"] copy];
            break; // Exactly the same original character library selected by HLoadCharacter.
        }
    });
    if (folder) *folder=directory;
    return looks;
}
static BOOL HClothNumbers(id values, NSUInteger count, float lo, float hi) {
    if (![values isKindOfClass:NSArray.class] || [values count]!=count) return NO;
    for (id value in values)
        if (![value isKindOfClass:NSNumber.class] || !isfinite([value doubleValue]) ||
            [value doubleValue]<lo || [value doubleValue]>hi) return NO;
    return YES;
}
static NSValue *HClothParameters(NSArray *top,NSArray *pants,NSArray *levels) {
    // SCNMatrix4's first two columns become the shader's float4 vectors.
    // Each holds one linear RGB target and its authored base luma.
    simd_float4x4 palette={.columns={
        {[top[0] floatValue],[top[1] floatValue],[top[2] floatValue],[levels[0] floatValue]},
        {[pants[0] floatValue],[pants[1] floatValue],[pants[2] floatValue],[levels[1] floatValue]},
        {0,0,0,0},{0,0,0,0}
    }};
    return [NSValue valueWithSCNMatrix4:SCNMatrix4FromMat4(palette)];
}
// The cloth shader samples only alpha. Keep the original URL as a
// fallback if the image or a filterable Metal texture is unavailable.
static id HClothMaskTexture(NSURL *url) {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if (!device) return url;
    CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
    if (!source) return url;
    CGImageRef image=CGImageSourceCreateImageAtIndex(source,0,NULL);
    CFRelease(source);
    if (!image) return url;
    size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image);
    if (width!=256 || height!=256) { CGImageRelease(image); return url; }
    NSMutableData *alpha=[NSMutableData dataWithLength:width*height];
    CGContextRef context=CGBitmapContextCreate(alpha.mutableBytes,width,height,8,width,NULL,kCGImageAlphaOnly);
    if (!context) { CGImageRelease(image); return url; }
    CGContextDrawImage(context,CGRectMake(0,0,width,height),image);
    CGContextRelease(context);
    CGImageRelease(image);
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatA8Unorm
        width:width height:height mipmapped:YES];
    desc.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> texture=[device newTextureWithDescriptor:desc];
    if (!texture) return url;
    [texture replaceRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0 withBytes:alpha.bytes bytesPerRow:width];
    // Generate the same mip chain as SceneKit. This is a one-time upload
    // per appearance, shared by all variants and actors. Publish the
    // texture only after its mip levels are ready for SceneKit's queue.
    id<MTLCommandQueue> queue=[device newCommandQueue];
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
    if (!blit) return url;
    [blit generateMipmapsForTexture:texture];
    [blit endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
    return commands.status==MTLCommandBufferStatusCompleted ? texture : url;
}

static NSString *const HClothShader =
    @"#pragma arguments\n"
    @"texture2d<float> dyeMask;\n"
    @"float4x4 dyePalette;\n"
    @"#pragma body\n"
    @"float2 uv=_surface.diffuseTexcoord;\n"
    // Native USD import already converts to top-origin diffuseTexcoord
    // (verified in a real SceneKit UV-classification capture). Clothing
    // is y=[0,336/512), shirt y=[0,168/512); never flip again. The hard
    // guard also prevents distant mips tinting a protected chart.
    @"if (uv.y >= 0.0 && uv.y < (336.0/512.0) && uv.x >= 0.0 && uv.x <= 1.0) {\n"
    @"    constexpr sampler dyes(filter::linear,mip_filter::linear,s_address::clamp_to_edge,t_address::clamp_to_edge);\n"
    @"    float weight=dyeMask.sample(dyes,uv).a;\n"
    @"    bool upper=uv.y<(168.0/512.0);\n"
    @"    float3 c=_surface.diffuse.rgb;\n"
    @"    float luma=dot(c,float3(0.2126,0.7152,0.0722));\n"
    @"    float4 palette=upper?dyePalette[0]:dyePalette[1];\n"
    @"    float base=palette.w;\n"
    @"    float3 target=palette.xyz;\n"
    @"    float shade=pow(clamp(luma/max(base,0.005),0.0,2.8),0.85);\n"
    @"    _surface.diffuse.rgb=mix(c,saturate(target*shade),weight);\n"
    @"}\n";

static HPersonRecipe *HClothRecipe(HPersonRecipe *base,NSString *appearance,NSUInteger variant) {
    NSURL *directory=nil;
    id data=HClothPalette(&directory)[appearance];
    if (![data isKindOfClass:NSDictionary.class]) return nil;
    NSArray *rows=[data[@"variants"] isKindOfClass:NSArray.class]?data[@"variants"]:nil;
    NSArray *levels=data[@"baseLuma"];
    NSString *maskName=[appearance stringByAppendingString:@"-cloth-mask.png"];
    if (rows.count!=4 || variant>=rows.count || variant==0 || !HClothNumbers(levels,2,.005f,1.f) ||
        ![data[@"mask"] isEqual:maskName]) return nil;
    id color=rows[variant];if (![color isKindOfClass:NSDictionary.class]) return nil;
    NSArray *top=color[@"top"],*pants=color[@"pants"];
    if (!HClothNumbers(top,3,0.f,1.f)||!HClothNumbers(pants,3,0.f,1.f)) return nil;
    // The base appearance owns the sampler. Only dye uniforms and material
    // bindings differ between the three alternative colourways.
    if (!base.clothMask) {
        NSURL *mask=[directory URLByAppendingPathComponent:maskName];
        if (![NSFileManager.defaultManager fileExistsAtPath:mask.path]) return nil;
        id contents;
        @autoreleasepool {
            contents=HReviewExperiment("HARBOR_WHITE_CLOTH") ? HReviewWhitePixel() : HClothMaskTexture(mask);
        }
        SCNMaterialProperty *dyeMask=[SCNMaterialProperty materialPropertyWithContents:contents];
        dyeMask.minificationFilter=SCNFilterModeLinear;
        dyeMask.magnificationFilter=SCNFilterModeLinear;
        dyeMask.mipFilter=SCNFilterModeLinear;
        dyeMask.wrapS=dyeMask.wrapT=SCNWrapModeClamp;
        base.clothMask=dyeMask;
    }
    // The variant owns a geometry/material recipe. Actor construction binds
    // that geometry to the new actor's bones from the same stock rig.
    __block SCNNode *body=nil;
    [base.templateNode enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop) {
        if (!node.skinner) return;
        if (body) {body=nil;*stop=YES;return;}
        body=node;
    }];
    if (!body) return nil;
    SCNGeometry *mesh=[body.skinner.baseGeometry ?: body.geometry copy];
    if (mesh.materials.count!=1) return nil;
    SCNMaterial *material=[mesh.firstMaterial copy];
    if (!material || material.shaderModifiers.count) return nil;
    material.shaderModifiers=@{SCNShaderModifierEntryPointSurface:HClothShader};
    [material setValue:base.clothMask forKey:@"dyeMask"];
    [material setValue:HClothParameters(top,pants,levels) forKey:@"dyePalette"];
    mesh.materials=@[material];
    HPersonRecipe *recipe=[HPersonRecipe new];
    recipe.templateNode=base.templateNode;recipe.motionTakes=base.motionTakes;recipe.motionSkipped=base.motionSkipped;
    recipe.clothMesh=body;recipe.clothGeometry=mesh;
    recipe.scale=base.scale;recipe.clothVariant=variant;
    return recipe;
}

@interface HSkinnedPerson ()
- (instancetype)initWithRecipe:(HPersonRecipe *)recipe;
@end

@implementation HStockCharacterRecipes {
    NSMutableDictionary<NSString *, HPersonRecipe *> *_recipes;
    NSMutableSet<NSString *> *_attempted;
}

- (instancetype)init {
    if ((self = [super init])) {
        _recipes = [NSMutableDictionary dictionary];
        _attempted = [NSMutableSet set];
    }
    return self;
}

- (HPersonRecipe *)recipeForAppearance:(NSString *)appearance variant:(NSUInteger)variant {
    if (HReviewExperiment("HARBOR_BASE_CLOTH")) variant=0;
    @synchronized (self) {
        if (![_attempted containsObject:appearance]) {
            [_attempted addObject:appearance];
            NSError *error = nil;
            HPersonRecipe *recipe = HLoadCharacter(appearance, &error);
            if (recipe) _recipes[appearance] = recipe;
            else NSLog(@"Harbor character %@: %@", appearance, error);
        }

        HPersonRecipe *base = _recipes[appearance];
        if (!base || !variant || variant > 3) return base;

        NSString *key = [NSString stringWithFormat:@"%@#%lu", appearance, (unsigned long)variant];
        if (![_attempted containsObject:key]) {
            [_attempted addObject:key];
            HPersonRecipe *dyed = HClothRecipe(base, appearance, variant);
            if (dyed) _recipes[key] = dyed;
        }
        // A missing optional palette uses the original appearance.
        return _recipes[key] ?: base;
    }
}

- (HSkinnedPerson *)characterWithAppearance:(NSString *)appearance
                              clothVariant:(NSUInteger)variant presented:(BOOL)presented {
    HPersonRecipe *recipe = [self recipeForAppearance:appearance variant:variant];
    if (!recipe) return nil;
    HSkinnedPerson *person = [[HSkinnedPerson alloc] initWithRecipe:recipe];
    if (presented && ![person resumePresentation]) return nil;
    return person;
}
@end

@implementation HSkinnedPerson {
    HPersonRecipe *_recipe;
    SCNNode *_skeleton;
    SkeletalScenePlayback *_motion;
    HStockCharacterRecipes *_standaloneRecipes;
}

+ (instancetype)make:(NSString *)appearance {
    return [self make:appearance identity:nil];
}
+ (instancetype)make:(NSString *)appearance identity:(NSString *)identity {
    return [self make:appearance clothVariant:HResidentClothVariant(identity)];
}
+ (instancetype)make:(NSString *)appearance clothVariant:(NSUInteger)variant {
    return [self make:appearance clothVariant:variant presented:YES];
}
+ (instancetype)make:(NSString *)appearance clothVariant:(NSUInteger)variant presented:(BOOL)presented {
    // Standalone previews share imports while their cast is alive.
    static __weak HStockCharacterRecipes *shared;
    HStockCharacterRecipes *recipes;
    @synchronized (HSkinnedPerson.class) {
        recipes = shared;
        if (!recipes) {
            recipes = [HStockCharacterRecipes new];
            shared = recipes;
        }
    }
    HPersonRecipe *recipe = [recipes recipeForAppearance:appearance variant:variant];
    if (!recipe) return nil;
    HSkinnedPerson *person = [[self alloc] initWithRecipe:recipe];
    if (!person || (presented && ![person resumePresentation])) return nil;
    person->_standaloneRecipes = recipes;
    return person;
}

- (instancetype)initWithRecipe:(HPersonRecipe *)recipe {
    if ((self = [super init])) {
        _recipe = recipe;
        HStockMotionTakes *takes = recipe.motionTakes;
        _motion = [[SkeletalScenePlayback alloc] initWithManualTakeResolver:^SkeletalSceneTake *(NSString *semantic) {
            return [takes takeForSemantic:semantic];
        } preloadedClips:takes.typedClips ?: @{} scale:recipe.scale];
        if (!_motion) return nil;
        _clothVariant=recipe.clothVariant;
        if (!_recipe.motionSkipped && ![self playAction:HCharacterActionForActor(nil) identity:@"unassigned" player:NO deltaTime:0]) return nil;
    }
    return self;
}

- (BOOL)resumePresentation {
    if (_node) return YES;
#if defined(HARBOR_EMPTY_MODELS)
    // Cold-process census. Keep the same recipes, actor timelines and roots.
    // Vary only the number of rig attachments made before the first frame.
    const char *limit=getenv("HARBOR_RIG_LIMIT");
    static NSUInteger attached;
    if (limit && attached++ >= strtoul(limit,NULL,10)) {
        _node=[SCNNode node];
        return YES;
    }
#endif
    SCNNode *node = _recipe.clothGeometry
        ? SkeletalCloneRigWithMeshGeometry(_recipe.templateNode,_recipe.clothMesh,_recipe.clothGeometry)
        : SkeletalCloneRig(_recipe.templateNode);
#if defined(HARBOR_EMPTY_MODELS)
    if (HReviewExperiment("HARBOR_BONES_ONLY")) {
        [node enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop) {
            if (n.skinner) n.skinner=nil;
            if (n.geometry) n.geometry=nil;
        }];
    }
#endif
    SCNNode *skeleton = [node childNodeWithName:@"Armature" recursively:YES];
    if (!skeleton || (!_recipe.motionSkipped && ![_motion resumePresentationOnArmature:skeleton])) return NO;
    _node = node;
    _skeleton = skeleton;
    node.simdScale = (simd_float3){_recipe.scale, _recipe.scale, _recipe.scale};
    // Wardrobe forward +Z, Harbor actor forward -Z.
    node.simdOrientation = SkeletalModelFacing((simd_float2){0,-1});
    node.name = @"Harbor:character";
    return YES;
}

- (BOOL)suspendPresentation {
    if (!_recipe.motionSkipped && ![_motion suspendPresentation]) return NO;
    [_node removeFromParentNode];
    _node = nil;
    _skeleton = nil;
    return YES;
}

- (float)presentationScale { return _recipe.scale; }

- (BOOL)externalPack { return NO; }

- (void)apply:(HPerson *)person driverTake:(NSString *)take progress:(float)progress dt:(float)dt {
    HCharacterAction action=take ? HCharacterActionForTake(take,progress) : HCharacterActionForActor(person);
    [self playAction:action identity:person.identifier?:_motion.identity?:@"unassigned"
              player:[person.appearance isEqual:@"player"] deltaTime:dt];
}

- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity player:(BOOL)player deltaTime:(float)dt {
    _footContacts=0;
    if (_recipe.motionSkipped) return YES;
    BOOL applied=[_motion applyRequest:HCharacterRequest(action) identity:identity deltaTime:dt];
    if (applied && player) _footContacts=(int)_motion.footContacts;
    return applied;
}

- (NSDictionary *)animationReceipt {
    NSMutableDictionary *receipt=_motion.animationReceipt.mutableCopy;
    receipt[@"footContacts"]=@(_footContacts);
    return receipt;
}

- (SCNNode *)skeleton { return _skeleton; }

- (void)setVisible:(BOOL)visible {
    [_motion setVisible:visible];
}
@end

