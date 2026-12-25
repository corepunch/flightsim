#import "ColorResidency.h"
#import <Metal/Metal.h>

@interface RenderColorAsset : NSObject
@property(nonatomic,copy) NSURL *source;
@property(nonatomic) RenderColorRole role;
@property(nonatomic) CGSize extent;
@property(nonatomic,copy) RenderSourceColorFallback fallback;
@property(nonatomic,strong) NSHashTable<SCNMaterialProperty *> *properties;
@property(nonatomic,strong) id resident;
@property(nonatomic) NSUInteger uses,bytes,stamp;
@end
@implementation RenderColorAsset
@end

@interface RenderColorResidency ()
- (instancetype)initWithLibrary:(RenderCookedColorLibrary *)lib bytes:(NSUInteger)budget fallback:(RenderSourceColorFallback)fallback;
@end
@implementation RenderCookedColorLibrary (Residency)
- (RenderColorResidency *)newResidencyWithIdleBudget:(NSUInteger)bytes fallback:(RenderSourceColorFallback)fallback {
    return [[RenderColorResidency alloc] initWithLibrary:self bytes:bytes fallback:fallback];
}
@end

@implementation RenderColorResidency {
    RenderCookedColorLibrary *_library;
    RenderSourceColorFallback _fallback;
    NSMutableDictionary<NSArray *,RenderColorAsset *> *_assets;
    NSMapTable<SCNMaterial *,NSMutableDictionary<NSString *,RenderColorAsset *> *> *_materials;
    NSMapTable<NSObject *,NSSet<RenderColorAsset *> *> *_owners;
    NSUInteger _budget,_clock,_uploads,_fallbacks,_evictions,_idleBytes;
}
- (instancetype)initWithLibrary:(RenderCookedColorLibrary *)lib bytes:(NSUInteger)budget fallback:(RenderSourceColorFallback)fallback {
    if((self=[super init])){
        _library=lib;_budget=budget;_fallback=[fallback copy];_assets=[NSMutableDictionary dictionary];
        _owners=[NSMapTable weakToStrongObjectsMapTable];_materials=[NSMapTable weakToStrongObjectsMapTable];
    }
    return self;
}
- (void)record:(RenderColorAsset *)a material:(SCNMaterial *)m name:(NSString *)name {
    if(!a)return;
    NSMutableDictionary *entries=[_materials objectForKey:m];
    if(!entries){entries=[NSMutableDictionary dictionary];[_materials setObject:entries forKey:m];}
    SCNMaterialProperty *p=[name isEqualToString:@"diffuse"]?m.diffuse:[m valueForKey:name];
    if(![p isKindOfClass:SCNMaterialProperty.class])
        [NSException raise:NSInternalInconsistencyException format:@"Missing declared color input %@",name];
    entries[name]=a;[a.properties addObject:p];
    if(a.resident)p.contents=a.resident;
}
- (BOOL)registerDiffuse:(NSURL *)url material:(SCNMaterial *)m {
    return [self registerURL:url material:m role:RenderColorSurface extent:CGSizeZero fallback:_fallback];
}
- (BOOL)registerPlate:(NSURL *)url extent:(CGSize)extent material:(SCNMaterial *)m fallback:(RenderSourceColorFallback)oldMaterial {
    if(extent.width<1||extent.height<1||extent.width>512||extent.height>512||!oldMaterial)return NO;
    return [self registerURL:url material:m role:RenderColorCalibratedPlate extent:extent fallback:oldMaterial];
}
- (BOOL)registerURL:(NSURL *)url material:(SCNMaterial *)m role:(RenderColorRole)role extent:(CGSize)extent fallback:(RenderSourceColorFallback)fallback {
    if(![_library hasCandidate:url role:role])return NO;
    NSArray *key=@[url,@(role)];RenderColorAsset *a=_assets[key];
    if(a && !CGSizeEqualToSize(a.extent,extent))return NO;
    if(!a){a=[RenderColorAsset new];a.source=url;a.role=role;a.extent=extent;a.fallback=fallback;a.properties=[NSHashTable weakObjectsHashTable];_assets[key]=a;}
    [self record:a material:m name:@"diffuse"];return YES;
}
- (void)copyBindingsFrom:(SCNMaterial *)original to:(SCNMaterial *)copy {
    if(original==copy)return;
    [[_materials objectForKey:original] enumerateKeysAndObjectsUsingBlock:^(NSString *name,RenderColorAsset *asset,BOOL *stop){
        [self record:asset material:copy name:name];
    }];
}
- (void)bindDiffuseOf:(SCNMaterial *)source to:(SCNMaterial *)consumer parameter:(NSString *)name {
    [self record:[_materials objectForKey:source][@"diffuse"] material:consumer name:name];
}
- (void)addGeometry:(SCNGeometry *)g to:(NSMutableSet *)result {
    if(!g)return;
    for(SCNMaterial *m in g.materials) {
        NSDictionary *inputs=[_materials objectForKey:m];
        if(inputs)for(NSString *slot in inputs)[result addObject:inputs[slot]];
    }
    for(SCNLevelOfDetail *lod in g.levelsOfDetail)[self addGeometry:lod.geometry to:result];
}
- (void)retainAsset:(RenderColorAsset *)a {
    if(a.uses++!=0)return;
    if(a.resident){_idleBytes-=a.bytes;return;}
    id<MTLTexture> tex=[_library textureForURL:a.source role:a.role extent:a.extent];
    id pixels=tex;
    if(tex){a.bytes=tex.allocatedSize;++_uploads;}
    else {
        pixels=a.fallback(a.source);
        if(!pixels)[NSException raise:NSInternalInconsistencyException format:@"Both cooked and original color missing: %@",a.source.lastPathComponent];
        // The narrow mount's fallback is the old source-sized city raster.
        if([pixels isKindOfClass:NSClassFromString(@"NSColor")] || [pixels isKindOfClass:NSClassFromString(@"UIColor")])a.bytes=0;
        else {CGImageRef image=(__bridge CGImageRef)pixels;a.bytes=CGImageGetBytesPerRow(image)*CGImageGetHeight(image);}
        ++_fallbacks;
    }
    a.resident=pixels;
    for(SCNMaterialProperty *p in a.properties)p.contents=pixels;
}
- (void)dropAsset:(RenderColorAsset *)a {
    NSAssert(a.uses>0,@"Unbalanced color owner");
    if(--a.uses==0){a.stamp=++_clock;_idleBytes+=a.bytes;}
}
- (void)prepareNode:(SCNNode *)node {
    if(!node)return;
    NSMutableSet *next=[NSMutableSet set];
    [self addGeometry:node.geometry to:next];
    [node enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){[self addGeometry:n.geometry to:next];}];
    [self replaceOwner:node assets:next];
}
- (void)prepareMaterials:(NSArray<SCNMaterial *> *)materials owner:(NSObject *)owner {
    NSMutableSet *next=[NSMutableSet set];
    for(SCNMaterial *m in materials){
        NSDictionary *inputs=[_materials objectForKey:m];for(NSString *slot in inputs)[next addObject:inputs[slot]];
    }
    [self replaceOwner:owner assets:next];
}
- (void)replaceOwner:(NSObject *)node assets:(NSSet *)next {
    NSSet *old=[_owners objectForKey:node];
    if([old isEqualToSet:next])return;
    for(RenderColorAsset *a in next)if(![old containsObject:a])[self retainAsset:a];
    for(RenderColorAsset *a in old)if(![next containsObject:a])[self dropAsset:a];
    if(next.count)[_owners setObject:next forKey:node];else [_owners removeObjectForKey:node];
}
- (void)releaseOwner:(NSObject *)node {
    if(!node)return;
    for(RenderColorAsset *a in [_owners objectForKey:node])[self dropAsset:a];
    [_owners removeObjectForKey:node];
}
- (void)trimIdle {
    if(_idleBytes<=_budget)return;
    NSMutableArray *cold=[NSMutableArray array];
    for(RenderColorAsset *a in _assets.objectEnumerator)if(!a.uses&&a.resident)[cold addObject:a];
    [cold sortUsingComparator:^NSComparisonResult(RenderColorAsset *a,RenderColorAsset *b){
        return a.stamp<b.stamp?NSOrderedAscending:(a.stamp>b.stamp?NSOrderedDescending:NSOrderedSame);
    }];
    for(RenderColorAsset *a in cold){
        if(_idleBytes<=_budget)break;
        for(SCNMaterialProperty *p in a.properties)p.contents=nil;
        _idleBytes-=a.bytes;a.bytes=0;a.resident=nil;++_evictions;
    }
}
- (BOOL)geometryReady:(SCNGeometry *)g {
    for(SCNMaterial *m in g.materials){
        NSDictionary *d=[_materials objectForKey:m];
        for(NSString *name in d){
            RenderColorAsset *a=d[name];SCNMaterialProperty *p=[name isEqualToString:@"diffuse"]?m.diffuse:[m valueForKey:name];
            if(!a.uses || !a.resident || p.contents!=a.resident)return NO;
        }
    }
    for(SCNLevelOfDetail *lod in g.levelsOfDetail)if(![self geometryReady:lod.geometry])return NO;
    return YES;
}
- (BOOL)allInputsReadyInNode:(SCNNode *)node {
    __block BOOL ready=[self geometryReady:node.geometry];
    [node enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){if(![self geometryReady:n.geometry]){ready=NO;*stop=YES;}}];
    return ready;
}
- (NSDictionary *)statistics {
    NSUInteger active=0,bytes=0,all=0;
    for(RenderColorAsset *a in _assets.objectEnumerator)if(a.resident){++all;active+=a.uses>0;bytes+=a.bytes;}
    return @{@"catalog":@(_assets.count),@"live":@(all),@"active":@(active),@"bytes":@(bytes),@"idle":@(_idleBytes),
             @"budget":@(_budget),@"uploads":@(_uploads),@"fallbacks":@(_fallbacks),@"evictions":@(_evictions)};
}
@end
