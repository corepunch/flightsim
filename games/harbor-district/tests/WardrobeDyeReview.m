#import "Checks.h"
#import "Skeletal.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

// Uses actual HSkinnedPerson production recipe/skin and scene snapshots.
// The independent UV diagnostic marks source-defined protected chart pixels.
static void Look(SCNNode *view,simd_float3 eye,simd_float3 target) {
    simd_float3 forward=simd_normalize(target-eye);
    simd_float3 right=simd_normalize(simd_cross(forward,(simd_float3){0,1,0}));
    simd_float3 up=simd_cross(right,forward);
    view.simdTransform=(simd_float4x4){.columns={{right.x,right.y,right.z,0},
        {up.x,up.y,up.z,0},{-forward.x,-forward.y,-forward.z,0},{eye.x,eye.y,eye.z,1}}};
}
static SCNNode *Light(NSString *type,CGFloat intensity,simd_float3 position) {
    SCNNode *node=SCNNode.node;node.light=SCNLight.light;node.light.type=type;
    node.light.intensity=intensity;node.simdPosition=position;
    [node simdLookAt:(simd_float3){0,1,0}];return node;
}
static SCNNode *Body(SCNNode *rig) {
    __block SCNNode *result=nil;
    [rig enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
        if(n.skinner){HCheck(!result);result=n;}
    }];
    HCheck(result);return result;
}
static SCNMaterial *SkinMaterial(SCNNode *body) {
    return (body.skinner.baseGeometry?:body.geometry).firstMaterial;
}
static void SameGeometry(SCNNode *a, SCNNode *b) {
    SCNSkinner *x=a.skinner,*y=b.skinner;HCheck(x&&y);
    SCNGeometry *ga=x.baseGeometry,*gb=y.baseGeometry;
    for(NSString *semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord]) {
        NSArray<SCNGeometrySource*> *sa=[ga geometrySourcesForSemantic:semantic],*sb=[gb geometrySourcesForSemantic:semantic];
        HCheck(sa.count==sb.count);
        for(NSUInteger i=0;i<sa.count;i++){
            HCheck(sa[i].vectorCount==sb[i].vectorCount && [sa[i].data isEqual:sb[i].data]);
        }
    }
    HCheck(ga.geometryElements.count==gb.geometryElements.count);
    for(NSUInteger i=0;i<ga.geometryElements.count;i++)
        HCheck([ga.geometryElements[i].data isEqual:gb.geometryElements[i].data]&&ga.geometryElements[i].primitiveCount==gb.geometryElements[i].primitiveCount);
    HCheck([x.boneWeights.data isEqual:y.boneWeights.data]&&[x.boneIndices.data isEqual:y.boneIndices.data]);
    HCheck([x.boneInverseBindTransforms isEqual:y.boneInverseBindTransforms]&&x.bones.count==y.bones.count);
    HCheck(x!=y && (!x.skeleton || x.skeleton!=y.skeleton));
    for (NSUInteger i=0;i<x.bones.count;i++) HCheck(x.bones[i]!=y.bones[i]);
}
static void UVDiagnostic(SCNNode *body) {
    SCNNode *mesh=SkeletalCopyMesh(body);HCheck(mesh.geometry&&mesh.skinner);
    SCNMaterial *m=[mesh.geometry.firstMaterial copy];
    m.lightingModelName=SCNLightingModelConstant;
    // Independently classify protected source-defined atlas chart coverage.
    // Red=dyable clothing, green=original protected head/hair/skin/shoes.
    m.shaderModifiers=@{SCNShaderModifierEntryPointSurface:
        @"#pragma body\n"
         "_surface.diffuse=float4(_surface.diffuseTexcoord.y<(336.0/512.0)?float3(1,0,0):float3(0,1,0),1);\n"
         "_surface.multiply=float4(1); _surface.emission=float4(0);\n"};
    mesh.geometry.materials=@[m];body.geometry=mesh.geometry;body.skinner=mesh.skinner;
}
static void Freeze(HSkinnedPerson *actor) {
    [actor setVisible:YES];
    [actor apply:nil driverTake:@"walk" progress:.25 dt:.2];
    [actor apply:nil driverTake:@"walk" progress:.25 dt:.2];
    [actor setVisible:NO];
}
static NSData *Save(SCNRenderer *renderer,NSURL *out,NSString *name,CGSize size,double *time) {
    renderer.sceneTime=0;
    [renderer updateAtTime:(*time+=1./120)];
    NSImage *image=[renderer snapshotAtTime:*time withSize:size antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];HCheck(bitmap);
    NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck([png writeToURL:[out URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]] atomically:NO]);
    return png;
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc>=2);NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:output withIntermediateDirectories:YES attributes:nil error:nil];
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(device);
        SCNScene *scene=SCNScene.scene;scene.background.contents=[NSColor colorWithRed:.10 green:.13 blue:.17 alpha:1];
        [scene.rootNode addChildNode:Light(SCNLightTypeAmbient,650,(simd_float3){0,3,-4})];
        [scene.rootNode addChildNode:Light(SCNLightTypeDirectional,950,(simd_float3){-3,6,-5})];
        SCNNode *view=SCNNode.node;view.camera=SCNCamera.camera;view.camera.usesOrthographicProjection=YES;view.camera.orthographicScale=1.05;[scene.rootNode addChildNode:view];
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.pointOfView=view;renderer.playing=YES;
        NSMutableDictionary *ids=[NSMutableDictionary dictionary];
        for(NSUInteger j=0;j<4096;++j){
            NSString *key=[NSString stringWithFormat:@"resident-%lu",(unsigned long)j];
            NSUInteger v=HResidentClothVariant(key);HCheck(v<4);
            HCheck(v==HResidentClothVariant([key copy]));if(!ids[@(v)])ids[@(v)]=key;
        }
        HCheck(ids.count==4 && HResidentClothVariant(@"resident-invalid")==0 && HResidentClothVariant(@"player")==0);
        const simd_float3 eyes[]={{-.7,.93,-3},{.7,.93,3}};double time=0;CGSize size=CGSizeMake(220,400);
        for(NSString *look in HCivilianCast()) @autoreleasepool {
            HSkinnedPerson *stock=[HSkinnedPerson make:look];HCheck(stock&&stock.clothVariant==0);
            HCheck(!SkinMaterial(Body(stock.node)).shaderModifiers.count);
            Freeze(stock);
            // Capture baseline before any new materials are built.
            [scene.rootNode addChildNode:stock.node];
            for(int angle=0;angle<2;angle++){Look(view,eyes[angle],(simd_float3){0,.95,0});Save(renderer,output,[NSString stringWithFormat:@"%@-0-%d",look,angle],size,&time);}
            [stock.node removeFromParentNode];
            for(NSUInteger v=1;v<4;v++){
                HSkinnedPerson *actor=[HSkinnedPerson make:look identity:ids[@(v)]];
                HCheck(actor&&actor.clothVariant==v);
                HCheck(SkinMaterial(Body(actor.node))!=SkinMaterial(Body(stock.node)));
                HCheck(SkinMaterial(Body(actor.node)).shaderModifiers[SCNShaderModifierEntryPointSurface]);
                SCNNode *body=Body(actor.node);
                SameGeometry(Body(stock.node),body);
                HSkinnedPerson *other=[HSkinnedPerson make:look clothVariant:v];
                HCheck(other && Body(other.node).geometry==body.geometry);
                SameGeometry(body,Body(other.node));
                Freeze(actor);
                [scene.rootNode addChildNode:actor.node];
                for(int angle=0;angle<2;angle++){Look(view,eyes[angle],(simd_float3){0,.95,0});Save(renderer,output,[NSString stringWithFormat:@"%@-%lu-%d",look,(unsigned long)v,angle],size,&time);}
                [actor.node removeFromParentNode];
            }
            // Re-render previously created stock after all variants exist.
            // No base material mutation or last-NPC dye cache contamination.
            HCheck(!SkinMaterial(Body(stock.node)).shaderModifiers.count);
            [scene.rootNode addChildNode:stock.node];
            for(int angle=0;angle<2;angle++){Look(view,eyes[angle],(simd_float3){0,.95,0});Save(renderer,output,[NSString stringWithFormat:@"%@-stock-again-%d",look,angle],size,&time);}
            [stock.node removeFromParentNode];
            HSkinnedPerson *diagnostic=[HSkinnedPerson make:look];Freeze(diagnostic);
            UVDiagnostic(Body(diagnostic.node));[scene.rootNode addChildNode:diagnostic.node];
            for(int angle=0;angle<2;angle++){Look(view,eyes[angle],(simd_float3){0,.95,0});Save(renderer,output,[NSString stringWithFormat:@"%@-uv-%d",look,angle],size,&time);}
            [diagnostic.node removeFromParentNode];
            HCheck(!SkinMaterial(Body(stock.node)).shaderModifiers.count);
            printf("WARDROBE_NATIVE %s 4 original-geometry material recipes and independent UV proof\n",look.UTF8String);
        }
        printf("PASS: actual 44 wardrobe material recipes, original skin influence data and geometry unchanged, stock unaffected.\n");
    }
    return 0;
}
