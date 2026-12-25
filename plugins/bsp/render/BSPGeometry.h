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

typedef struct { simd_float3 position,normal; simd_float2 diffuse,light,detail; simd_float4 color; } BSPVertex;
@interface BSPDrawBatch : NSObject
@property(nonatomic) SCNMaterial *material;
@property(nonatomic) NSString *name;
@property(nonatomic,readonly) NSMutableData *indices;
@property(nonatomic,readonly) NSUInteger vertexCount;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithAuthoredUVs:(BOOL)authored vertexColors:(BOOL)colors;
- (void)appendVertex:(BSPVertex)vertex;
- (void)orientTrianglesToNormals;
@property(nonatomic) NSMutableIndexSet *clusters;
@property(nonatomic) BOOL alwaysVisible, receivesDirectFixture;
@property(nonatomic) NSUInteger page;
- (SCNNode *)nodeWithImage:(CGImageRef)image;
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
SCNNode *BSPQuake3World(NSData *file, float scale, BSPTextureMaterial resolve, BSPVisibility **visibility, BSPDirectFixture *direct);
@interface BSPQuake3Visibility : BSPVisibility
- (instancetype)initWithFile:(NSData *)file;
@end
