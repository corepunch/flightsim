#pragma once
#import <SceneKit/SceneKit.h>

// Level art is authored in metres. The secondary channel samples the baked lightmap.
enum { DepotTexelsPerMeter = 64, DepotTilePixels = 256, DepotDrumSides = 24 };

@interface DepotBatch : NSObject
// Optional per-primitive lightmap charts. Each row is {u0,v0,u1,v1};
// drums use one per side then two caps. A single chart is a constant sample.
@property(nonatomic,copy) NSArray<NSArray<NSNumber *> *> *bakedCharts;
// Optional top-face strip chart {axis (0=X, 1=Z), tileLength, crossOrigin, crossWidth}.
@property(nonatomic) simd_float4 deckTrimChart;
// Authored lamp lenses and panels use one UV rectangle per box face.
@property(nonatomic) BOOL fitsTextureToBoxFaces;
// Keep a moving panel’s seal on the same physical edge on both sides.
@property(nonatomic) BOOL mirrorRearFace;
- (void)boxAt:(simd_float3)position size:(simd_float3)size;
- (void)boxAt:(simd_float3)position size:(simd_float3)size rotation:(simd_quatf)rotation;
// Runtime fixtures use explicit atlas regions and smooth normals around open pipe runs.
- (void)quad:(const simd_float3[4])points textureCoordinates:(const simd_float2[4])uv;
- (void)pipeThrough:(const simd_float3 *)points tangents:(const simd_float3 *)tangents
              count:(int)count radius:(float)radius;
- (void)drumAt:(simd_float3)center radius:(float)radius height:(float)height;
- (SCNNode *)nodeWithMaterial:(SCNMaterial *)material;
@end

// MARK: - Vertex-lit equipment and curved walls

SCNGeometry *DepotPropGeometry(NSDictionary *batch);
SCNGeometry *DepotCurveGeometry(NSString *encoded);
