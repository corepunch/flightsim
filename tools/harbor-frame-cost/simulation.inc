#include "packet.inc"
static void SimulationTrial(NSURL *map,NSURL *out) {
    ResidentStages=[NSMutableDictionary dictionary];
    extern unsigned long long QAQueries,QAMisses;
    extern unsigned long QAContactLimit;
    if(getenv("QA_CONTACTS")) QAContactLimit=strtoul(getenv("QA_CONTACTS"),NULL,10);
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
        printf("CONTACT init limit=%lu queries=%llu misses=%llu\n",QAContactLimit,QAQueries,QAMisses);
        QAQueries=QAMisses=0;
        CFAbsoluteTime started=CFAbsoluteTimeGetCurrent();
        for(int i=0;i<240;i++)@autoreleasepool{[world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];}
        printf("CONTACT ticks limit=%lu queries=%llu misses=%llu ms=%.2f\n",QAContactLimit,QAQueries,QAMisses,1000*(CFAbsoluteTimeGetCurrent()-started));
        Measure(@"ticks240");
        if(getenv("QA_PACKET")) @autoreleasepool {PacketReport(session);}
        if(getenv("QA_RELIEF")) {
            malloc_zone_pressure_relief(NULL,0);
            Measure(@"relieved");
        }
        HCheck(fabsf(world.elapsed-4)<.002f);
        printf("SIM %lu %lu %.3f\n",world.cars.count,world.npcs.count,world.elapsed);
    }
    HCheck(!weakSession && !weakWorld);
    Measure(@"unloaded");
}
