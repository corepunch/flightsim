// Actual native review: original HWorld service metadata + original bus
// mesh/art/materials, no manufactured routes, live actor moves or fake signs.
#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

static void Save(NSImage *image,NSURL *out,NSString *name){
    NSBitmapImageRep *rep=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    HCheck([rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]);
    HCheck([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToURL:[out URLByAppendingPathComponent:name] atomically:YES]);
}
static void Look(SCNNode *camera,simd_float3 eye,simd_float3 target){camera.simdPosition=eye;[camera simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];}
static void Light(SCNScene *scene,SCNLightType type,NSColor *color,float power,simd_float3 rotation){
    SCNNode *n=SCNNode.node;n.light=SCNLight.light;n.light.type=type;n.light.color=color;n.light.intensity=power;n.simdEulerAngles=rotation;[scene.rootNode addChildNode:n];
}
static void Texture(SCNMaterial *m,NSString *label,BOOL side){
    HCheck([m.name isEqual:[@"Transit display: " stringByAppendingString:label]]&&[m.lightingModelName isEqual:SCNLightingModelConstant]&&!m.doubleSided);
    HCheck(m.diffuse.contents&&CFGetTypeID((__bridge CFTypeRef)m.diffuse.contents)==CGImageGetTypeID());
    CGImageRef image=(__bridge CGImageRef)m.diffuse.contents;HCheck(image&&CGImageGetWidth(image)==(side?320:192)&&CGImageGetHeight(image)==(side?20:32));
    size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,w,h,8,w*4,rgb,kCGImageAlphaPremultipliedLast);CGColorSpaceRelease(rgb);HCheck(ctx);
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);const unsigned char *p=CGBitmapContextGetData(ctx);NSUInteger bright=0,dark=0;
    for(size_t i=0;i<w*h;i++,p+=4){if(p[0]>180&&p[1]>110&&p[2]<190)bright++;if(p[0]<30&&p[1]<30&&p[2]<30)dark++;}
    CGContextRelease(ctx);HCheck(bright>35&&dark>w*h/3); // populated, high-contrast actual native raster
}
static void Faces(HVehicleMounted *m,HBusRun *run){
    HCheck(m.transitSigns&&m.transitSigns.childNodes.count==4&&!m.transitSigns.hidden);
    NSUInteger tris=0;NSMutableSet *names=[NSMutableSet set];
    for(SCNNode *node in m.transitSigns.childNodes){
        HCheck(node.geometry&&!node.hidden&&!node.castsShadow&&![names containsObject:node.name]);[names addObject:node.name];
        BOOL side=[node.name hasSuffix:@"left"]||[node.name hasSuffix:@"right"];
        HCheck(node.geometry.geometryElements.count==1&&node.geometry.geometryElements[0].primitiveType==SCNGeometryPrimitiveTypeTriangles);
        tris+=node.geometry.geometryElements[0].primitiveCount;
        HCheck([node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.vectorCount==4);
        HCheck([node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject.vectorCount==4);
        HCheck([node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject.vectorCount==4);
        Texture(node.geometry.firstMaterial,side?run.sideSignText:run.frontSignText,side);
    }
    HCheck(tris==8);
}
int main(int argc,const char *argv[]){@autoreleasepool{
    if(argc!=3)return 2;id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(device);
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSError *error=nil;HWorld *world=[[HWorld alloc]initWithDirectory:map content:[@"[]" dataUsingEncoding:NSUTF8StringEncoding] error:&error];HCheck(world);
    NSArray *rows=world.city.busServices;HCheck(rows.count==3);
    SCNScene *scene=SCNScene.scene;scene.background.contents=[NSColor colorWithRed:.39 green:.45 blue:.50 alpha:1];
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.playing=YES;
    SCNNode *camera=SCNNode.node;camera.camera=SCNCamera.camera;camera.camera.fieldOfView=38;[scene.rootNode addChildNode:camera];renderer.pointOfView=camera;
    Light(scene,SCNLightTypeAmbient,[NSColor colorWithRed:.83 green:.91 blue:1 alpha:1],480,(simd_float3){0,0,0});
    Light(scene,SCNLightTypeDirectional,[NSColor colorWithRed:1 green:.96 blue:.87 alpha:1],900,(simd_float3){-.80,-.65,0});
    SCNFloor *floor=SCNFloor.floor;floor.reflectivity=0;floor.firstMaterial.diffuse.contents=[NSColor colorWithWhite:.44 alpha:1];SCNNode *ground=[SCNNode nodeWithGeometry:floor];ground.position=SCNVector3Make(0,-.015,0);[scene.rootNode addChildNode:ground];
    HVehicleArtLibrary *library=[HVehicleArtLibrary new];NSUInteger buses=0,stops=0,named=0;NSMutableSet *labels=[NSMutableSet set];double now=1;
    for(HCar *car in world.cars)if(car.bus)@autoreleasepool{
        HBusRun *run=car.bus;NSDictionary *row=nil;for(NSDictionary *candidate in rows)if([candidate[@"flow"] isEqual:car.flow])row=candidate;
        HCheck(row&&run.serviceName&&[run.serviceName isEqual:row[@"name"]]&&run.frontSignText.length&&run.sideSignText.length);++buses;[labels addObject:run.frontSignText];
        printf("%s %s front='%s' side='%s' original flow %ld\n",car.identifier.UTF8String,car.model.identifier.UTF8String,run.frontSignText.UTF8String,run.sideSignText.UTF8String,(long)car.flow.integerValue);
        for(HBusStop *stop in run.stops){++stops;if(stop.roadName.length)++named;printf("  real stop %.3f %.3f road '%s'\n",stop.sign.x,stop.sign.y,stop.roadName.UTF8String?:"unlabelled; service fallback");}
        HVehicleArt *art=[library required:car.model];SCNNode *root=SCNNode.node;[scene.rootNode addChildNode:root];HVehicleMounted *m=[art mountOn:root finish:HVehicleFinishForCar(car)];
        [art setTransitDisplay:run on:m];Faces(m,run);
        // Static copy exercises each real stop label, never mutates the live run or its itinerary.
        NSInteger oldNext=run.next;HBusRun *copy=[run copy];NSMutableIndexSet *seen=[NSMutableIndexSet indexSet];
        for(NSUInteger i=0;i<car.patrol.route.count-1&&seen.count<copy.stops.count;i++){
            [copy startAtIndex:i];if([seen containsIndex:copy.next])continue;[seen addIndex:copy.next];[art setTransitDisplay:copy on:m];Faces(m,copy);
        }
        HCheck(run.next==oldNext&&seen.count==run.stops.count);[art setTransitDisplay:run on:m];Faces(m,run);
        SCNNode *group=m.transitSigns;[art setOpening:1 forPanel:HVehiclePanelFrontRight on:m];HCheck(m.transitSigns==group);Faces(m,run);
        [art setOpening:0 forPanel:HVehiclePanelFrontRight on:m];HCheck(m.transitSigns==group);Faces(m,run);
        // Actual model close front and side views, same label under both LODs.
        SCNVector3 low,high;[[group childNodeWithName:@"Vehicle:transit-front" recursively:NO].geometry getBoundingBoxMin:&low max:&high];
        float header=(low.y+high.y)*.5f,end=car.model.halfSize.y-.07f;
        m.near.hidden=NO;m.far.hidden=YES;Look(camera,(simd_float3){0,header+.22f,-end-6},(simd_float3){0,1.55f,-end});
        Save([renderer snapshotAtTime:now+=.2 withSize:CGSizeMake(1100,620) antialiasingMode:SCNAntialiasingModeMultisampling4X],out,[NSString stringWithFormat:@"%@-front.png",car.identifier]);
        Look(camera,(simd_float3){4.8f,header+.12f,-end+1.50f},(simd_float3){car.model.halfSize.x,header-.48f,-end+1.50f});
        Save([renderer snapshotAtTime:now+=.2 withSize:CGSizeMake(1100,620) antialiasingMode:SCNAntialiasingModeMultisampling4X],out,[NSString stringWithFormat:@"%@-side.png",car.identifier]);
        m.near.hidden=YES;m.far.hidden=NO;Faces(m,run);Look(camera,(simd_float3){3.8f,header+.7f,-end-7},(simd_float3){0,1.55f,-end+1});
        Save([renderer snapshotAtTime:now+=.2 withSize:CGSizeMake(1100,620) antialiasingMode:SCNAntialiasingModeMultisampling4X],out,[NSString stringWithFormat:@"%@-farLOD.png",car.identifier]);
        [root removeFromParentNode];
    }
    printf("PASS %lu actual buses, %lu distinct service labels, %lu real stop model instances, %lu named from actual roads; sign group 8 triangles independent of LOD and door\n",(unsigned long)buses,(unsigned long)labels.count,(unsigned long)stops,(unsigned long)named);
    HCheck(buses==6&&labels.count==3&&stops==40&&named>0);return 0;
}}
