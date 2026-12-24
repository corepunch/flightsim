// Real production OBJ bake, native SceneKit material/normal/AO readback,
// actual DWorld station entry and normal-input walking. Never uses owner save.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "World.h"
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
@interface PropSaveWorld:DWorld @end
@implementation PropSaveWorld
- (NSURL *)saveURL {static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
#include "StationWalkWitness.h"
static BOOL before;static NSString *output;
static CGSize vp={1280,720};
static SCNNode *props(SCNScene *s){return [s.rootNode childNodeWithName:@"StationProps" recursively:YES];}
static SCNNode *named(SCNScene *s,NSString *name){for(SCNNode *n in props(s).childNodes)if([n.name isEqual:name])return n;return nil;}
static float component(SCNGeometrySource *s,NSUInteger i,int c){
    float f;const uint8_t *p=s.data.bytes;memcpy(&f,p+s.dataOffset+i*s.dataStride+c*sizeof(float),sizeof f);return f;
}
// Every authored location label must be actual wall ink, not a station
// prop or billboard. Native geometry is clipped to the underlying lightmap
// batch, with real alpha mask, no backing plate, no shadows and no depth write.
static void CheckWallInk(SCNScene *s,NSString *station) {
    NSDictionary *map=FSJSON(FSURL(@"maps",station,@"json"));NSUInteger signs=0,triangles=0;
    for(NSDictionary *row in map[@"props"]){
        NSString *label=row[@"sign"];if(!label.length)continue;
        CHECK([row[@"mesh"] isEqual:@"WallInk"]);NSArray *size=row[@"inkSize"];CHECK(size.count==2);
        simd_float3 center=JSONVec3(row,@"pos",0);float yaw=JSONFloat(row,@"yaw",0);
        simd_float3 normal={sinf(yaw),0,cosf(yaw)},right={cosf(yaw),0,-sinf(yaw)};
        float halfU=[size[0] floatValue]*.5f,halfV=[size[1] floatValue]*.5f;
        NSString *name=[@"wall-ink:" stringByAppendingString:label];__block NSUInteger found=0;
        [s.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            if(![n.name isEqual:name]||!n.geometry) return;
            SCNGeometry *g=n.geometry;SCNMaterial *m=g.firstMaterial;
            SCNGeometrySource *pos=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
            if(!pos||!pos.vectorCount)return;
            for(NSUInteger i=0;i<pos.vectorCount;i++){
                simd_float3 p={component(pos,i,0),component(pos,i,1),component(pos,i,2)};p-=center;
                if(fabsf(simd_dot(p,normal)-.003f)>.001f||fabsf(simd_dot(p,right))>halfU+.001f||fabsf(p.y)>halfV+.001f)return;
            }
            CHECK(n.parentNode.geometry&&m.multiply.mappingChannel==1&&m.multiply.contents==n.parentNode.geometry.firstMaterial.multiply.contents);
            CHECK(m.blendMode==SCNBlendModeAlpha&&!m.writesToDepthBuffer&&!n.castsShadow);
            CHECK([g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count==2);
            CHECK([m.diffuse.contents isKindOfClass:NSImage.class]);NSImage *im=m.diffuse.contents;
            NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation];CHECK(bmp&&bmp.hasAlpha);
            CHECK([bmp colorAtX:0 y:0].alphaComponent<.08f);
            BOOL glyph=NO;
            for(NSInteger y=0;y<bmp.pixelsHigh&&!glyph;y+=3)for(NSInteger x=0;x<bmp.pixelsWide;x+=3)
                if([bmp colorAtX:x y:y].alphaComponent>.92f){glyph=YES;break;}
            CHECK(glyph);
            for(SCNGeometryElement *e in g.geometryElements)found+=e.primitiveCount;
        }];
        CHECK(found>0);triangles+=found;signs++;
    }
    CHECK(signs>0&&![[props(s) childNodeWithName:@"Sign" recursively:YES] geometry]&&![[props(s) childNodeWithName:@"WallSign" recursively:YES] geometry]);
    printf("PASS %s: %zu actual transparent wall-ink location instances, %zu clipped BSP lightmap triangles, no signboard fallback\n",station.UTF8String,signs,triangles);
}
static void CheckScene(SCNScene *s,NSString *station) {
    if(before)return;
    CheckWallInk(s,station);
    SCNNode *root=props(s);CHECK(root && root.childNodes.count>0);
    NSDictionary *catalog=FSJSON(FSURL(@"data",@"station-props",@"json"))[@"models"];CHECK(catalog.count==46);
    NSUInteger total=0,groups=0,instanceCount=0;
    for(SCNNode *prop in root.childNodes){
        // A genuine cooked template has an enclosing node and actual
        // imported children. The zinc fallback is a single root geometry.
        CHECK(!prop.geometry&&prop.childNodes.count>0);NSDictionary *row=catalog[prop.name];CHECK(row);
        __block NSUInteger tris=0;__block BOOL side=NO;__block float lo=1,hi=0;
        [prop enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            SCNGeometry *g=n.geometry;if(!g)return;
            SCNGeometrySource *normal=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
            SCNGeometrySource *color=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
            SCNGeometrySource *uv=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
            SCNGeometrySource *tangent=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTangent].firstObject;
            if(!(normal&&color&&uv&&tangent&&normal.floatComponents&&color.floatComponents)){
                fprintf(stderr,"native prop %s missing semantics; normal=%d color=%d uv=%d tangent=%d float-normal=%d float-color=%d\n",
                  prop.name.UTF8String,normal!=nil,color!=nil,uv!=nil,tangent!=nil,normal.floatComponents,color.floatComponents);
            }
            CHECK(normal&&color&&uv&&tangent&&normal.floatComponents&&color.floatComponents);
            CHECK(color.vectorCount==normal.vectorCount&&uv.vectorCount==normal.vectorCount&&tangent.vectorCount==normal.vectorCount);
            for(NSUInteger i=0;i<normal.vectorCount;i++){
                float x=component(normal,i,0),y=component(normal,i,1),z=component(normal,i,2),c=component(color,i,0);
                CHECK(fabsf(x*x+y*y+z*z-1)<.001f&&c>=.4199f&&c<=1.0001f);
                side|=fabsf(y)<.2f;lo=fminf(lo,c);hi=fmaxf(hi,c);
            }
            for(SCNGeometryElement *e in g.geometryElements)tris+=e.primitiveCount;
            for(SCNMaterial *m in g.materials) CHECK([m.diffuse.contents isKindOfClass:NSImage.class]);
            CHECK(n.castsShadow);
        }];
        CHECK(side&&lo<.98f&&hi>lo&&tris==[row[@"triangles"] unsignedIntegerValue]);
        total+=tris;groups+=[row[@"materials"] count];++instanceCount;
    }
    SCNNode *contacts=[s.rootNode childNodeWithName:@"StationPropContacts" recursively:YES];
    CHECK(contacts&&contacts.geometry.geometryElementCount==1&&!contacts.castsShadow);
    CHECK(contacts.geometry.firstMaterial.writesToDepthBuffer==NO);
    printf("PASS %s: %zu real art instances, %zu actual triangles and %zu material groups (not hardware draw calls), normal/color/UV/tangent sources, one contact batch\n",station.UTF8String,instanceCount,total,groups);
}
static NSData *Snapshot(SCNScene *s,SCNNode *cam,NSString *file,CGSize size) {
    SCNRenderer *r=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];CHECK(r);
    r.scene=s;r.pointOfView=cam;r.autoenablesDefaultLighting=NO;
    [SCNTransaction flush];NSImage *img=[r snapshotAtTime:1 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
    CHECK(img);NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];CHECK(bmp);
    NSData *png=[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}];CHECK(png.length>1000);
    CHECK([png writeToFile:[output stringByAppendingPathComponent:file] atomically:YES]);return png;
}
static void Closeup(SCNScene *game,NSString *name) {
    SCNNode *original=named(game,name);CHECK(original);
    SCNNode *n=original.clone;n.simdPosition=(simd_float3){0};n.simdOrientation=simd_quaternion(0,(simd_float3){0,1,0});
    SCNScene *scene=[SCNScene scene];scene.background.contents=[NSColor colorWithRed:.09 green:.11 blue:.13 alpha:1];
    [scene.rootNode addChildNode:n];
    SCNVector3 lo,hi;CHECK([n getBoundingBoxMin:&lo max:&hi]);
    simd_float3 a={lo.x,lo.y,lo.z},b={hi.x,hi.y,hi.z},focus=(a+b)*.5f;
    float extent=simd_reduce_max(b-a);SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];
    camera.camera.usesOrthographicProjection=YES;camera.camera.orthographicScale=extent*.70f;camera.camera.zNear=.01;camera.camera.zFar=100;
    camera.simdPosition=focus+(simd_float3){extent*1.1f,extent*.85f,extent*2.7f};[camera simdLookAt:focus];[scene.rootNode addChildNode:camera];
    NSData *ao=Snapshot(scene,camera,[name stringByAppendingString:@"-close.png"],CGSizeMake(600,600));
    if([name isEqual:@"CryoCanister"]&&!before){
        // Isolate actual vertex AO. Same production materials, normals, UVs,
        // projection and all geometry; strip only the optional color source.
        [n enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop){
            SCNGeometry *geometry=node.geometry;if(!geometry)return;
            NSMutableArray *sources=[NSMutableArray array];
            for(SCNGeometrySource *source in geometry.geometrySources)
                if(![source.semantic isEqual:SCNGeometrySourceSemanticColor])[sources addObject:source];
            SCNGeometry *without=[SCNGeometry geometryWithSources:sources elements:geometry.geometryElements];
            without.materials=geometry.materials;node.geometry=without;
        }];
        NSData *plain=Snapshot(scene,camera,@"CryoCanister-no-vertex-ao.png",CGSizeMake(600,600));
        NSBitmapImageRep *a=[NSBitmapImageRep imageRepWithData:ao],*b=[NSBitmapImageRep imageRepWithData:plain];
        CHECK(a.pixelsWide==b.pixelsWide&&a.pixelsHigh==b.pixelsHigh);
        NSUInteger changed=0,brighter=0;
        for(NSInteger y=0;y<a.pixelsHigh;y+=2)for(NSInteger x=0;x<a.pixelsWide;x+=2){
            NSColor *u=[[a colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace],*v=[[b colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            float delta=(v.redComponent-u.redComponent)*.2126f+(v.greenComponent-u.greenComponent)*.7152f+(v.blueComponent-u.blueComponent)*.0722f;
            if(fabsf(delta)>.012f)changed++;if(delta>.012f)brighter++;
        }
        printf("PASS real Metal vertex AO readback: %zu sampled pixels differ, %zu brighter without AO\n",changed,brighter);
        CHECK(changed>25&&brighter>changed/2);
    }
}
static void FramePitch(DWorld *w,DRenderer *r,SCNScene *s,SCNNode *cam,simd_float3 target,float pitch,NSString *file) {
    simd_float3 d=target-w.player.position;
    [w step:1.f/60 input:(DInput){.lookDelta=(simd_float2){atan2f(d.x,d.z)-w.lookYaw,pitch-w.lookPitch}}];
    for(int i=0;i<120;i++){[w step:1.f/60 input:(DInput){0}];[r sync:1.f/60 viewport:vp];}
    Snapshot(s,cam,file,vp);
}
static void Frame(DWorld *w,DRenderer *r,SCNScene *s,SCNNode *cam,simd_float3 target,NSString *file) {
    FramePitch(w,r,s,cam,target,-.03f,file);
}
static void Steward(DWorld *w){
    DPerson *steward=nil;
    for(DPerson *p in w.crew)if([p.identifier isEqualToString:@"freeport-duty-steward"])steward=p;
    CHECK(steward&&[steward.role isEqual:@"mess"]);CHECK(w.crew.count==3);
    BOOL mess=NO,galley=NO;float travel=0;simd_float3 last=steward.position;
    for(int tick=0;tick<3600;tick++){
        [w step:1.f/30 input:(DInput){0}];
        float step=simd_distance(steward.position,last);CHECK(isfinite(step)&&step<.15f);
        travel+=step;last=steward.position;
        if(![steward.dutyState isEqual:@"working"])continue;
        if([steward.dutyDestination isEqual:@"mess-floor"]){
            CHECK(hypotf(last.x+3.55f,last.z-30.60f)<.03f);mess=YES;
        }else if([steward.dutyDestination isEqual:@"galley-work"]){
            CHECK(hypotf(last.x-4.f,last.z-32.f)<.03f);galley=YES;
        }
    }
    CHECK(mess&&galley&&steward.dutyVisits>=3&&travel>20.f);
    printf("PASS physical Freeport steward: %lu actual duty visits, %.2fm on real floor, both designed work posts\n",(unsigned long)steward.dutyVisits,travel);
}
static void ClinicDuty(DWorld *w) {
    DPerson *med=nil;
    for(DPerson *p in w.crew)if([p.identifier isEqualToString:@"helix-duty-med-tech"])med=p;
    CHECK(med&&[med.role isEqual:@"medical"]);
    NSMutableSet *visits=[NSMutableSet set];
    NSDictionary *posts=FSJSON(FSURL(@"maps",@"crew-shifts",@"json"))[@"interiors"][@"helix"][@"posts"];
    float travel=0;simd_float3 last=med.position;
    for(int tick=0;tick<5400;tick++){
        [w step:1.f/30 input:(DInput){0}];
        float step=simd_distance(med.position,last);CHECK(isfinite(step)&&step<.15f);
        travel+=step;last=med.position;
        if(![med.dutyState isEqual:@"working"])continue;
        NSString *destination=med.dutyDestination;
        if(![@[@"check-bed",@"check-bed2",@"sample-receive"] containsObject:destination])continue;
        simd_float3 p=JSONVec3(posts[destination],@"pos",0);
        CHECK(hypotf(last.x-p.x,last.z-p.z)<.04f);
        [visits addObject:destination];
    }
    CHECK(visits.count==3&&med.dutyVisits>=3&&travel>20.f);
    printf("PASS physical Helix medical duty: %lu genuine visits, %.2fm on real floor, all three original care posts\n",(unsigned long)med.dutyVisits,travel);
}
int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc>=2);output=[NSString stringWithUTF8String:argv[1]];before=argc>2;
    CHECK([[NSFileManager defaultManager] createDirectoryAtPath:output withIntermediateDirectories:YES attributes:nil error:NULL]);
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);CHECK(MTLCreateSystemDefaultDevice());
    DWorld *w=[[PropSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    SCNScene *scene=[SCNScene scene];SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];[scene.rootNode addChildNode:camera];
    WorldScene *sw=[[WorldScene alloc]initWithParent:scene.rootNode];
    DRenderer *r=[[DRenderer alloc]initWithWorld:w scene:scene camera:camera parent:scene.rootNode worldScene:sw];[r sync:0 viewport:vp];CHECK(w&&sw.renderer);
    CheckScene(scene,@"drift");
    if(!before){Closeup(scene,@"CargoLoader");Closeup(scene,@"Crane");Closeup(scene,@"CryoCanister");Closeup(scene,@"ReceivingDeskControls");}
    const simd_float3 receiving[]={{0,0,45},{0,0,54},{-12.5,0,54},{-15,0,54.8},{-15,0,53.42}};
    Walk(w,receiving,sizeof(receiving)/sizeof(*receiving));
    Frame(w,r,scene,camera,(simd_float3){-22.74,1.49,51.62},@"receiving-game.png");
    const simd_float3 loaderView[]={{-15,0,54.8}};
    Walk(w,loaderView,sizeof(loaderView)/sizeof(*loaderView));
    Frame(w,r,scene,camera,(simd_float3){-14.8,.65,58.4},@"loader-game.png");
    const simd_float3 back[]={{-12.5,0,54},{0,0,54},{0,0,45}};
    Walk(w,back,sizeof(back)/sizeof(*back));
    DCraft *ship=[w craftNamed:w.trade.ledger.ship];CHECK(ship);
    w.player.position=ship.position+(simd_float3){0,0,4};[w step:1.f/60 input:(DInput){.confirm=true}];
    CHECK(w.aboard&&[w.interior isEqual:@"ship"]);[r sync:0 viewport:vp];
    CheckScene(scene,@"ship");if(!before)Closeup(scene,@"BridgeConsole");
    const simd_float3 cabin[]={{0,.65,7},{0,.65,10},{0,.65,15},{0,.65,21},{0,.65,24.4}};
    Walk(w,cabin,sizeof(cabin)/sizeof(*cabin));Frame(w,r,scene,camera,(simd_float3){-2.8,1.75,24.4},@"bridge-game.png");
    if(!before){
        // Same shipping renderer enters each real station and loads all
        // placements, including the unchanged Freeport sidecar.
        for(NSString *sid in @[@"sluice",@"cinder",@"helix"]){
            NSMutableDictionary *st=[[w careerState] mutableCopy];st[@"dock"]=sid;st[@"lastDock"]=sid;
            CHECK([w loadCareer:st]&&[w.interior isEqual:sid]);[r sync:0 viewport:vp];CHECK(sw.renderer);CheckScene(scene,sid);
        }
        NSURL *legacy=[[NSBundle mainBundle].resourceURL URLByAppendingPathComponent:@"legacy-no-color.scn"];
        SCNScene *old=[SCNScene sceneWithURL:legacy options:nil error:NULL];CHECK(old);
        __block BOOL seen=NO;[old.rootNode enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop){
            if(!node.geometry)return;seen=YES;CHECK(![node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].count);
        }];CHECK(seen);
    }
    // Actual same entry, inputs and orbit camera both before and after the
    // galley fit-out. A staged baseline is current shipped PR art, not a
    // replacement map or artist screenshot. No private actor pack needed.
    NSMutableDictionary *freeport=[[w careerState] mutableCopy];freeport[@"dock"]=@"freeport";freeport[@"lastDock"]=@"freeport";
    CHECK([w loadCareer:freeport]&&[w.interior isEqual:@"freeport"]);[r sync:0 viewport:vp];CHECK(sw.renderer);
    CheckScene(scene,@"freeport");Steward(w);
    if(!before){Closeup(scene,@"GalleyWashKit");Closeup(scene,@"GalleyDishRack");Closeup(scene,@"GalleyHotLine");Closeup(scene,@"GalleyCookware");Closeup(scene,@"GalleyChiller");Closeup(scene,@"GalleyMealTray");Closeup(scene,@"MessTable");Closeup(scene,@"MessBench");Closeup(scene,@"MessNotice");Closeup(scene,@"MessWasteSort");}
    const simd_float3 messApproach[]={{0,0,9},{3.5,0,11.8}};
    Walk(w,messApproach,sizeof(messApproach)/sizeof(*messApproach));
    FramePitch(w,r,scene,camera,(simd_float3){0,3.8,23.8},.12f,@"freeport-wall-wayfinding.png");
    const simd_float3 messEntry[]={{4.4,0,20.8},{5.7,0,23.1},{5.7,0,26.2},{4,0,26.6}};
    Walk(w,messEntry,sizeof(messEntry)/sizeof(*messEntry));
    FramePitch(w,r,scene,camera,(simd_float3){6.35,1.3,31.25},-.10f,@"galley-entry.png");
    const simd_float3 washView[]={{3.7,0,28.25}};
    Walk(w,washView,sizeof(washView)/sizeof(*washView));FramePitch(w,r,scene,camera,(simd_float3){6.1,1.1,28.0},-.16f,@"galley-wash.png");
    const simd_float3 cookView[]={{3.7,0,30.25}};
    Walk(w,cookView,sizeof(cookView)/sizeof(*cookView));FramePitch(w,r,scene,camera,(simd_float3){6.3,1.15,31.25},-.12f,@"galley-hot.png");
    const simd_float3 serveView[]={{3.5,0,33.2}};
    Walk(w,serveView,sizeof(serveView)/sizeof(*serveView));FramePitch(w,r,scene,camera,(simd_float3){6.7,1.2,34.4},-.08f,@"galley-serving.png");
    const simd_float3 dining[]={{3.6,0,26.5},{-3.55,0,26.5},{-3.55,0,30.6}};
    Walk(w,dining,sizeof(dining)/sizeof(*dining));FramePitch(w,r,scene,camera,(simd_float3){-5.65,1.0,32.8},-.15f,@"mess-dining.png");
    const simd_float3 nearerTable[]={{-3.55,0,31.8}};
    Walk(w,nearerTable,sizeof(nearerTable)/sizeof(*nearerTable));
    FramePitch(w,r,scene,camera,(simd_float3){-5.65,.85f,32.8},-.20f,@"mess-table-close.png");
    FramePitch(w,r,scene,camera,(simd_float3){-4.4,1.8f,35.8},-.02f,@"mess-notice.png");
    FramePitch(w,r,scene,camera,(simd_float3){-7.75,1.1f,35.27},-.09f,@"mess-recycling.png");
    const simd_float3 depart[]={{-3.55,0,26.5},{-5.7,0,25.1},{-5.7,0,23.0},{-4.4,0,20.8},{-3.5,0,11.8},{0,0,9}};
    Walk(w,depart,sizeof(depart)/sizeof(*depart));
    // Actual Helix normal-input route from the authored start to both beds
    // and sample-prep worktop, then the same original isolation exit.
    NSMutableDictionary *helix=[[w careerState] mutableCopy];helix[@"dock"]=@"helix";helix[@"lastDock"]=@"helix";
    CHECK([w loadCareer:helix]&&[w.interior isEqual:@"helix"]);[r sync:0 viewport:vp];CheckScene(scene,@"helix");
    ClinicDuty(w);
    if(!before){Closeup(scene,@"ClinicalBed");Closeup(scene,@"ClinicalHeadwall");Closeup(scene,@"ClinicalPrepCabinet");Closeup(scene,@"ClinicalAnalyzer");}
    const simd_float3 clinicEntry[]={{0,0,9},{0,0,11.3},{0,0,17},{-7,0,17},{-15.9,0,16.75},{-16.5,0,18.9}};
    Walk(w,clinicEntry,sizeof(clinicEntry)/sizeof(*clinicEntry));
    FramePitch(w,r,scene,camera,(simd_float3){-17.8,3.68,19.0},.20f,@"clinical-wall-wayfinding.png");
    const simd_float3 clinicInside[]={{-22,0,18.9}};
    Walk(w,clinicInside,sizeof(clinicInside)/sizeof(*clinicInside));
    FramePitch(w,r,scene,camera,(simd_float3){-24.25,1.3,15.25},-.07f,@"clinical-entry.png");
    const simd_float3 firstBed[]={{-22,0,16.0}};
    Walk(w,firstBed,sizeof(firstBed)/sizeof(*firstBed));
    FramePitch(w,r,scene,camera,(simd_float3){-24.55,.9,15.25},-.15f,@"clinical-bed.png");
    const simd_float3 prep[]={{-20.1,0,16.2}};
    Walk(w,prep,sizeof(prep)/sizeof(*prep));
    FramePitch(w,r,scene,camera,(simd_float3){-19.85,.95,13.84},-.18f,@"clinical-worktop.png");
    const simd_float3 secondBed[]={{-22,0,16.0},{-22,0,18.9},{-22,0,21.5}};
    Walk(w,secondBed,sizeof(secondBed)/sizeof(*secondBed));
    FramePitch(w,r,scene,camera,(simd_float3){-24.55,1.0,22.0},-.13f,@"clinical-bed2.png");
    const simd_float3 clinicExit[]={{-22,0,18.9},{-16.5,0,18.9},{-15.9,0,16.75},{-7,0,17},{0,0,17},{0,0,9}};
    Walk(w,clinicExit,sizeof(clinicExit)/sizeof(*clinicExit));
    return 0;
}}
