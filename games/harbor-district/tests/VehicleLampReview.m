// Native shared vehicle material/light-state test and actual stock player entry.
#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>
static NSUInteger CheckLamps(HVehicleMounted*m,float expected){
    NSUInteger count=0;
    for(SCNNode *root in @[m.near,m.far])
        for(SCNNode *node in root.childNodes)for(SCNMaterial *material in node.geometry.materials){
            if(![material.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"vehicleNight"])continue;
            HCheck(fabsf([[material valueForKey:@"vehicleNight"] floatValue]-expected)<.016f);count++;
        }
    HCheck(count>0);return count;
}
static void Shared(HVehicleArtLibrary*library,HCarModel*model){
    HVehicleArt*art=[library required:model];HVehicleFinish finish={0x537F9A,0,-1,0};
    HVehicleMounted*a=[art mountOn:SCNNode.node finish:finish],*b=[art mountOn:SCNNode.node finish:finish];
    [library applyNightLighting:.86f];CheckLamps(a,.86f);CheckLamps(b,.86f);
    [art setLampPower:NO on:a];CheckLamps(a,0);CheckLamps(b,.86f);
    NSMapTable<SCNMaterial *,SCNMaterial *> *darkByBright=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality
                                                                            valueOptions:NSPointerFunctionsStrongMemory];
    NSUInteger sharedBindings=0;
    for(NSUInteger lod=0;lod<2;++lod){
        NSArray *dark=(lod?a.far:a.near).childNodes,*bright=(lod?b.far:b.near).childNodes;HCheck(dark.count==bright.count);
        for(NSUInteger i=0;i<dark.count;++i){
            SCNGeometry *x=[dark[i] geometry],*y=[bright[i] geometry];if(x==y)continue;
            HCheck(x.geometrySources.count==y.geometrySources.count&&x.geometryElements.count==y.geometryElements.count);
            for(NSUInteger j=0;j<x.geometrySources.count;++j)HCheck([x.geometrySources[j].data isEqual:y.geometrySources[j].data]);
            for(NSUInteger j=0;j<x.geometryElements.count;++j)HCheck([x.geometryElements[j].data isEqual:y.geometryElements[j].data]);
            for(NSUInteger j=0;j<x.materials.count;++j) {
                SCNMaterial *darkMaterial=x.materials[j],*brightMaterial=y.materials[j];
                if (![darkMaterial.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"vehicleNight"]) {
                    HCheck(darkMaterial==brightMaterial);
                    continue;
                }
                HCheck(darkMaterial!=brightMaterial);
                SCNMaterial *known=[darkByBright objectForKey:brightMaterial];
                if (known) {HCheck(known==darkMaterial);sharedBindings++;}
                else [darkByBright setObject:darkMaterial forKey:brightMaterial];
            }
        }
    }
    printf("LAMP ALIASES %s %lu shared opposite-state bindings\n",model.identifier.UTF8String,(unsigned long)sharedBindings);
    [library applyNightLighting:0];CheckLamps(a,0);CheckLamps(b,0);
    [library applyNightLighting:.63f];CheckLamps(a,0);CheckLamps(b,.63f);
    [art setOpening:.7f forPanel:HVehiclePanelFrontLeft on:a];CheckLamps(a,0);CheckLamps(b,.63f);
    [art setDamage:(3u<<HDamageFrontLeftDoor) model:model on:a departing:nil];CheckLamps(a,0);CheckLamps(b,.63f);
    [art repaint:a to:0xA14831];CheckLamps(a,0);CheckLamps(b,.63f);
    [art setLampPower:YES on:a];CheckLamps(a,.63f);CheckLamps(b,.63f);
    [art setLampPower:NO on:a];CheckLamps(a,0);CheckLamps(b,.63f);
    [art setOpening:0 forPanel:HVehiclePanelFrontLeft on:a];
    [art setDamage:0 model:model on:a departing:nil];CheckLamps(a,0);CheckLamps(b,.63f);
    [art setLampPower:YES on:a];CheckLamps(a,.63f);CheckLamps(b,.63f);
    printf("LAMP MATERIAL PASS %s identical source/index data, independent day/night/parked/occupied, real panel split/dent/repaint\n",model.identifier.UTF8String);
}
static HVehicleMounted *Mounted(HRenderer*r,NSString *identifier){
    id view=[r valueForKey:@"vehicles"][identifier];return [view valueForKey:@"mounted"];
}
static void LampSnapshot(SCNRenderer*r,HRenderer*v,HWorld*w,simd_float4x4 pose,NSURL*out,NSString *name){
    CGSize size={1280,720};
    for(int k=0;k<8;++k){[v publishWorld:w dt:1.f/60 viewport:size cameraPose:&pose];[SCNTransaction flush];}
    NSBitmapImageRep *rep=[NSBitmapImageRep imageRepWithData:[r snapshotAtTime:w.elapsed withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X].TIFFRepresentation];
    NSData *jpg=[rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.85}];
    HCheck([jpg writeToURL:[out URLByAppendingPathComponent:name] atomically:YES]);
}
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc>=3);FSSetGame(@"HarborDistrict");HVehicleArtLibrary *library=[HVehicleArtLibrary new];NSURL *vehicles=[HDataDirectory() URLByAppendingPathComponent:@"vehicles"];
    NSArray<HCarModel *> *models=[HCarModel lineupIn:vehicles error:nil];HCheck(models.count>=9);
    for(HCarModel *m in models)Shared(library,m);
    // Legacy atlas fascia/tail lamps and real bus atlas are included too.
    Shared(library,HCarModel.sedan);
    for(HCarModel *m in [HCarModel busesIn:vehicles error:nil]){
        HVehicleArt *art=[library required:m];HVehicleMounted *a=[art mountOn:SCNNode.node finish:(HVehicleFinish){0xFFFFFF,0,-1,0}],*b=[art mountOn:SCNNode.node finish:(HVehicleFinish){0xFFFFFF,0,-1,0}];
        [library applyNightLighting:.82f];[art setLampPower:NO on:a];CheckLamps(a,0);CheckLamps(b,.82f);[art setLampPower:YES on:a];CheckLamps(a,.82f);
        printf("LAMP PACK PASS %s normal coach fascia/tail variant\n",m.identifier.UTF8String);
    }
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil]);
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene *gallery=[[WorldScene alloc]initWithParent:scene.rootNode];__attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:gallery];
    HWorld*w=[session valueForKey:@"game"];HRenderer*v=[session valueForKey:@"renderer"];HCheck(w&&v);
    HCar *car=nil;for(HCar*c in w.cars)if([c.identifier isEqual:@"parked-0"])car=c;HCheck(car&&!car.civilianDriver&&car.speed==0);
    simd_float2 front=HForward(car.yaw),right={-front.y,front.x};
    SCNNode *probe=SCNNode.node;simd_float2 eye=0;NSNumber *g=nil;
    for(int k=0;k<8;++k){eye=car.position+front*(5.2f+.25f*(k/2))+right*(k%2?2.7f:-2.7f);
        g=[w.city groundSurfaceAt:eye];if(g&&![w.city blocks:eye radius:.3f altitude:g.floatValue travelHeight:nil])break;g=nil;}
    HCheck(g);probe.simdPosition=(simd_float3){eye.x,g.floatValue+1.65f,eye.y};float ground=[w.city surface:car.position from:nil];
    [probe lookAt:(SCNVector3){car.position.x,ground+.85f,car.position.y}];simd_float4x4 camera=probe.simdTransform;
    SCNRenderer*r=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];r.scene=scene;r.pointOfView=cam;HCheck(r.device);
    LampSnapshot(r,v,w,camera,out,@"01-real-unattended-car.jpg");HVehicleMounted *same=Mounted(v,car.identifier);HCheck(same&&v.soundNight>.8f);CheckLamps(same,0);
    [w tick:(HarborInput){.interact=true} dt:1.f/60 aspect:16.f/9];
    for(int tick=0;tick<60*20&&(![w.occupiedCar isEqual:car.identifier]||[w valueForKey:@"carTransition"]);++tick)
        [w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
    HCheck(w.currentCar==car&&![w valueForKey:@"carTransition"]);
    LampSnapshot(r,v,w,camera,out,@"02-real-seated-driver.jpg");HCheck(Mounted(v,car.identifier)==same);CheckLamps(same,v.soundNight);
    [w tick:(HarborInput){.interact=true} dt:1.f/60 aspect:16.f/9];
    for(int tick=0;tick<60*20&&(w.occupiedCar||[w valueForKey:@"carTransition"]);++tick)
        [w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
    HCheck(!w.occupiedCar&&w.player.activity==HActivityOnFoot);
    LampSnapshot(r,v,w,camera,out,@"03-real-unattended-after-exit.jpg");HCheck(Mounted(v,car.identifier)==same);CheckLamps(same,0);
    puts("PASS actual stock player entered and exited the same native parked car; its independent lamp material followed real driver state; no topology or other car changed.");
    return 0;
}}