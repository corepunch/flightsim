#pragma once
#import <SceneKit/SceneKit.h>

// Level art is authored in metres. The secondary channel samples a narrow wear strip.
enum { DepotTexelsPerMeter = 64, DepotTilePixels = 256, DepotWearPixels = 16 };
enum { DepotDrumSides = 24 };

typedef struct { simd_float3 points[3]; } DepotQuadratic;
simd_float3 DepotCurvePoint(DepotQuadratic curve, float t);
DepotQuadratic DepotCurveMoved(DepotQuadratic curve, simd_float3 offset);

@interface DepotBatch : NSObject
@property(nonatomic, readonly) BOOL empty;
// The offline compiler receives closed convex solids with per-corner material UVs.
@property(nonatomic, copy) void (^recordSolid)(NSArray *faces);
@property(nonatomic, copy) void (^recordPatch)(NSArray *rows);
- (void)finishSolid;
// Optional per-primitive lightmap charts. Each row is {u0,v0,u1,v1};
// drums use one per side then two caps. A single chart is a constant sample.
@property(nonatomic,copy) NSArray<NSArray<NSNumber *> *> *bakedCharts;
// Optional top-face strip chart {axis (0=X, 1=Z), tileLength, crossOrigin, crossWidth}.
@property(nonatomic) simd_float4 deckTrimChart;
@property(nonatomic) BOOL wearsAtEdges;
// Authored lamp lenses and panels use one UV rectangle per box face.
@property(nonatomic) BOOL fitsTextureToBoxFaces;
// Long rail strips follow a physical edge across the top and side of a cap.
@property(nonatomic) float railWearRepeatMeters;
- (void)boxAt:(simd_float3)position size:(simd_float3)size;
- (void)signAt:(simd_float3)top width:(float)width depth:(float)depth;
- (void)boxAt:(simd_float3)position size:(simd_float3)size rotation:(simd_quatf)rotation;
- (void)face:(const simd_float3 *)points count:(int)count tangent:(simd_float3)tangent
       uShift:(float)offset upperEdge:(int)edge;
// Runtime fixtures use explicit atlas regions and smooth normals around open pipe runs.
- (void)quad:(const simd_float3[4])points textureCoordinates:(const simd_float2[4])uv;
- (void)pipeThrough:(const simd_float3 *)points tangents:(const simd_float3 *)tangents
              count:(int)count radius:(float)radius;
- (void)drumAt:(simd_float3)center radius:(float)radius height:(float)height;
// Four coplanar cross-section corners in perimeter order at each end.
- (void)sweepSection:(const DepotQuadratic[4])paths segments:(int)segments;
- (void)housingAt:(simd_float3)base size:(simd_float3)size corner:(float)corner shoulder:(float)shoulder;
- (SCNNode *)nodeWithMaterial:(SCNMaterial *)material;
@end
