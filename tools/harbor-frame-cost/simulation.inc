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
        HCheck(world && world.cars.count==330 && world.npcs.count==121);
        Measure(@"drained");
        id graph=[(id)world.city navigation];
        NSData *points=[graph valueForKey:@"points"];
        printf("NAV points=%lu edges=%lu turns=%lu stations=%lu\n",(unsigned long)points.length,
               (unsigned long)[[graph valueForKey:@"edges"] length],(unsigned long)[[graph valueForKey:@"turns"] length],
               (unsigned long)[[graph valueForKey:@"stations"] length]);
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
