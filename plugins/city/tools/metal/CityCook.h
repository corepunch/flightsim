#pragma once
#import <AppKit/AppKit.h>
#import <SceneKit/SceneKit.h>
#import "../../metal/CityMetal.h"
#import "../../src/City.h"
#import "../../render/CityRender.h"
#import "../../../mesh/MeshPickableAttributes.h"
#import "../../../../sources/world/World.h"

static inline void ReviewRequire(BOOL ok,NSString *reason) {
    if (!ok) [NSException raise:@"CityCook" format:@"%@",reason];
}

// MARK: - Offline authoring
@class LCCityMap;
@interface RCCookMaterials : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue directory:(NSString *)directory;
- (uint32_t)materialID:(SCNMaterial *)material;
- (uint32_t)materialID:(SCNMaterial *)material diffuseLimit:(NSUInteger)limit;
- (void)labelMaterial:(uint32_t)material source:(NSString *)source;
- (uint32_t)textureID:(id)contents;
- (void)finish;
@end
NSData *RCWeld(NSData *data);
NSData *RCPackGeometry(SCNGeometry *geometry,uint32_t (^materialID)(SCNMaterial *));
void RCCookWorld(LCCityScenery *scenery,LCCityMap *city,SCNNode *root,
                 RCCookMaterials *materials,NSString *directory,
                 void (^emit)(int32_t cell,RCPItem item,SCNNode *node));

@interface RCTextures : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue;
- (id<MTLTexture>)texture:(id)contents;
@end

@interface RCProgram : NSObject {
@public
    id<MTLRenderPipelineState> pipeline,cutout;
    NSArray<NSString *> *maps,*values;
}
@end
@interface RCShader : NSObject
+ (NSData *)writeLibrarySource:(NSString *)path materials:(NSArray<NSDictionary *> *)materials;
+ (RCProgram *)layoutForModifiers:(NSDictionary *)modifiers;
@end
simd_float4 RCColor(id value,simd_float4 fallback);
