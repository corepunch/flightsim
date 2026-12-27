static void SimulationTrial(NSURL *map,NSURL *out) {
    ResidentStages=[NSMutableDictionary dictionary];
    Measure(@"empty");
    @autoreleasepool {
        HSession *session;
        @autoreleasepool {
            session=[[HSession alloc] initSimulationWithMapDirectory:map];
            HCheck(session && !session.hud);
            Measure(@"created");
        }
        HWorld *world=session.world;
        weakSession=session;weakWorld=world;
        HCheck(world && world.ambientPopulationEnabled && world.transitPassengerPilotEnabled && world.transitSchedulePilotEnabled);
        printf("ROSTER initial %lu %lu\n",world.cars.count,world.npcs.count);
        Measure(@"drained");
        id graph=[(id)world.city navigation];
        NSData *points=[graph valueForKey:@"points"];
        printf("NAV points=%lu edges=%lu turns=%lu stations=%lu\n",(unsigned long)points.length,
               (unsigned long)[[graph valueForKey:@"edges"] length],(unsigned long)[[graph valueForKey:@"turns"] length],
               (unsigned long)[[graph valueForKey:@"stations"] length]);
        id network=[world valueForKey:@"walkNetwork"];
        BOOL packed=[network respondsToSelector:NSSelectorFromString(@"searchState")] ||
                    class_getInstanceVariable([network class],"_searchState")!=NULL;
        NSUInteger size=packed ? [[network valueForKey:@"searchState"] length] :
            [[network valueForKey:@"searchClosed"] length]+[[network valueForKey:@"searchCongestion"] length];
        printf("WALK nodes=%lu proof=%lu searchFlags=%lu\n",
               [[network valueForKey:@"nodes"] length]/sizeof(simd_float2),[[network valueForKey:@"proofs"] length],size);
        fflush(stdout);
        NSString *path=[out URLByAppendingPathComponent:@"state.bin"].path;
        HCheck([NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:nil]);
        NSFileHandle *trace=[NSFileHandle fileHandleForWritingAtPath:path]; HCheck(trace);
        @autoreleasepool { [trace writeData:Trace(world)]; }
        for(int frame=0;frame<120;frame++) @autoreleasepool {
            for(int step=0;step<2;step++) [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
            HCheck(!world.transitPilotFault);
            [trace writeData:Trace(world)];
        }
        [trace closeFile];
        Measure(@"ticks240");
        HCheck(fabsf(world.elapsed-4)<.002f);
        printf("SIM %lu %lu %.3f\n",world.cars.count,world.npcs.count,world.elapsed);
    }
    HCheck(!weakSession && !weakWorld);
    Measure(@"unloaded");
}
