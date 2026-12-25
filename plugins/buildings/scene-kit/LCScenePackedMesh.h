#pragma once
#import "LCScene.h"
#import "LCStaticVertex.h"

// Renderer boundary only. The neutral LCMesh and all collision/navigation
// source streams remain unchanged. The successful result owns one immutable
// MTLBuffer through its sources, not a second expanded source NSData.
// Returns nil when the native/semantic contract or byte saving is not met.
NSArray<SCNGeometrySource *> *LCScenePackedSources(LCMesh *mesh,id<MTLDevice> device,
    LCSceneStaticVertexFlags flags,LCVertexLayout *layout);
void LCSceneBindPackedBounds(SCNNode *node,const LCVertexLayout *layout);
// Return the source-format descriptor, not SceneKit's introspected component
// count (SceneKit reports 4 for the native normalized 3-component formats).
BOOL LCScenePackedVertexLayout(SCNGeometry *geometry,LCVertexLayout *layout);
// Decode an authored parent-coordinate row from either native packed or
// legacy neutral mesh geometry. Omitted normals decode to zero. This is for
// CPU inspection/tests; it does not allocate or retain a float mesh.
BOOL LCSceneReadMeshVertex(SCNGeometry *geometry,NSUInteger index,float vertex[8],float rgba[4]);
