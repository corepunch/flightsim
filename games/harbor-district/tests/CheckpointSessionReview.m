#import "Checks.h"
#import "Common.h"
#import "../../../sources/input/Input.h"
#import <Metal/Metal.h>

static const CGSize Viewport={1280,720};
static SKNode *Named(HHUD *hud,NSString *name){
    SKNode *node=[hud childNodeWithName:[@"//" stringByAppendingString:name]];HCheck(node);return node;
}
static void Tap(HHUD *hud,SKNode *node){
    CGPoint p=PointFractionInRect(node.position,(CGRect){.size=hud.size});
    id<ScreenInput> screen=(id<ScreenInput>)hud;
    [screen pointerDown:p];[screen pointerUp:p];[screen pointerClick:p];
}
static NSString *ButtonText(SKNode *node){return [(SKLabelNode *)node.children.firstObject text];}
static HSession *Session(NSURL *map,NSData *pack,NSURL *directory,SCNScene **sceneOut,SCNNode **cameraOut){
    SCNScene *scene=[SCNScene scene];SCNNode *camera=[SCNNode node];[scene.rootNode addChildNode:camera];
    WorldScene *worldScene=[[WorldScene alloc]initWithParent:scene.rootNode];
    HSession *session=[[HSession alloc]initWithMapDirectory:map questPack:pack checkpoints:YES checkpointDirectory:directory
        scene:scene camera:camera parent:scene.rootNode worldScene:worldScene];
    HCheck(session);*sceneOut=scene;*cameraOut=camera;return session;
}
static void LocalizedLayout(NSURL *map){
    HSurvey *survey=[[HSurvey alloc]initWithDirectory:map error:nil];HCheck(survey);
    HCheck([L10n(@"harbor.map.restart") isEqual:@"Restart story..."]);
    CGImageRef chart=HCityChart(survey.city);HCheck(chart);
    HHUD *hud=[[HHUD alloc]initWithChart:chart low:CGPointMake(survey.city.low.x,survey.city.low.y)
        high:CGPointMake(survey.city.high.x,survey.city.high.y) credit:survey.credit];
    [hud setCheckpointResetAvailable:YES];
    HarborHUDFrame frame={.viewport=Viewport,.position=CGPointMake(survey.spawn.x,survey.spawn.y)};
    [hud updateFrame:frame message:nil prompt:@"Current objective"];
    hud.mapOpen=YES;
    for(int compact=0;compact<2;++compact){
        frame.viewport=compact?CGSizeMake(960,720):Viewport;
        [hud updateFrame:frame message:nil prompt:@"Current objective"];
        SKNode *restart=Named(hud,@"HarborMap:restart"),*clear=Named(hud,@"HarborMap:clear");
        HCheck(!restart.hidden&&!CGRectIntersectsRect(restart.frame,clear.frame));
        HCheck([ButtonText(restart) isEqual:@"Restart story..."]);
        [hud confirmCheckpointRestart];
        HCheck([ButtonText(restart) isEqual:@"Erase story save?"]);
        HCheck(((SKLabelNode *)restart.children.firstObject).frame.size.width<=128.5);
        [hud clearMapWaypoint];
    }
    [hud checkpointResetFinished:YES];SKNode *restart=Named(hud,@"HarborMap:restart");
    HCheck([ButtonText(restart) isEqual:@"New story next launch"]&&((SKLabelNode *)restart.children.firstObject).frame.size.width<=128.5);
    puts("PASS: localized wide/compact map restart label fits and does not overlap clear waypoint.");
}
int main(int argc,const char *argv[]){
    @autoreleasepool {
        FSSetGame(@"HarborDistrict");
        if(argc>1&&!strcmp(argv[1],"--layout-only")){
            LocalizedLayout(argc>2?[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES]:HTestMapDirectory());return 0;
        }
        HCheck(MTLCreateSystemDefaultDevice());
        NSURL *map=argc>1?[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]:HTestMapDirectory();
        HSurvey *survey=[[HSurvey alloc]initWithDirectory:map error:nil];HCheck(survey);
        simd_float2 spawn=survey.spawn;
        NSData *pack=[NSJSONSerialization dataWithJSONObject:@[
            @{@"id":@"cold-test-start",@"title":@"Opening checkpoint",@"steps":@[
                @{@"kind":@"arrive",@"objective":@"Reach opening checkpoint",@"zone":@[@(spawn.x),@(spawn.y)],@"radius":@2}]},
            @{@"id":@"cold-test-hidden",@"title":@"Find the car",@"steps":@[
                @{@"kind":@"drive",@"target":@"parked-192",@"search":@[@-60,@-124.7],@"objective":@"Search the north curb.",@"moved":@"Follow the mark."}]}
        ] options:0 error:nil];
        NSURL *temporary=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
            URLByAppendingPathComponent:[@"HarborSessionCheckpoint-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
        NSFileManager *files=NSFileManager.defaultManager;
        @try {
            SCNScene *scene=nil;SCNNode *camera=nil;
            HSession *session=Session(map,pack,temporary,&scene,&camera);
            HWorld *world=[session valueForKey:@"_game"];HHUD *hud=(HHUD *)session.hud;
            HCheck(world.missions.missionIndex==0);
            [session tick:1.f/60 input:(HarborInput){0} viewport:Viewport];
            HCheck(world.missions.missionIndex==1&&world.carClue&&!world.targets.count);
            NSArray<NSURL *> *saved=[files contentsOfDirectoryAtURL:temporary includingPropertiesForKeys:nil options:0 error:nil];
            HCheck(saved.count==1&&[saved[0].pathExtension isEqual:@"json"]);
            NSURL *file=saved[0];NSData *original=[NSData dataWithContentsOfURL:file];HCheck(original.length>100);
            float time=world.elapsed;simd_float3 eye=camera.simdWorldPosition;
            session=nil;world=nil;hud=nil;scene=nil;camera=nil;

            session=Session(map,pack,temporary,&scene,&camera);
            world=[session valueForKey:@"_game"];hud=(HHUD *)session.hud;
            HCheck(world.missions.missionIndex==1&&fabsf(world.elapsed-time)<.001f&&world.carClue&&!world.targets.count);
            HCheck(simd_distance(camera.simdWorldPosition,eye)<.15f);
            hud.mapOpen=YES;[session tick:0 input:(HarborInput){0} viewport:Viewport];
            HCheck(scene.paused&&hud.mapOpen);
            for(int i=0;i<3;i++)HCheck(Named(hud,[NSString stringWithFormat:@"HarborMap:objective%d",i]).hidden);
            HCheck(Named(hud,@"HarborMap:route").hidden);
            SKLabelNode *brief=(SKLabelNode *)Named(hud,@"HarborMap:brief");
            HCheck([(brief.attributedText.string?:brief.text) containsString:@"Search the north curb"]);
            SKNode *restart=Named(hud,@"HarborMap:restart");HCheck(!restart.hidden);
            Tap(hud,restart);[session tick:0 input:(HarborInput){0} viewport:Viewport];
            HCheck([ButtonText(restart) isEqual:L10n(@"harbor.map.restart_confirm")]&&[[NSData dataWithContentsOfURL:file] isEqual:original]);
            [hud clearMapWaypoint];
            HCheck([ButtonText(restart) isEqual:L10n(@"harbor.map.restart")]);
            [hud confirmCheckpointRestart];[session tick:0 input:(HarborInput){0} viewport:Viewport];
            HCheck([files fileExistsAtPath:file.path]);
            [hud confirmCheckpointRestart];[session tick:0 input:(HarborInput){0} viewport:Viewport];
            HCheck(![files fileExistsAtPath:file.path]&&[ButtonText(restart) isEqual:L10n(@"harbor.map.restart_next")]);
            HCheck(world.missions.missionIndex==1&&world.elapsed==time); // no teardown/accidental in-session reset
            session=nil;world=nil;hud=nil;scene=nil;camera=nil;

            // Truncated save is preserved, not silently replaced at the
            // next successful mission. Explicit restart clears only this
            // disposable campaign. No real user's settings are touched.
            NSData *broken=[@"{\"version\":" dataUsingEncoding:NSUTF8StringEncoding];
            HCheck([broken writeToURL:file options:NSDataWritingAtomic error:nil]);
            session=Session(map,pack,temporary,&scene,&camera);
            world=[session valueForKey:@"_game"];hud=(HHUD *)session.hud;
            HCheck(world.missions.missionIndex==0);
            [session tick:1.f/60 input:(HarborInput){0} viewport:Viewport];
            HCheck(world.missions.missionIndex==1&&[[NSData dataWithContentsOfURL:file] isEqual:broken]);
            hud.mapOpen=YES;[session tick:0 input:(HarborInput){0} viewport:Viewport];
            [hud confirmCheckpointRestart];[hud confirmCheckpointRestart];[session tick:0 input:(HarborInput){0} viewport:Viewport];
            HCheck(![files fileExistsAtPath:file.path]);
            session=nil;world=nil;hud=nil;scene=nil;camera=nil;

            session=Session(map,pack,temporary,&scene,&camera);
            world=[session valueForKey:@"_game"];HCheck(world.missions.missionIndex==0&&world.elapsed==0);
            puts("PASS: real cold HSession restored native camera/clock/hidden search HUD; two-press reset and corrupt-save preservation; next launch fresh.");
        } @finally {[files removeItemAtURL:temporary error:nil];}
    }
    return 0;
}
