// Census only after all scored observations. Imported skins can refer to the
// same stream through different NSData wrappers. Count by address + length.
static NSUInteger StreamBytes(NSMutableSet *seen,NSData *data) {
    if (!data.length) return 0;
    uintptr_t pair[2]={(uintptr_t)data.bytes,data.length};
    NSData *k=[NSData dataWithBytes:pair length:sizeof(pair)];
    if ([seen containsObject:k]) return 0;
    [seen addObject:k];return data.length;
}
static void Census(const char *label,NSArray<SCNNode *> *roots) {
    NSHashTable *seen=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSHashTable *surfaces=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSHashTable *buffers=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSMutableSet *streams=[NSMutableSet set];
    NSMutableArray *stack=[NSMutableArray array];
    __block NSUInteger mounted=0,nodes=0,rigs=0,skin=0,bones=0;
    NSUInteger vertices=0,indices=0,triangles=0,largest=0;
    for(SCNNode *root in roots) [root enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop) {
        ++nodes;
        if(n.geometry){++mounted;[stack addObject:n.geometry];}
        SCNSkinner *s=n.skinner;
        if(s){
            ++rigs;bones+=s.bones.count;
            if(s.baseGeometry)[stack addObject:s.baseGeometry];
            skin+=StreamBytes(streams,s.boneWeights.data);
            skin+=StreamBytes(streams,s.boneIndices.data);
        }
        if(n.morpher.targets.count)[stack addObjectsFromArray:n.morpher.targets];
    }];
    while(stack.count) @autoreleasepool {
        SCNGeometry *g=stack.lastObject;[stack removeLastObject];
        if([seen containsObject:g])continue;
        [seen addObject:g];
        for(SCNMaterial *m in g.materials)[surfaces addObject:m];
        for(SCNLevelOfDetail *lod in g.levelsOfDetail)if(lod.geometry)[stack addObject:lod.geometry];
        id<MTLBuffer> cell=LCBuildingVertexBuffer(g);
        if(cell && ![buffers containsObject:cell]){[buffers addObject:cell];vertices+=cell.length;}
        if(!cell)for(SCNGeometrySource *src in g.geometrySources){
            id<MTLBuffer> b=MeshAttributeBuffer(g,src);
            if(b) { if(![buffers containsObject:b]){[buffers addObject:b];vertices+=b.length;} }
            else vertices+=StreamBytes(streams,src.data);
        }
        NSUInteger tris=0;
        for(SCNGeometryElement *e in g.geometryElements){
            indices+=StreamBytes(streams,e.data);
            if(e.primitiveType==SCNGeometryPrimitiveTypeTriangles)tris+=e.primitiveCount;
        }
        triangles+=tris;largest=MAX(largest,tris);
    }
    printf("OWNER %s roots=%lu nodes=%lu mounted=%lu meshes=%lu materials=%lu rigs=%lu bones=%lu vertex=%lu index=%lu skin=%lu triangles=%lu largest=%lu\n",
           label,roots.count,nodes,mounted,seen.count,surfaces.count,rigs,bones,vertices,indices,skin,triangles,largest);
    fflush(stdout);
}
static void Producers(HSession *session,SCNScene *scene,ReviewedWorldScene *world,SCNNode *cam) {
    id renderer=[session valueForKey:@"renderer"];
    NSDictionary *vehicles=[renderer valueForKey:@"vehicles"];
    NSMutableArray *cars=[NSMutableArray array],*people=[NSMutableArray array];
    NSUInteger distant=0,hidden=0;
    for(id view in vehicles.allValues) {
        SCNNode *root=[view valueForKey:@"root"];
        [cars addObject:root];
        hidden+=root.hidden;
        distant+=[[view valueForKey:@"distant"] boolValue];
    }
    SCNNode *moving=[renderer valueForKey:@"moving"];
    for(SCNNode *n in moving.childNodes)if([n.name hasPrefix:@"Harbor:pedestrian:"])[people addObject:n];
    NSUInteger parked=0,farParked=0;
    simd_float2 eye=cam.simdPosition.xz;
    for(HCar *c in session.world.cars) if(!c.flow && vehicles[c.identifier]) {
        parked++;farParked+=simd_distance_squared(c.position,eye)>205*205;
    }
    printf("MOUNT cars=%lu distant=%lu hidden=%lu nonFlow=%lu beyond205=%lu people=%lu\n",cars.count,distant,hidden,parked,farParked,people.count);
    Census("cars",cars);Census("people",people);Census("moving",@[moving]);
    Census("scenery",@[world.renderer.node]);Census("scene",@[scene.rootNode]);
    if (getenv("HARBOR_OMIT")) printf("OMIT %s\n",getenv("HARBOR_OMIT"));
    fflush(stdout);
}
