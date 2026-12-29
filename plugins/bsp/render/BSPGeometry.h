#pragma once
#import "BSPFormat.h"
#import "BSPWorld.h"
#import "BSPDirectFixture.h"

// A page owns chart placement and a one-luxel bilinear gutter. Coordinates stay
// in pixels until the last face is packed and the page's actual height is known.
@interface BSPLightmapPage : NSObject
@property(nonatomic,readonly) int height;
- (BOOL)placeRGB:(const uint8_t *)rgb width:(int)width height:(int)height origin:(simd_float2 *)origin;
- (CGImageRef)newImage CF_RETURNS_RETAINED;
- (CGImageRef)newImageWithColorSpace:(CGColorSpaceRef)space CF_RETURNS_RETAINED;
@end

// A BSP shader and its actual lightmap atlas form one level-local binding.
// Spatial batches with the same full variant share it; no process-global
// cache or per-node material reassignment is needed.
@interface BSPMaterialBindings : NSObject
- (SCNMaterial *)bindSource:(SCNMaterial *)source name:(NSString *)name lightmap:(CGImageRef)image;
- (void)finishRegistration;
- (void)enumerateMaterials:(WorldStaticMaterialVisitor)visitor;
@end

typedef struct { simd_float3 position,normal; simd_float2 diffuse,light,detail; simd_float4 color; } BSPVertex;
typedef struct { float position[3]; int8_t normal[4]; float uv[2], light[2]; uint8_t color[4]; } BSPMetalVertex;
_Static_assert(sizeof(BSPMetalVertex)==36, "BSP Metal vertex layout must remain 36 bytes");
@interface BSPDrawBatch : NSObject
@property(nonatomic) SCNMaterial *material;
@property(nonatomic) NSString *name;
@property(nonatomic,readonly) NSMutableData *indices;
@property(nonatomic,readonly) NSUInteger vertexCount;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithAuthoredUVs:(BOOL)authored vertexColors:(BOOL)colors;
- (void)appendVertex:(BSPVertex)vertex;
- (BOOL)writeMetalVertices:(BSPMetalVertex *)vertices atlasSize:(simd_float2)size low:(simd_float3 *)low high:(simd_float3 *)high;
- (void)orientTrianglesToNormals;
@property(nonatomic) NSMutableIndexSet *clusters;
@property(nonatomic) BOOL alwaysVisible, receivesDirectFixture;
@property(nonatomic) NSUInteger page;
- (SCNNode *)nodeWithImage:(CGImageRef)image bindings:(BSPMaterialBindings *)bindings;
@end

// BSPX MATERIALVERTS v1. The Quake II face still owns its lighting projection.
typedef struct { uint32_t first,count; } BSPDrawRange;
typedef struct { float xyz[3],diffuse[2],detail[2]; } BSPMaterialVertex;
@interface BSPMaterialCharts : NSObject
@property(nonatomic,readonly) const BSPDrawRange *ranges;
@property(nonatomic,readonly) const BSPMaterialVertex *vertices;
- (instancetype)initWithFile:(NSData *)file lump:(Lump)lump faces:(int)faces;
@end

// Restore Quake II's original RGB byte layout from the BSPX LIGHTJPEG pages.
NSData *BSPDecodeLightmapJPEG(NSData *file, Lump lump);

// Load the static world model in a Quake III IBSP v46 file.
typedef BOOL (^BSPMetalUpload)(NSArray<BSPDrawBatch *> *batches, NSArray *pages,
                               NSDictionary<NSString *,WorldSurfaceRecipe *> *materials,
                               BSPVisibility *visibility);
SCNNode *BSPQuake3World(NSData *file, float scale, BSPTextureMaterial resolve, BSPVisibility **visibility,
                       BSPDirectFixture *direct, BSPMaterialBindings *bindings, NSData *patchGrid,
                       WorldSurfaceResolver surfaces, BSPMetalUpload upload);
@interface BSPQuake3Visibility : BSPVisibility
- (instancetype)initWithFile:(NSData *)file;
- (uint32_t)registerClusters:(NSIndexSet *)clusters;
- (const uint8_t *)hiddenGroups;
@end
