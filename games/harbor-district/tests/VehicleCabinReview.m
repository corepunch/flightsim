// Matching actual SceneKit vehicle snapshots under fixed cameras and lights.
// This review changes only the cabin material multiplier between each
// paired image; the original untreated photo is the baseline.
#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

static id Paint(uint32_t rgb) { return CFBridgingRelease(HVehicleCreatePaintColor(rgb)); }

// SceneKit may canonicalize CGColor to a different color space or NSColor,
// so compare the actual sRGB components, not CF object equality. A nil
// default multiplier means neutral white; a non-neutral requested tint
// must still decode to the specified RGBA within one 8-bit channel step.
static BOOL MultiplierRGBA(id value,simd_float4 *result) {
    if(!value){*result=(simd_float4){1,1,1,1};return YES;}
    if([value isKindOfClass:NSColor.class]){
        NSColor *color=[(NSColor *)value colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if(!color)return NO;
        CGFloat r,g,b,a;[color getRed:&r green:&g blue:&b alpha:&a];
        *result=(simd_float4){r,g,b,a};return YES;
    }
    if([value isKindOfClass:NSNumber.class]){
        CGFloat q=[value doubleValue];
        if(!isfinite(q)||q<0||q>1)return NO;
        *result=(simd_float4){q,q,q,1};return YES;
    }
    if(CFGetTypeID((__bridge CFTypeRef)value)!=CGColorGetTypeID())return NO;
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGColorRef color=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,(__bridge CGColorRef)value,NULL);
    CGColorSpaceRelease(space);
    if(!color)return NO;
    BOOL valid=CGColorGetNumberOfComponents(color)==4;
    if(valid){
        const CGFloat *c=CGColorGetComponents(color);
        *result=(simd_float4){c[0],c[1],c[2],c[3]};
    }
    CGColorRelease(color);return valid;
}
static NSArray<SCNNode *> *Cabins(SCNNode *group) {
    NSMutableArray *nodes=[NSMutableArray array];
    for(SCNNode *node in group.childNodes)
        if([node.geometry.name isEqual:@"Vehicle:interior"]&&!node.hidden)[nodes addObject:node];
    return nodes;
}
static void CheckCabin(SCNNode *group,id photo,uint32_t tint,NSString *model,const char *stage) {
    NSArray *nodes=Cabins(group);
    fprintf(stderr,"CHECK %s %s %s cabin nodes=%lu expected=%06x\n",model.UTF8String,stage,group.name.UTF8String,(unsigned long)nodes.count,tint);
    HCheck(nodes.count);
    for(SCNNode *node in nodes){
        SCNMaterial *m=node.geometry.firstMaterial;
        HCheck(m.diffuse.contents==photo);
        id content=m.multiply.contents;
        simd_float4 actual={NAN,NAN,NAN,NAN};
        BOOL decoded=MultiplierRGBA(content,&actual);
        simd_float4 expected={(float)((tint>>16)&255)/255,(float)((tint>>8)&255)/255,(float)(tint&255)/255,1};
        fprintf(stderr,"  multiplier class=%s decoded=%d sRGB %.6f %.6f %.6f %.6f expected %.6f %.6f %.6f %.6f\n",
            content?NSStringFromClass([content class]).UTF8String:"nil",decoded,actual.x,actual.y,actual.z,actual.w,expected.x,expected.y,expected.z,expected.w);
        HCheck(decoded&&simd_reduce_max(simd_abs(actual-expected))<=1.f/255.f+.0001f);
        HCheck(node.geometry.geometryElements.count&&[node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count);
    }
}
static NSArray *Geometry(SCNNode *root) {
    NSMutableArray *result=[NSMutableArray array];
    [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop){
        SCNGeometry *g=node.geometry;if(!g)return;
        NSMutableArray *sources=[NSMutableArray array],*indices=[NSMutableArray array];
        for(SCNGeometrySource *source in g.geometrySources)
            [sources addObject:@[source.semantic,source.data,@(source.vectorCount),@(source.dataOffset),@(source.dataStride)]];
        for(SCNGeometryElement *e in g.geometryElements)
            [indices addObject:@[e.data,@(e.primitiveCount),@(e.primitiveType)]];
        [result addObject:@[g.name?:@"",sources,indices,[NSValue valueWithSCNMatrix4:node.transform],@(node.hidden)]];
    }];
    return result;
}
static NSArray *ExteriorMaterials(SCNNode *root) {
    NSMutableArray *result=[NSMutableArray array];
    [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop){
        SCNGeometry *g=node.geometry;
        if(!g||[g.name isEqual:@"Vehicle:interior"])return;
        for(SCNMaterial *m in g.materials)
            [result addObject:@[m,m.diffuse.contents?:NSNull.null,m.multiply.contents?:NSNull.null,
                m.reflective.contents?:NSNull.null,@(m.transparency),@(m.writesToDepthBuffer)]];
    }];
    return result;
}
static void CheckWindows(SCNNode *group) {
    NSUInteger count=0;
    for(SCNNode *node in group.childNodes){
        if(![node.geometry.name isEqual:@"Vehicle:window"]||node.hidden)continue;
        SCNMaterial *m=node.geometry.firstMaterial;
        HCheck(m.blendMode==SCNBlendModeAlpha&&!m.writesToDepthBuffer&&m.readsFromDepthBuffer);
        HCheck(m.transparency>0&&m.transparency<.5f&&m.reflective.contents);
        count++;
    }
    HCheck(count);
}
static SCNNode *Light(SCNScene *scene,SCNLightType type,uint32_t color,CGFloat intensity) {
    SCNNode *node=[SCNNode node];node.light=[SCNLight light];node.light.type=type;
    node.light.color=Paint(color);node.light.intensity=intensity;
    [scene.rootNode addChildNode:node];return node;
}
static void Shot(SCNRenderer *renderer,NSURL *output,NSString *name,simd_float3 eye,simd_float3 target) {
    SCNNode *camera=renderer.pointOfView;camera.simdPosition=eye;
    [camera simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
    NSImage *shot=[renderer snapshotAtTime:0 withSize:CGSizeMake(940,620) antialiasingMode:SCNAntialiasingModeMultisampling4X];
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:shot.TIFFRepresentation];
    NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck(png.length&&[png writeToURL:[output URLByAppendingPathComponent:name] atomically:NO]);
}
static void Pair(SCNRenderer *renderer,NSURL *output,HVehicleMounted *mounted,NSString *name,
                 simd_float3 eye,simd_float3 target,id neutral) {
    NSArray *signature=Geometry(mounted.near.parentNode),*exterior=ExteriorMaterials(mounted.near.parentNode);
    // Door splitting creates separate copies; change exactly the active
    // cabin materials, including the opened inner door, for this baseline.
    NSMapTable<SCNMaterial *,id> *original=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory|NSPointerFunctionsObjectPointerPersonality
        valueOptions:NSPointerFunctionsStrongMemory];
    for(SCNNode *node in Cabins(mounted.near)){
        SCNMaterial *m=node.geometry.firstMaterial;
        if(![original objectForKey:m])[original setObject:m.multiply.contents?:NSNull.null forKey:m];
        m.multiply.contents=neutral;
    }
    Shot(renderer,output,[name stringByAppendingString:@"-before.png"],eye,target);
    for(SCNMaterial *m in original.keyEnumerator){
        id prior=[original objectForKey:m];m.multiply.contents=prior==NSNull.null?nil:prior;
    }
    Shot(renderer,output,[name stringByAppendingString:@"-after.png"],eye,target);
    HCheck([signature isEqual:Geometry(mounted.near.parentNode)]&&[exterior isEqual:ExteriorMaterials(mounted.near.parentNode)]);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc>=2);
        NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];NSError *error=nil;
        HCheck([NSFileManager.defaultManager createDirectoryAtURL:output withIntermediateDirectories:YES attributes:nil error:&error]);
        NSURL *directory=[HDataDirectory() URLByAppendingPathComponent:@"vehicles"];
        NSArray<HCarModel *> *models=[HCarModel lineupIn:directory error:&error];
        NSArray<HCarModel *> *buses=[HCarModel busesIn:directory error:&error];HCheck(models.count==11&&buses.count==2&&!error);
        HVehicleArtLibrary *library=[HVehicleArtLibrary new];id neutral=SCNMaterial.material.multiply.contents;
        SCNScene *scene=[SCNScene scene];scene.background.contents=Paint(0xDFE4E9);
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(device);
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;
        SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];camera.camera.fieldOfView=32;
        camera.camera.projectionDirection=SCNCameraProjectionDirectionVertical;[scene.rootNode addChildNode:camera];renderer.pointOfView=camera;
        Light(scene,SCNLightTypeAmbient,0xE5F0FF,490);
        SCNNode *sun=Light(scene,SCNLightTypeDirectional,0xFFF2E5,850);sun.simdPosition=(simd_float3){-4,9,-3};
        [sun simdLookAt:(simd_float3){0,0,0}];
        sun.light.castsShadow=YES;sun.light.shadowMapSize=CGSizeMake(1024,1024);sun.light.orthographicScale=5;
        SCNFloor *floor=[SCNFloor floor];floor.reflectivity=0;floor.firstMaterial=[SCNMaterial material];
        floor.firstMaterial.diffuse.contents=Paint(0xD5DCE0);[scene.rootNode addChildNode:[SCNNode nodeWithGeometry:floor]];
        // An independent expected palette, not a query of production selector.
        NSDictionary *tints=@{@"regent":@0xF2E0CD,@"marlin":@0x9CC2DF,@"sirocco":@0x9CC2DF,@"pico":@0xB6CFDC,
            @"coral":@0xB6CFDC,@"estero":@0xD7E9ED,@"muelle":@0x9DB6D1,@"bahia":@0x9DB6D1,@"cayo":@0x9BD1BD,@"sierra":@0x9BD1BD};
        NSSet *capture=[NSSet setWithArray:@[@"regent",@"marlin",@"pico",@"muelle",@"sierra"]];
        id sharedPhoto=nil;
        for(HCarModel *model in [models arrayByAddingObjectsFromArray:buses]) @autoreleasepool {
            HVehicleArt *art=[library loadDirectory:directory profile:model error:&error];HCheck(art&&!error);
            SCNNode *root=[SCNNode node];[scene.rootNode addChildNode:root];
            HVehicleMounted *mounted=[art mountOn:root paint:0x488D9B disc:3 livery:-1 wear:0];
            SCNMaterial *cabin=Cabins(mounted.near).firstObject.geometry.firstMaterial;
            HCheck(cabin&&cabin.diffuse.contents);
            if(!sharedPhoto)sharedPhoto=cabin.diffuse.contents;
            HCheck(sharedPhoto==cabin.diffuse.contents);
            CGImageRef photo=(__bridge CGImageRef)sharedPhoto;
            HCheck(CGImageGetWidth(photo)==128&&CGImageGetHeight(photo)==128);
            NSNumber *rgb=tints[model.identifier];uint32_t tint=rgb?rgb.unsignedIntValue:0xFFFFFF;
            CheckCabin(mounted.near,sharedPhoto,tint,model.identifier,"mounted");CheckCabin(mounted.far,sharedPhoto,tint,model.identifier,"mounted");
            CheckWindows(mounted.near);CheckWindows(mounted.far);
            if([capture containsObject:model.identifier]){
                float height=model.height,front=model.halfSize.y;
                NSString *prefix=model.identifier;
                Pair(renderer,output,mounted,[prefix stringByAppendingString:@"-windshield"],
                    (simd_float3){-1.6f,height+1.25f,-front-3.0f},(simd_float3){0,height*.72f,-.35f},neutral);
                CheckCabin(mounted.near,sharedPhoto,tint,model.identifier,"after windshield pair");
                [art setOpening:.85f forPanel:HVehiclePanelFrontLeft on:mounted];
                CheckCabin(mounted.near,sharedPhoto,tint,model.identifier,"opened");CheckCabin(mounted.far,sharedPhoto,tint,model.identifier,"opened");
                Pair(renderer,output,mounted,[prefix stringByAppendingString:@"-open"],
                    (simd_float3){-3.2f,height+1.15f,-1.7f},(simd_float3){-.34f,height*.65f,-.26f},neutral);
                CheckCabin(mounted.near,sharedPhoto,tint,model.identifier,"after open pair");
                [art repaint:mounted to:0xBE352B];HCheck(mounted.finish.paint==0xBE352B);
                CheckCabin(mounted.near,sharedPhoto,tint,model.identifier,"repainted");CheckCabin(mounted.far,sharedPhoto,tint,model.identifier,"repainted");
                [art setDamage:(2u<<HDamageFrontLeftDoor) model:model on:mounted departing:nil];
                CheckCabin(mounted.near,sharedPhoto,tint,model.identifier,"damaged");CheckCabin(mounted.far,sharedPhoto,tint,model.identifier,"damaged");CheckWindows(mounted.near);
                [art setDamage:0 model:model on:mounted departing:nil];
                [art setOpening:0 forPanel:HVehiclePanelFrontLeft on:mounted];
                CheckCabin(mounted.near,sharedPhoto,tint,model.identifier,"restored");
            }
            printf("PASS %s original photo near/far multiplier=%06x clear glass, geometry unchanged%s\n",
                   model.identifier.UTF8String,rgb?rgb.unsignedIntValue:0xFFFFFF,[capture containsObject:model.identifier]?" paired camera, moving door, repaint and damage":"");
            [root removeFromParentNode];
        }
    }
    return 0;
}
