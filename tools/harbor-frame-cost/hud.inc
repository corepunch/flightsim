// Exercise the shared presentation path without changing the map's clock.
static void ExerciseMap(HSession *session,SCNRenderer *renderer) {
    HHUD *hud=(HHUD *)session.hud;
    const float clock=session.world.elapsed;
    SKNode *overview=[hud childNodeWithName:@"//HarborMap"];
    SKNode *layers=[hud childNodeWithName:@"//HarborChart:polygons"];
    SKNode *radar=layers.parent;
    HCheck(overview && !overview.children.count && radar && layers.children.count);
    for(SKShapeNode *n in layers.children) HCheck([n isKindOfClass:SKShapeNode.class] && !n.fillTexture);
    [hud setCheckpointResetAvailable:YES];
    hud.mapOpen=YES;
    [session tick:0 input:(HarborInput){0} viewport:ReviewSize];
    HCheck(renderer.scene.paused && overview.children.count && layers.parent!=radar);
    SKSpriteNode *chart=(SKSpriteNode *)[hud childNodeWithName:@"//HarborMap:chart"];
    HCheck(chart && !chart.texture && layers.parent.parent==chart);
    SKNode *reset=[hud childNodeWithName:@"//HarborMap:restart"];HCheck(reset&&!reset.hidden);
    [hud moveMapCursor:CGPointMake(35,21)];[hud confirmMapWaypoint];
    NSValue *pin=hud.waypoint;HCheck(pin);
    Draw(session,renderer,@"map",NO);PhotoCheck(@"map");
    [hud zoomMap:.4];[session tick:0 input:(HarborInput){0} viewport:CGSizeMake(959,721)];
    HCheck([hud.waypoint isEqual:pin] && session.world.elapsed==clock);
    [session tick:0 input:(HarborInput){0} viewport:ReviewSize];
    hud.mapOpen=NO;
    [session tick:0 input:(HarborInput){0} viewport:ReviewSize];
    HCheck(layers.parent==radar && !renderer.scene.paused && [hud.waypoint isEqual:pin]);
    Draw(session,renderer,@"radar",NO);PhotoCheck(@"radar");
    hud.mapOpen=YES;
    [session tick:0 input:(HarborInput){0} viewport:ReviewSize];
    HCheck([hud.waypoint isEqual:pin] && [hud childNodeWithName:@"//HarborMap:chart"]==chart);
    [hud clearMapWaypoint];hud.mapOpen=NO;
    [session tick:0 input:(HarborInput){0} viewport:ReviewSize];
    HCheck(!hud.waypoint && !renderer.scene.paused && session.world.elapsed==clock);
    printf("TEST map layers=%lu texture=0 pause zoom resize restart waypoint reopen\n",(unsigned long)layers.children.count);
}

static void RenderControl(id<MTLDevice> device,SCNScene *scene,SCNNode *cam) {
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene=scene;renderer.pointOfView=cam;
    Measure(@"ready");
    for(int i=0;i<12;i++){
        @autoreleasepool {
            id<MTLCommandBuffer> cb=[ReviewQueue commandBuffer];
            if(getenv("HUD_CLEAR")){
                id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:ReviewPass];
                [enc endEncoding];
            }else [renderer renderAtTime:0 viewport:(CGRect){.size=ReviewSize} commandBuffer:cb passDescriptor:ReviewPass];
            [cb commit];[cb waitUntilCompleted];HCheck(cb.status==MTLCommandBufferStatusCompleted);
        }
        if(!i)Measure(@"first");
    }
    Measure(@"twelve");
}
