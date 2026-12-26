// Both arms perform the same positive surface query against original, actually
// cooked geometry. Digest native face/material/coordinates; no proxy or AABB hit.
static NSUInteger positivePicks=0,probes=0;
static uint64_t pickDigest=UINT64_C(14695981039346656037);
static void PickRealMesh(SCNNode *node,LCMesh *mesh,NSUInteger ordinal) {
    if (ordinal%17 || !mesh.groups.count) return;
    SCNNode *parent=SCNNode.node;[parent addChildNode:node];
    SCNScene *scene=SCNScene.scene;[scene.rootNode addChildNode:parent];
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:nil options:nil];renderer.scene=scene;
    SCNNode *camera=SCNNode.node;camera.camera=SCNCamera.camera;[scene.rootNode addChildNode:camera];renderer.pointOfView=camera;
    CHECK([renderer prepareObject:node shouldAbortBlock:nil]);
    for(NSUInteger k=0;k<node.geometry.geometryElementCount;k++){
        SCNGeometryElement *e=[node.geometry geometryElementAtIndex:k];
        const float *v=mesh.vertices.bytes;
        for(NSUInteger f=0;f<e.primitiveCount;f++){
            simd_float3 p[3];
            for(NSUInteger j=0;j<3;j++){uint32_t x=UINT32_MAX;CHECK(MeshReadIndex(e,3*f+j,&x));
                const float *w=v+8*x;p[j]=(simd_float3){w[0],w[1],w[2]};}
            simd_float3 n=simd_cross(p[1]-p[0],p[2]-p[0]);
            if (simd_length_squared(n)<1e-5f) continue;
            n=simd_normalize(n);simd_float3 c=(p[0]+p[1]+p[2])/3;
            simd_float3 a=c+n*.02f,b=c-n*.02f;
            NSArray *hits=[parent hitTestWithSegmentFromPoint:SCNVector3FromFloat3(a) toPoint:SCNVector3FromFloat3(b) options:@{SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest),SCNHitTestOptionBackFaceCulling:@NO}];
            ++probes;
            SCNHitTestResult *hit=hits.firstObject;
            pickDigest=Value(pickDigest,hit!=nil);
            if(hit){CHECK(hit.node==node);++positivePicks;pickDigest=Value(Value(pickDigest,hit.geometryIndex),hit.faceIndex);
                SCNVector3 q=hit.localCoordinates,nrm=hit.localNormal;CGPoint uv=[hit textureCoordinatesWithMappingChannel:0];
                double measurements[]={q.x,q.y,q.z,nrm.x,nrm.y,nrm.z,uv.x,uv.y};
                for(int u=0;u<8;u++)pickDigest=Hash(pickDigest,&measurements[u],sizeof(double));}
            break;
        }
    }
}
