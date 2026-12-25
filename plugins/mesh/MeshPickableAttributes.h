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
NSArray<SCNGeometrySource *> *MeshPickableSources(NSData *surface,id<MTLBuffer> shading,
                                                 NSUInteger first,NSUInteger count);
// Borrow while the source is alive. For compact GPU attributes, exposes the
// *same* immutable shared Metal allocation, never a second expanded CPU copy.
const void *MeshAttributeBytes(SCNGeometrySource *source,NSUInteger *length);
id<MTLBuffer> MeshAttributeBuffer(SCNGeometrySource *source);
