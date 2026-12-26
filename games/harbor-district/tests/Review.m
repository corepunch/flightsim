#import "Checks.h"
#import "../cgame/HCharacterVisual.h"
#import <Metal/Metal.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>

void HTestAcquireReviewSlot(void) {
    static int held=-1;
    if(held>=0)return;
    // One resident full-city process per 8 GiB installed RAM; serial is
    // the default even on larger hosts unless the caller opts in. Keep
    // this budget aligned with review_workers.py, which limits fan-out.
    NSUInteger capacity=MAX(1,NSProcessInfo.processInfo.physicalMemory/(8ULL*1024*1024*1024));
    NSString *override=NSProcessInfo.processInfo.environment[@"HARBOR_REVIEW_JOBS"];
    NSUInteger requested=1;
    if(override){
        const char *raw=override.UTF8String;char *end=NULL;
        errno=0;unsigned long long n=strtoull(raw,&end,10);
        HCheck(raw[0]>='1'&&raw[0]<='9'&&end&&!*end&&!errno&&n>0);
        requested=(NSUInteger)n;
    }
    NSUInteger slots=MIN(capacity,requested);
    // Advisory locks belong to the executable, not merely its parent
    // Python launcher, so separate review runs cannot defeat the budget.
    // Use one machine-wide location and isolate UIDs even if separate
    // launchers chose different TMPDIRs. A terminated process releases its
    // permit automatically without cleanup.
    NSString *directory=@"/tmp";
    BOOL waiting=NO;
    for(;;){
        for(NSUInteger i=0;i<slots;i++){
            NSString *file=[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"harbor-review-%u-slot-%lu.lock",getuid(),(unsigned long)i]];
            int fd=open(file.fileSystemRepresentation,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0600);
            struct stat status;
            HCheck(fd>=0&&fstat(fd,&status)==0&&S_ISREG(status.st_mode)&&status.st_uid==getuid());
            if(flock(fd,LOCK_EX|LOCK_NB)==0){
                // No close/unlink until exit: the kernel owns lock lifetime.
                held=fd;fprintf(stderr,"REVIEW MEMORY permit %lu/%lu (requested %lu, installed-RAM capacity %lu)\n",(unsigned long)i+1,(unsigned long)slots,(unsigned long)requested,(unsigned long)capacity);return;
            }
            int lockError=errno;close(fd);HCheck(lockError==EWOULDBLOCK||lockError==EAGAIN||lockError==EINTR);
        }
        if(!waiting){fprintf(stderr,"REVIEW MEMORY waiting for a full-city process permit\n");waiting=YES;}
        usleep(250000);
    }
}

// A review can deliberately advance a headless world before requesting a pose.
// Prime those exact ongoing takes synchronously before constructing any scene.
static BOOL PrepareHeadlessBenchVisits(HWorld *world,HCharacterVisualLibrary *characters) {
    if (world.prepareBenchTake || characters.localPackRequested) return YES;
    NSMutableArray<HPerson *> *actors=[NSMutableArray array];
    NSMutableArray<SkeletalSceneTake *> *takes=[NSMutableArray array];
    for (HPerson *person in world.npcs) {
        HBenchMotion *motion=person.agenda.reservedBenchMotion;
        if (!motion || person.benchTake) continue;
        SkeletalSceneTake *take=[HSkinnedPerson loadBenchTake:motion];
        if (!take) return NO;
        [actors addObject:person];
        [takes addObject:take];
    }
    for (NSUInteger index=0;index<actors.count;++index) actors[index].benchTake=takes[index];
    return YES;
}

static HRenderer *HTestRendererForLibrary(HWorld *world,HCharacterVisualLibrary *characters,WorldScene **outScene) {
    // Renderer construction can decode an entire material palette and stage
    // the initial streamed city cells. Keep the actual scene alive, not its
    // temporary construction objects, when the caller begins its Metal draw.
    HRenderer *renderer=nil;
    WorldScene *worldScene=nil;
    @autoreleasepool {
        SCNScene *scene = [SCNScene scene];
        SCNNode *camera = [SCNNode node];
        [scene.rootNode addChildNode:camera];
        worldScene = [[WorldScene alloc] initWithParent:scene.rootNode device:MTLCreateSystemDefaultDevice()];
        if (!characters) characters=[[HCharacterVisualLibrary alloc]initWithError:NULL];
        HCheck(characters && PrepareHeadlessBenchVisits(world,characters));
        renderer=[[HRenderer alloc]initWithWorld:world scene:scene camera:camera
                                          parent:scene.rootNode worldScene:worldScene characters:characters];
        HCheck(renderer && [renderer valueForKey:@"characters"]==characters);
    }
    // Assign the autoreleasing output only after the inner pool has drained.
    if (outScene) *outScene = worldScene;
    return renderer;
}

HRenderer *HTestRendererWithScene(HWorld *world,WorldScene **outScene) {
    return HTestRendererForLibrary(world,nil,outScene);
}
HRenderer *HTestSessionRenderer(HSession *session) {
    HCheck(session&&session.characterLibrary);
    return HTestRendererForLibrary(session.world,session.characterLibrary,NULL);
}
