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
        for(int i=0;i<240;i++)@autoreleasepool{[world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];}
        Measure(@"ticks240");
        HCheck(fabsf(world.elapsed-4)<.002f);
        printf("SIM %lu %lu %.3f\n",world.cars.count,world.npcs.count,world.elapsed);
    }
    HCheck(!weakSession && !weakWorld);
    Measure(@"unloaded");
}
