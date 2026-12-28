#pragma once
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#include <stdint.h>
#include <stddef.h>

// SceneKit's native triangle queries require CPU-backed float positions.
// Preserve original tiled UVs there too: this gives hitTest its exact UVs.
typedef struct { float xyz[3], uv[2]; } MeshPickableVertex;
typedef struct { int8_t normal[3]; uint8_t ambientVisibility; } MeshShadingVertex;
_Static_assert(sizeof(MeshPickableVertex)==20 && sizeof(MeshShadingVertex)==4,"SceneKit pickable vertex ABI");

// Unchanged mesh-space position, original native elements, no transform or
// custom shader. The ambientVisibility byte is a scalar, not opacity or paint.
SCNGeometry *MeshPickableGeometry(NSData *surface,id<MTLBuffer> shading,NSUInteger first,NSUInteger count,
                                 NSArray<SCNGeometryElement *> *elements);
// Sections may own separate local pick surfaces but share the same shading
// allocation. Both offsets are in vertices.
SCNGeometry *MeshPickableGeometryRange(NSData *surface,NSUInteger surfaceFirst,id<MTLBuffer> shading,
                                      NSUInteger shadingFirst,NSUInteger count,NSArray<SCNGeometryElement *> *elements);
// Borrow while its geometry is alive. For compact GPU attributes, exposes the
// *same* immutable shared Metal allocation, never a second expanded CPU copy.
const void *MeshAttributeBytes(SCNGeometry *geometry,SCNGeometrySource *source,NSUInteger *length);
id<MTLBuffer> MeshAttributeBuffer(SCNGeometry *geometry,SCNGeometrySource *source);

// Pool freshly built, immutable, local-space triangle indices with the
// default primitive range. Only call before attaching unmodified geometries
// without authored LODs, animation or custom bounds. Later material swaps
// must update both the query root and its distance-zero draw geometry.
// Failure leaves all input nodes unchanged.
BOOL MeshPoolStaticIndices(NSArray<SCNNode *> *parts,id<MTLDevice> device);
