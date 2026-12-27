// Look at mounted nodes only. Never resolve lazy material slots during a measurement.
static NSUInteger GeometryCount(SCNNode *root) {
    __block NSUInteger count=0;
    [root enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if (n.geometry || n.skinner || n.morpher) ++count;
    }];
    return count;
}
static void AuditEmpty(SCNScene *scene,HSession *session,ReviewedWorldScene *world,const char *phase) {
    const char *mode=getenv("HARBOR_EMPTY_MODELS");
    if (!mode) return;
    if (strcmp(mode,"1")) {
        NSUInteger city=GeometryCount(world.renderer.node);
        NSUInteger actors=GeometryCount([[session valueForKey:@"renderer"] valueForKey:@"moving"]);
        printf("PARTIAL %s skip=%s city=%lu actors=%lu hud=%d\n",phase,mode,city,actors,!!session.hud);fflush(stdout);
        HCheck(session.hud);
        if (!strcmp(mode,"city")) HCheck(!city && actors);
        else HCheck(!strcmp(mode,"actors") && city && !actors);
        return;
    }
    __block NSUInteger nodes=0,geometry=0,rigs=0,base=0,housing=0,detail=0;
    [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        ++nodes;
        if(n.geometry) ++geometry;
        if(n.skinner || n.morpher) ++rigs;
        if([n.name isEqual:@"CityMap:terrain"]) ++base;
        if([n.name isEqual:@"CityMap:buildings"]) ++housing;
        if([n.name isEqual:@"CityMap:fixtures"]) ++detail;
    }];
    id provider=world.renderer;
    NSUInteger jobs=[[provider valueForKey:@"streetJobs"] count]+[[provider valueForKey:@"pending"] count];
    printf("BLANK %s nodes=%lu geometry=%lu rigs=%lu base=%lu housing=%lu detail=%lu jobs=%lu hud=%d\n",
           phase,nodes,geometry,rigs,base,housing,detail,jobs,!!session.hud);fflush(stdout);
    HCheck(!geometry && !rigs && base && detail && housing==base && !jobs);
    HCheck(!!session.hud==!!getenv("HARBOR_EMPTY_KEEP_HUD"));
    HCheck([scene.background.contents isKindOfClass:NSColor.class] && (!scene.lightingEnvironment.contents || [scene.lightingEnvironment.contents isKindOfClass:NSColor.class]));
}

static void CompareTicks(HSession *session,SCNNode *camera,NSURL *out) {
    NSURL *file=[out URLByAppendingPathComponent:@"state.bin"];
    HCheck([NSFileManager.defaultManager createFileAtPath:file.path contents:nil attributes:nil]);
    NSFileHandle *trace=[NSFileHandle fileHandleForWritingAtPath:file.path];HCheck(trace);
    for(int tick=1;tick<=240;tick++) @autoreleasepool {
        if(tick>1) [session tick:1.f/60 input:(HarborInput){0} viewport:ReviewSize];
        HCheck(!session.world.transitPilotFault);
        [trace writeData:Trace(session.world)];
        simd_float4x4 pose=camera.simdTransform;
        [trace writeData:[NSData dataWithBytes:&pose length:sizeof(pose)]];
    }
    [trace closeFile];
    HCheck(fabsf(session.world.elapsed-4)<.002f);
    Measure(@"ticks240");
}
