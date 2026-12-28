#import "Driftline.h"
#import "WorldDirectShadow.h"
#import "WorldProbeMaterial.h"
#import "DWallInk.h"
#import "App.h"
#import "Render.h"
#import "TextureImages.h"
#import "../../../sources/render/presentation/Presentation.h"
#import "Common.h"
#import "World.h"
#import "WorldLighting.h"
#import "Shared.h"
#import "Sandbox.h"

static PlatformImage *DImage(NSURL *url) {
    if (!url) return nil;
    static NSCache<NSURL *,PlatformImage *> *images;static dispatch_once_t once;
    dispatch_once(&once,^{images=[NSCache new];images.countLimit=140;});
    PlatformImage *image=[images objectForKey:url];
    if(!image){
#if TARGET_OS_OSX
        image=[[NSImage alloc] initWithContentsOfURL:url];
#else
        image=[UIImage imageWithContentsOfFile:url.path];
#endif
        if(image)[images setObject:image forKey:url];
    }
    return image;
}

// These are display colors: diffuse photographs, printed charts and powered
// lenses. Use the same source-sized opaque RGB recipe for JPEG and PNG. A
// translucent source or future data map keeps its established image path.
static id DColorImage(NSURL *url) {
    CGImageRef image = RenderCopyTextureImage(url, RenderTextureImageOpaqueColor);
    if (image) return CFBridgingRelease(image);
    return DImage(url);
}

static NSDictionary *DStudy(void) {
    static NSDictionary *study;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        id json = FSJSON(FSURL(@"industrial-surfaces", @"materials", @"json"));
        study = [json isKindOfClass:NSDictionary.class] ? json : @{};
    });
    return study;
}

static NSString *DRoleFile(NSString *role) {
    NSString *file = DStudy()[role];
    if (![file isKindOfClass:NSString.class] || ![file isEqualToString:file.lastPathComponent]) return nil;
    return file.stringByDeletingPathExtension;
}

static void DSample(SCNMaterialProperty *property, BOOL clamp, BOOL clampT) {
    property.wrapS = clamp ? SCNWrapModeClamp : SCNWrapModeRepeat;
    property.wrapT = (clamp || clampT) ? SCNWrapModeClamp : SCNWrapModeRepeat;
    property.mipFilter = SCNFilterModeLinear;
    property.maxAnisotropy = 4;
}

static SCNMaterial *DTexture(NSString *role) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelPhysicallyBased;
    NSString *stem = DRoleFile(role);
    NSString *ext = [DStudy()[role] pathExtension] ?: @"jpg";
    NSURL *color = stem ? FSURL(@"industrial-surfaces", stem, ext) : nil;
    NSURL *normal = stem ? FSURL(@"industrial-surfaces", [stem stringByAppendingString:@"_normal"], @"png") : nil;
    NSURL *rough = stem ? FSURL(@"industrial-surfaces", [stem stringByAppendingString:@"_rough"], @"png") : nil;
    NSURL *metal = stem ? FSURL(@"industrial-surfaces", [stem stringByAppendingString:@"_metal"], @"png") : nil;
    material.diffuse.contents = DColorImage(color) ?: [SKColor colorWithWhite:0.28 alpha:1];
    if (normal) {
        material.normal.contents = DImage(normal);
        material.normal.intensity = 1.15;
    }
    material.roughness.contents = DImage(rough) ?: @0.62;
    material.metalness.contents = DImage(metal) ?: @0.55;
    material.metalness.intensity = 0.72;
    BOOL lamp = [role hasPrefix:@"lights/"] || [role hasPrefix:@"andromeda-lamp/"];
    BOOL trim = [role hasPrefix:@"industrial/hazard"] || [role hasPrefix:@"andromeda-trim/"];
    NSArray *sampling=DStudy()[@"samplers"][role];
    BOOL fit = lamp || [role isEqualToString:@"andromeda-floor/lift"] || [sampling.firstObject isEqual:@"clamp"];
    trim |= [sampling.lastObject isEqual:@"clamp"];
    DSample(material.diffuse, fit, trim);
    DSample(material.normal, fit, trim);
    DSample(material.roughness, fit, trim);
    DSample(material.metalness, fit, trim);
    NSString *emissionRole = [role stringByAppendingString:@"-emit"];
    NSString *emissionStem = DRoleFile(emissionRole);
    NSURL *glow = emissionStem ? FSURL(@"industrial-surfaces", emissionStem,
                                        [DStudy()[emissionRole] pathExtension]) : nil;
    if (glow) {
        material.emission.contents = DColorImage(glow);
        material.emission.intensity = [role hasPrefix:@"lights/strip-"] ? 2.1 : 1.4;
        DSample(material.emission, YES, NO);
    }
    return material;
}

static NSString *DRoleForMaterial(NSString *name) {
    NSDictionary *hangar = DStudy()[@"hangar"];
    NSString *role = [hangar isKindOfClass:NSDictionary.class] ? hangar[name] : nil;
    if ([role isKindOfClass:NSString.class]) return role;
    if ([name isEqualToString:@"Deck"]) return @"industrial/foundry";
    if ([name isEqualToString:@"Bulkhead"]) return @"industrial/oxide";
    if ([name isEqualToString:@"Hazard"]) return @"industrial/hazard";
    if ([name isEqualToString:@"Marking"]) return @"andromeda-floor/loading-lane";
    if ([name isEqualToString:@"Pad"]) return @"andromeda-floor/lift";
    if ([name isEqualToString:@"Vent"]) return @"industrial/grate";
    if ([name isEqualToString:@"Light"]) return @"lights/strip-cyan";
    if ([name isEqualToString:@"LightAmber"]) return @"lights/strip-amber";
    if ([name isEqualToString:@"LightMagenta"]) return @"lights/strip-magenta";
    if ([name isEqualToString:@"Ceramic"]) return @"industrial/ceramic";
    if ([name isEqualToString:@"Ochre"]) return @"industrial/ochre";
    if ([name isEqualToString:@"Trim"]) return @"industrial/zinc";
    if ([name isEqualToString:@"Pressure"]) return @"andromeda-floor/pressure";
    return nil;
}

static SCNMaterial *DPropMaterial(NSString *name);

// The baked BSP shader name is a canonical lower-case alias of the original
// authored prop material. Resolve exactly the same chart or shared fixture
// from the active art profile; no generic wall texture fallback.
static SCNMaterial *DBakedPropMaterial(NSString *role) {
    static NSDictionary *roles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *map=[NSMutableDictionary dictionary];
        NSDictionary *catalog=FSJSON(FSURL(@"data",@"station-props",@"json"))[@"models"];
        for(NSDictionary *entry in catalog.allValues)
            for(NSString *name in entry[@"materials"])map[name.lowercaseString]=name;
        roles=[map copy];
    });
    NSString *name=roles[[role substringFromIndex:[@"drift-props/" length]]];
    SCNMaterial *material=name?DPropMaterial(name):nil;
    if(!material&&name){
        NSString *surface=DRoleForMaterial(name);
        if(surface)material=DTexture(surface);
    }
    if(!material){
        NSLog(@"Missing authored BSP prop material %@",role);
        material=[SCNMaterial material];material.diffuse.contents=[SKColor magentaColor];
    }
    material.name=name?:role;
    material.lightingModelName=SCNLightingModelConstant;
    return material;
}

static SCNMaterial *DWorldMaterial(NSString *name, CGSize *pixelSize) {
    if ([name containsString:@"_sky"] || [name containsString:@"clip"] || [name hasPrefix:@"depot/"]) return nil;
    NSString *role = name;
    if ([role hasPrefix:@"textures/"]) role = [role substringFromIndex:9];
    BOOL bakedProp=[role hasPrefix:@"drift-props/"];
    SCNMaterial *material = bakedProp ? DBakedPropMaterial(role) : DTexture(role);
    material.lightingModelName = bakedProp ? SCNLightingModelConstant : SCNLightingModelLambert;
    material.metalness.contents = @0;
    if (pixelSize) {
        CGSize size = RenderTextureRasterPixelSize(material.diffuse.contents);
        *pixelSize = size.width > 0 && size.height > 0 ? size : CGSizeMake(256,256);
    }
    return material;
}

// Checked again against the actual loaded SceneKit batches. Legacy maps
// have all separate statics and no baked model surfaces; a modern map cannot
// silently discard fixtures if either resource half is stale.
static BOOL DStaticModelContract(SCNNode *node,NSDictionary *map) {
    NSDictionary *catalog=FSJSON(FSURL(@"data",@"station-props",@"json"))[@"models"];
    NSMutableSet *expectedRoles=[NSMutableSet set],*actualRoles=[NSMutableSet set];
    NSUInteger statics=0,baked=0,expected=0;
    for(NSDictionary *p in JSONArray(map,@"props")){
        BOOL cargo=JSONBool(p,@"cargo",NO),sign=JSONString(p,@"sign").length>0,flag=JSONBool(p,@"baked",NO);
        if(cargo||sign){if(flag)return NO;continue;}
        statics++;
        if(!flag)continue;
        NSString *meshName=JSONString(p,@"mesh");if(!meshName.length)return NO;
        NSDictionary *mesh=catalog[meshName];if(!mesh)return NO;
        baked++;expected+=[mesh[@"triangles"] unsignedIntegerValue];
        for(NSString *m in mesh[@"materials"])[expectedRoles addObject:[@"textures/drift-props/" stringByAppendingString:m.lowercaseString]];
    }
    if(baked&&baked!=statics)return NO;
    __block NSUInteger actual=0;
    [node enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if(!n.geometry||![n.name hasPrefix:@"textures/drift-props/"])return;
        [actualRoles addObject:n.name];for(SCNGeometryElement *e in n.geometry.geometryElements)actual+=e.primitiveCount;
    }];
    return actual==expected&&[actualRoles isEqualToSet:expectedRoles];
}

static WorldPipeEffects *DServiceRacks(NSDictionary *map) {
    WorldPipeMount mounts[WorldPipeMountLimit];
    NSUInteger count=0;
    for (NSDictionary *prop in JSONArray(map,@"props")) {
        if (!JSONBool(prop,@"baked",NO) || ![JSONString(prop,@"mesh") isEqual:@"ServiceSill"]) continue;
        if (count==WorldPipeMountLimit) return nil;
        float yaw=JSONFloat(prop,@"yaw",0);
        // The sill pivot is at the centre of its 48 cm floor clip.
        simd_float3 origin=JSONVec3(prop,@"pos",(simd_float3){0})-.24f*(simd_float3){sinf(yaw),0,cosf(yaw)};
        mounts[count++]=(WorldPipeMount){origin,yaw};
    }
    return count?[[WorldPipeEffects alloc] initWithMounts:mounts count:count louvres:YES]:nil;
}

static void DLightmapMaterial(NSString *sourceName, SCNMaterial *material, WorldPipeEffects *pipes) {
    // The provider owns static shader/lightmap sharing. Keep this game's
    // actual emissive and MTL tint policy separate from the BSP renderer.
    if (!material.multiply.contents) return;
    material.lightingModelName = SCNLightingModelConstant;
    if (pipes && [sourceName hasPrefix:@"textures/drift-props/"]) {
        static NSDictionary *finishes;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            finishes=@{@"PropIron":@(WorldPipeIron),@"PropSteel":@(WorldPipeSteel),
                       @"PropSilver":@(WorldPipeChrome),@"PropRed":@(WorldPipePaint),@"Light":@(WorldPipeLamp)};
        });
        NSNumber *finish=finishes[material.name];
        if (finish) {
            [pipes bindMaterial:material finish:finish.unsignedIntValue tint:(simd_float3){1,1,1}];
            return;
        }
    }
    NSMutableString *surface=nil;
    if (RenderTextureRasterRepresentation(material.emission.contents) != RenderTextureRasterNone ||
        [material.name isEqual:@"PropScanStatus"]) {
        // Apply baked irradiance only to reflection, not the emitted lens.
        surface=[NSMutableString stringWithString:
            @"_surface.diffuse.rgb *= _surface.multiply.rgb;\n"
             "_surface.multiply.rgb = 1.0;\n"];
    }
    // BSP's multiply channel owns UV1 illumination. Preserve the two
    // original MTL tints in diffuse instead of overwriting that channel.
    if ([sourceName hasPrefix:@"textures/drift-props/"]) {
        NSString *tint=[material.name isEqual:@"PropVent"]?@"float3(.56,.60,.63)":
                       [material.name isEqual:@"PropHazard"]?@"float3(.94,.74,.22)":nil;
        if(tint){if(!surface)surface=[NSMutableString string];[surface appendFormat:@"_surface.diffuse.rgb *= %@;\n",tint];}
    }
    if(surface)material.shaderModifiers=@{SCNShaderModifierEntryPointSurface:[@"#pragma body\n" stringByAppendingString:surface]};
    material.multiply.mappingChannel = 1;
    material.multiply.wrapS = SCNWrapModeClamp;
    material.multiply.wrapT = SCNWrapModeClamp;
}

// The mounted model owns its isolated probe materials, as before. Stamp
// lifetime follows that exact binding and the actual loaded illumination
// provider weakly; no retained obsolete world or cache of light samples.
@interface DProbeBinding : NSObject {
@public
    float submitted[10];
    bool submittedValid;
}
@property(nonatomic,strong) NSArray<SCNMaterial *> *materials;
@property(nonatomic,weak) id<WorldIlluminationV1> illumination;
@end
@implementation DProbeBinding
@end

static void DPaintProbe(DProbeBinding *binding, WorldLightSample sample) {
    WorldPaintProbeMaterials(binding.materials,sample,binding->submitted,&binding->submittedValid);
}

static simd_float3 DWalkCameraDesired(simd_float3 focus, float yaw, float pitch, NSString *interior, BOOL hangar) {
    simd_float3 forward = SandboxWalkForward(yaw);
    simd_float3 right = simd_make_float3(forward.z, 0, -forward.x);
    float reach = [interior isEqualToString:@"ship"] ? 2.8f : hangar ? 5.0f : 3.6f;
    float shoulder = [interior isEqualToString:@"ship"] ? 0.38f : 0.62f;
    float boom = 0.58f + pitch * 1.15f;
    return focus - forward * reach + right * shoulder + simd_make_float3(0, boom, 0);
}

// A separate fixture palette receives the same photo-independent printed UV
// charts and metric tiles as the original authored OBJ. The old hangar ship
// material names remain untouched.
static SCNMaterial *DPropMaterial(NSString *name) {
    if (![name hasPrefix:@"Prop"]) return nil;
    SCNMaterial *m=[SCNMaterial material];
    m.lightingModelName=SCNLightingModelPhysicallyBased;
    m.metalness.contents=@0.25;m.roughness.contents=@0.68;
    NSDictionary *detail=@{@"PropLabel":@"prop-labels",@"PropDetail":@"prop-details",@"PropPanel":@"prop-panels",@"PropGalley":@"prop-galley",@"PropMess":@"prop-mess",@"PropClinic":@"prop-clinic"};
    NSString *chart=detail[name];
    if(chart){
        m.diffuse.contents=DColorImage(FSURL(@"textures",chart,([name isEqual:@"PropPanel"]||[name isEqual:@"PropGalley"]||[name isEqual:@"PropMess"]||[name isEqual:@"PropClinic"])?@"jpg":@"png"));
        DSample(m.diffuse,YES,YES);
    }else if([name isEqual:@"PropScanStatus"]){
        m=DTexture(@"lights/strip-amber");
    }else if([name hasPrefix:@"PropScreen"]){
        NSString *asset=[name isEqual:@"PropScreenFoundry"]?@"prop-screen-foundry":@"prop-screens";
        id display=DColorImage(FSURL(@"textures",asset,@"png"));
        m.diffuse.contents=display;m.emission.contents=display;m.emission.intensity=.72;
        DSample(m.diffuse,YES,YES);DSample(m.emission,YES,YES);
    }else if([@[@"PropVent",@"PropHazard"] containsObject:name]){
        m=DTexture(@"industrial/prop-detail");
        DSample(m.diffuse,YES,YES);
        if([name isEqual:@"PropVent"]) m.multiply.contents=[SKColor colorWithRed:.56 green:.60 blue:.63 alpha:1];
        if([name isEqual:@"PropHazard"]) m.multiply.contents=[SKColor colorWithRed:.94 green:.74 blue:.22 alpha:1];

    }else{
        m.diffuse.contents=DColorImage(FSURL(@"textures",name.lowercaseString,@"jpg"));
        DSample(m.diffuse,[name hasPrefix:@"PropHero"],[name hasPrefix:@"PropShell"]);
    }
    // A missing model-specific texture is a visible QA error, not a vague
    // wall texture silently reused over every casing.
    if(!m.diffuse.contents) m.diffuse.contents=[SKColor magentaColor];
    m.name=name;
    return m;
}

static void DIndependentProp(SCNNode *node) {
    [node enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if(!n.geometry) return;
        SCNGeometry *g=[n.geometry copy];NSMutableArray *m=[NSMutableArray array];
        for(SCNMaterial *old in n.geometry.materials)[m addObject:[old copy]];
        g.materials=m;n.geometry=g;n.castsShadow=YES;
    }];
}

// Geometry-projected, bounded ambient contact receiver (not a substitute for
// the BSP/direct shadow). The atlas is rendered in one batch per interior;
// no screen-space overlay or darkening the lighting fixture itself.
static SCNNode *DPropContact(NSArray *instances,NSDictionary *models) {
    PlatformImage *atlas=DImage(FSURL(@"textures",@"prop-shadows",@"png"));
    if(!atlas || !models.count) return nil;
    NSMutableData *verts=[NSMutableData data],*uv=[NSMutableData data],*indices=[NSMutableData data];
    uint32_t offset=0;
    for(NSDictionary *row in instances){
        NSDictionary *model=models[JSONString(row,@"mesh")];
        if(!model || [model[@"wallMount"] boolValue] || row[@"mount"])continue;
        NSArray *rect=model[@"shadow"][@"rect"],*tex=model[@"shadow"][@"uv"];
        if(rect.count!=4 || tex.count!=4)continue;
        simd_float3 p=JSONVec3(row,@"pos",(simd_float3){0});
        simd_quatf yaw=simd_quaternion(JSONFloat(row,@"yaw",0),(simd_float3){0,1,0});
        float xs[2]={[rect[0] floatValue],[rect[2] floatValue]},zs[2]={[rect[1] floatValue],[rect[3] floatValue]};
        float us[2]={[tex[0] floatValue],[tex[2] floatValue]},vs[2]={[tex[1] floatValue],[tex[3] floatValue]};
        for(int i=0;i<4;i++){int x=i&1,z=i>>1;
            simd_float3 v=p+simd_act(yaw,(simd_float3){xs[x],.012f,zs[z]});
            float a[3]={v.x,v.y,v.z},b[2]={us[x],vs[z]};
            [verts appendBytes:a length:sizeof a];[uv appendBytes:b length:sizeof b];
        }
        uint32_t t[]={offset,offset+2,offset+1,offset+1,offset+2,offset+3};
        [indices appendBytes:t length:sizeof t];offset+=4;
    }
    if(!offset)return nil;
    SCNGeometrySource *pos=[SCNGeometrySource geometrySourceWithData:verts semantic:SCNGeometrySourceSemanticVertex vectorCount:offset
      floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:0 dataStride:12];
    SCNGeometrySource *tex=[SCNGeometrySource geometrySourceWithData:uv semantic:SCNGeometrySourceSemanticTexcoord vectorCount:offset
      floatComponents:YES componentsPerVector:2 bytesPerComponent:4 dataOffset:0 dataStride:8];
    SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
      primitiveCount:offset/2 bytesPerIndex:4];
    SCNGeometry *g=[SCNGeometry geometryWithSources:@[pos,tex] elements:@[e]];
    SCNMaterial *m=[SCNMaterial material];m.name=@"PropContact";
    m.lightingModelName=SCNLightingModelConstant;m.diffuse.contents=atlas;
    DSample(m.diffuse,YES,YES);m.blendMode=SCNBlendModeAlpha;m.writesToDepthBuffer=NO;m.readsFromDepthBuffer=YES;
    m.doubleSided=YES;g.materials=@[m];
    SCNNode *n=[SCNNode nodeWithGeometry:g];n.name=@"StationPropContacts";n.castsShadow=NO;n.renderingOrder=2;
    return n;
}

static void DDressHangar(SCNNode *node) {
    NSArray *original=node.geometry.materials;NSMutableArray *replacement=[NSMutableArray arrayWithCapacity:original.count];
    for (SCNMaterial *old in original) {
        SCNMaterial *material=[old copy];
        SCNMaterial *prop=DPropMaterial(material.name);
        if(prop){[replacement addObject:prop];continue;}
        [replacement addObject:material];
        NSString *role = DRoleForMaterial(material.name);
        if (!role) continue;
        SCNMaterial *dressed = DTexture(role);
        material.lightingModelName = dressed.lightingModelName;
        material.diffuse.contents = dressed.diffuse.contents;
        material.normal.contents = dressed.normal.contents;
        material.normal.intensity = dressed.normal.intensity;
        material.roughness.contents = dressed.roughness.contents;
        material.metalness.contents = dressed.metalness.contents;
        material.metalness.intensity = dressed.metalness.intensity;
        material.emission.contents = dressed.emission.contents;
        material.emission.intensity = dressed.emission.intensity;
        material.diffuse.wrapS = dressed.diffuse.wrapS;
        material.diffuse.wrapT = dressed.diffuse.wrapT;
        material.diffuse.mipFilter = dressed.diffuse.mipFilter;
        material.diffuse.maxAnisotropy = dressed.diffuse.maxAnisotropy;
        material.normal.wrapS = dressed.normal.wrapS;
        material.normal.wrapT = dressed.normal.wrapT;
        if (dressed.emission.contents) {
            material.emission.wrapS = dressed.emission.wrapS;
            material.emission.wrapT = dressed.emission.wrapT;
        }
    }
    if(original.count){node.geometry=[node.geometry copy];node.geometry.materials=replacement;}
    for (SCNNode *child in node.childNodes) DDressHangar(child);
}

static void DTileBox(SCNMaterial *material, float metresU, float metresV) {
    NSNumber *density = DStudy()[@"texelsPerMeter"];
    float texels = density.floatValue > 0 ? density.floatValue : 64;
    float tile = 256.0f / texels;
    SCNMatrix4 scale = SCNMatrix4MakeScale(metresU / tile, metresV / tile, 1);
    material.diffuse.contentsTransform = scale;
    material.normal.contentsTransform = scale;
    material.roughness.contentsTransform = scale;
    material.metalness.contentsTransform = scale;
}

static SCNNode *DBox(SCNVector3 size, simd_float3 position, SCNMaterial *material) {
    SCNBox *box = [SCNBox boxWithWidth:size.x height:size.y length:size.z chamferRadius:0];
    box.materials = @[material];
    SCNNode *node = [SCNNode nodeWithGeometry:box];
    node.simdPosition = position;
    return node;
}

// Four short stanchions join surveyed donor panels to the rear of the berth.
// The centre collar is a closed pressure coupling behind the personnel airlock,
// never an opaque face or a second aperture in the ship's approach.
static SCNNode *DCoupling(simd_float3 a,simd_float3 b,float radius,SCNMaterial *material){
    simd_float3 v=b-a;float h=simd_length(v);
    SCNCylinder *c=[SCNCylinder cylinderWithRadius:radius height:fmaxf(.1f,h)];
    c.radialSegmentCount=12;c.firstMaterial=material;SCNNode *n=[SCNNode nodeWithGeometry:c];
    n.simdPosition=(a+b)*.5f;if(h>.001f)n.simdOrientation=simd_quaternion((simd_float3){0,1,0},v/h);return n;
}
static SCNNode *DFarBerth(NSDictionary *record,SCNMaterial *wall,SCNMaterial *dark){
    SCNNode *n=[SCNNode node];n.name=@"exterior-berth-lod";
    // Use the very same actual sidecar dimensions as narrow-phase flight and
    // the close station world. Disjoint frame pieces, never an opaque gate quad.
    NSDictionary *bb=record[@"berthBounds"];if(!bb)return n;
    simd_float3 lo=JSONVec3(bb,@"min",0),hi=JSONVec3(bb,@"max",0),g=JSONVec3(record,@"center",0);
    simd_float3 gl=JSONVec3(record,@"min",0),gh=JSONVec3(record,@"max",0);
    float t=.4f,w=hi.x-lo.x-t,h=hi.y-lo.y-2*t,zf=g.z,zb=hi.z-t*.5f,depth=zb-zf;
    float end=JSONFloat(record,@"mooringEndZ",zf),sides=(w-(gh.x-gl.x))*.5f;
    for(int k=-1;k<=1;k+=2){
        [n addChildNode:DBox(SCNVector3Make(t,h,depth),(simd_float3){k*w*.5f,lo.y+t+h*.5f,(zf+zb)*.5f},wall)];
        [n addChildNode:DBox(SCNVector3Make(sides,gh.y-gl.y,t),(simd_float3){g.x+k*((gh.x-gl.x)*.5f+sides*.5f),g.y,zf},wall)];
        [n addChildNode:DBox(SCNVector3Make(.66,.52,zf-end),(simd_float3){g.x+k*((gh.x-gl.x)*.5f+2.8f),1.56f,(end+zf)*.5f},wall)];
    }
    [n addChildNode:DBox(SCNVector3Make(w,t,depth),(simd_float3){g.x,hi.y-t*.5f,(zf+zb)*.5f},wall)];
    [n addChildNode:DBox(SCNVector3Make(w,t,depth),(simd_float3){g.x,lo.y+t*.5f,(zf+zb)*.5f},wall)];
    [n addChildNode:DBox(SCNVector3Make(w,hi.y-t-gh.y,t),(simd_float3){g.x,(gh.y+hi.y-t)*.5f,zf},wall)];
    [n addChildNode:DBox(SCNVector3Make(w,h,t),(simd_float3){g.x,lo.y+t+h*.5f,zb},dark)];return n;
}

@implementation DRenderer {
    DPeople *_characters;
    DWorld *_world;
    WorldScene *_worldScene;
    WorldDirectShadow *_directShadow;
    BOOL _directReviewed;
    SCNNode *_camera, *_parent, *_hangar, *_cues, *_props, *_propContacts;
    id<FlightSpaceV1> _space;
    id<FlightSkyRenderer> _sky;
    NSMutableDictionary<NSString *,SCNNode *> *_propTemplates;
    NSArray<SCNMaterial *> *_bakedScannerLights;
    NSDictionary *_interiorMap;
    NSString *_stationLoadError, *_characterLoadError, *_spaceAssetError;
    BOOL _scannerAlertKnown,_scannerAlert;
    SCNNode *_hangarLights, *_ambientNode, *_sunNode, *_fillNode, *_shadowNode;
    BOOL _bspReady;
    NSMutableDictionary<NSString *,ShipView *> *_ships;
    SCNNode *_utilityBeam;
    NSMutableDictionary<NSString *, SCNNode *> *_people, *_bodies;
    // Only current world identities own scene nodes. Previously visited
    // station identities keep their frozen motion, not an attached model.
    NSMutableDictionary<NSString *, DPersonPlayback *> *_retiredPeople;
    NSMutableArray<SCNNode *> *_shotNodes;
    NSString *_loadedInterior;
    WorldPipeEffects *_pipeEffects;
    NSMutableDictionary<NSString *, NSString *> *_paintApplied;
    SandboxFollowCamera _follow;
    BOOL _followReady;
    NSString *_fleetAssetError;
    BOOL _camReady, _wasWalking;
    simd_float3 _lastBoom, _entryBoom;
    simd_quatf _entryLook;
    NSString *_cameraInterior;
    NSMutableDictionary<NSString *,SCNNode *> *_farBerths;
    simd_quatf _priorDisplayFrame;
    id<WorldCollisionV1> _viewCollision;
    id<WorldIlluminationV1> _viewIllumination;
    NSMapTable<SCNNode *,DProbeBinding *> *_probeMaterials;
    BOOL _propProbeReady, _propProbeSector;
    NSInteger _cargoRevision;
    float _distressPulse;
}

- (instancetype)initWithWorld:(DWorld *)world scene:(SCNScene *)scene camera:(SCNNode *)camera
                       parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene device:(id<MTLDevice>)device {
    return [self initWithWorld:world scene:scene camera:camera parent:parent worldScene:worldScene device:device characters:[DPeople new]];
}
- (instancetype)initWithWorld:(DWorld *)world scene:(SCNScene *)scene camera:(SCNNode *)camera
                       parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene device:(id<MTLDevice>)device
                       characters:(DPeople *)characters {
    if (!(self = [super init])) return nil;
    _characters=characters;
    _world = world;
    _worldScene = worldScene;
    _camera = camera;
    _parent = parent;
    _ships = [NSMutableDictionary dictionary];
    _people = [NSMutableDictionary dictionary];
    _retiredPeople=[NSMutableDictionary dictionary];
    _bodies = [NSMutableDictionary dictionary];
    _shotNodes = [NSMutableArray array];
    _farBerths=[NSMutableDictionary dictionary];
    _priorDisplayFrame=simd_quaternion(0,(simd_float3){0,1,0});
    _paintApplied = [NSMutableDictionary dictionary];
    _propTemplates=[NSMutableDictionary dictionary];
    _probeMaterials=[NSMapTable weakToStrongObjectsMapTable];
    _follow = SandboxFollowCameraMake();
    camera.camera.zFar = 20000;
    camera.camera.zNear = 0.10;
    camera.camera.projectionDirection = SCNCameraProjectionDirectionVertical;
    camera.camera.fieldOfView = 68;
    _camera.camera.fieldOfView = 68;
    [self buildLights:scene];
    [self buildHangar];
    [self buildHangarCues];
    [self buildSky:scene device:device ?: MTLCreateSystemDefaultDevice()];
    [self buildBodies];
    [self buildCraft];
    [self buildPeople];
    [self showInterior:world.interior];
    return self;
}

- (SCNNode *)propNamed:(NSString *)name {
    if(!name.length) return nil;
    SCNNode *template=_propTemplates[name];
    if(!template){
        NSURL *baked=FSURL(@"models/props",name,@"scn");
        SCNScene *scene=baked?[SCNScene sceneWithURL:baked options:nil error:nil]:nil;
        template=[SCNNode node];
        for(SCNNode *child in scene.rootNode.childNodes){
            SCNNode *clone=child.clone;DDressHangar(clone);[template addChildNode:clone];
        }
        BOOL valid=template.childNodes.count>0;
        if(!valid){
            NSLog(@"Missing cooked Driftline prop %@",name);
            template=DBox(SCNVector3Make(1.1,1.0,1.1),(simd_float3){0,.5f,0},DTexture(@"industrial/zinc"));
        }
        if(name)_propTemplates[name]=template;
    }
    SCNNode *node=template.clone;
    DIndependentProp(node);
    return node;
}

// A stock purchase or cargo jettison changes only independent movable
// props (and legacy local models), not the heavyweight static BSP or ink.
- (void)rebuildRuntimeProps {
    [_props removeFromParentNode];[_propContacts removeFromParentNode];
    _props = [SCNNode node];_props.name=@"StationProps";
    NSMutableArray *contactRows=[NSMutableArray array];
    _propProbeReady=NO;
    NSDictionary *map=_interiorMap;
    int cargo = [_world.trade.ledger tonnageOnShip:_world.trade.ledger.ship];
    int capacity = [_world.trade cargoCapacityForShip:_world.trade.ledger.ship];
    int slots = 0;
    for (NSDictionary *prop in JSONArray(map, @"props")) if (JSONBool(prop, @"cargo", false)) slots++;
    int visible = [_world.trade cargoSlotsForTonnage:cargo capacity:capacity slots:slots];
    int shown = 0;
    for (NSDictionary *prop in JSONArray(map, @"props")) {
        BOOL holdCrate = JSONBool(prop, @"cargo", false);
        if (holdCrate && shown >= visible) { shown++; continue; }
        if(JSONString(prop,@"sign").length)continue;
        // This editable placement was already compiled into model zero.
        // Cargo is never baked; old local maps without the flag still load.
        if(!holdCrate && JSONBool(prop,@"baked",false))continue;
        SCNNode *node = [self propNamed:JSONString(prop, @"mesh")];
        if(!node){NSLog(@"Invalid station prop row in %@",_loadedInterior);continue;}
        simd_float3 pos = JSONVec3(prop, @"pos", simd_make_float3(0, 0, 0));
        node.simdPosition = pos;
        node.simdEulerAngles = (simd_float3){0, JSONFloat(prop, @"yaw", 0), 0};
        if (holdCrate) {
            NSString *commodity = DCargoCommodityForSlot(_world.trade.ledger, _world.trade.ledger.ship, shown, visible);
            [self tintCargo:node commodity:commodity];
            shown++;
        }
        node.name = JSONString(prop, @"mesh");
        [_props addChildNode:node];[contactRows addObject:prop];
    }
    _cargoRevision = _world.cargoRevision;
    [_parent addChildNode:_props];
    NSDictionary *catalog=FSJSON(FSURL(@"data",@"station-props",@"json"));
    _propContacts=DPropContact(contactRows,catalog[@"models"]);
    if(_propContacts)[_parent addChildNode:_propContacts];
}


- (NSString *)stationLoadError { return _spaceAssetError ?: _fleetAssetError ?: _stationLoadError ?: _characterLoadError; }
- (NSInteger)playerFootContacts {
    SCNNode *node=_people[_world.player.identifier];
    return _world.activity==DOnFoot && node && !node.hidden ? [DPeople footContactsForNode:node] : 0;
}

- (void)showInterior:(NSString *)name {
    if (!name.length || [name isEqualToString:_loadedInterior]) return;
    [_directShadow invalidate]; _directShadow=nil; _directReviewed=NO;
    _loadedInterior = [name copy];_stationLoadError=nil;
    _pipeEffects=nil;
    _interiorMap=FSJSON(FSURL(@"maps", name, @"json")) ?: @{};
    NSURL *url = FSURL(@"maps", name, @"bsp");
    id<WorldLoaderV1> loader = [EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world")
                                                                  interface:@protocol(WorldLoaderV1)
                                                                    version:PluginInterfaceV1 error:NULL];
    id<WorldAssetV1> asset = url && loader ? [loader loadWorldAtURL:url unitsPerMeter:32 error:NULL] : nil;
    _worldScene.renderer = asset ? [asset rendererWithMaterials:^SCNMaterial *(NSString *material, CGSize *pixelSize) {
        return DWorldMaterial(material, pixelSize);
    } error:NULL] : nil;
    _viewCollision = asset.collision;
    _viewIllumination=[asset conformsToProtocol:@protocol(WorldIlluminationV1)]?(id<WorldIlluminationV1>)asset:nil;
    _propProbeReady=NO;
    _bspReady = _worldScene.renderer != nil;
    if(!DStaticModelContract(_worldScene.renderer.node,_interiorMap)){
        _stationLoadError=[NSString stringWithFormat:@"Station %@ has mismatched cooked model resources. Rebuild the map and bundle.",name];
        NSLog(@"Driftline: %@",_stationLoadError);
        _worldScene.renderer=nil;_bspReady=NO;_viewCollision=nil;_viewIllumination=nil;
        [_props removeFromParentNode];[_propContacts removeFromParentNode];_props=nil;_propContacts=nil;_bakedScannerLights=nil;
        return;
    }
    NSMutableArray *scanner=[NSMutableArray array];
    if (_bspReady) {
        WorldPipeEffects *pipes=_pipeEffects=DServiceRacks(_interiorMap);
        if (pipes) [_worldScene.renderer.node addChildNode:pipes.node];
        // A scanner material is one world-local binding, not one object per
        // spatial batch. Its warning lens switches with the authored alert.
        WorldEnumerateStaticMaterials(_worldScene.renderer,^(NSString *sourceName, SCNMaterial *material) {
            DLightmapMaterial(sourceName,material,pipes);
            if ([material.name isEqual:@"PropScanStatus"]) [scanner addObject:material];
        });
    }
    _bakedScannerLights=[scanner copy];_scannerAlertKnown=NO;
    // Wayfinding belongs to the static BSP; project it exactly once.
    for(NSDictionary *prop in JSONArray(_interiorMap,@"props")) {
        NSString *sign=JSONString(prop, @"sign");
        if(sign.length) {
            NSArray *size=JSONArray(prop, @"inkSize");
            if(size.count==2) {
                NSString *slug=[[sign lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@"_"];
                PlatformImage *ink=DImage(FSURL(@"textures", [@"signs_" stringByAppendingString:slug], @"png"));
                DPaintWall(_worldScene.renderer.node,ink,sign,JSONVec3(prop,@"pos",(simd_float3){0}),
                           JSONFloat(prop,@"yaw",0),(simd_float2){[size[0] floatValue],[size[1] floatValue]});
            }
        }
    }
    [self rebuildRuntimeProps];
}

- (SCNNode *)navLight:(SKColor *)color offset:(simd_float3)offset {
    SCNNode *node = [SCNNode nodeWithGeometry:[SCNSphere sphereWithRadius:1.6]];
    node.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
    node.geometry.firstMaterial.diffuse.contents = color;
    node.geometry.firstMaterial.emission.contents = color;
    node.simdPosition = offset;
    return node;
}

- (void)tintShip:(SCNNode *)node livery:(NSString *)livery {
    NSDictionary *row = [_world.trade liveryNamed:livery];
    SKColor *color = [SKColor colorWithRed:[row[@"r"] floatValue] green:[row[@"g"] floatValue]
                                      blue:[row[@"b"] floatValue] alpha:1];
    [node enumerateHierarchyUsingBlock:^(SCNNode *child, BOOL *stop) {
        for (SCNMaterial *material in child.geometry.materials) material.multiply.contents = color;
    }];
}

- (void)tintCargo:(SCNNode *)node commodity:(NSString *)commodity {
    SKColor *color = [SKColor colorWithWhite:0.72 alpha:1];
    if ([commodity isEqualToString:@"food"] || [commodity isEqualToString:@"textiles"]) color = [SKColor colorWithRed:0.55 green:0.72 blue:0.32 alpha:1];
    else if ([commodity isEqualToString:@"minerals"] || [commodity isEqualToString:@"alloys"]) color = [SKColor colorWithRed:0.62 green:0.58 blue:0.48 alpha:1];
    else if ([commodity isEqualToString:@"computers"] || [commodity isEqualToString:@"machinery"]) color = [SKColor colorWithRed:0.35 green:0.62 blue:0.78 alpha:1];
    else if ([commodity isEqualToString:@"medicine"]) color = [SKColor colorWithRed:0.78 green:0.86 blue:0.9 alpha:1];
    else if ([commodity isEqualToString:@"narcotics"] || [commodity isEqualToString:@"firearms"]) color = [SKColor colorWithRed:0.62 green:0.28 blue:0.32 alpha:1];
    else if ([commodity isEqualToString:@"luxuries"] || [commodity isEqualToString:@"liquor"]) color = [SKColor colorWithRed:0.78 green:0.62 blue:0.28 alpha:1];
    [node enumerateHierarchyUsingBlock:^(SCNNode *child, BOOL *stop) {
        for (SCNMaterial *material in child.geometry.materials)
            if([material.name isEqual:@"PropTeal"] || ![material.name hasPrefix:@"Prop"])
                material.multiply.contents=color;
    }];
}

- (void)buildLights:(SCNScene *)scene {
    scene.background.contents = [SKColor blackColor];
    _ambientNode = [SCNNode node];
    _ambientNode.light = [SCNLight light];
    _ambientNode.light.type = SCNLightTypeAmbient;
    _ambientNode.light.intensity = 170;
    _ambientNode.light.color = [SKColor colorWithWhite:0.55 alpha:1];
    [_parent addChildNode:_ambientNode];
    _sunNode = [SCNNode node];
    _sunNode.light = [SCNLight light];
    _sunNode.light.type = SCNLightTypeDirectional;
    _sunNode.light.intensity = 1100;
    _sunNode.light.castsShadow = YES;
    _sunNode.light.shadowRadius = 4;
    _sunNode.light.shadowSampleCount = 8;
    _sunNode.eulerAngles = SCNVector3Make(-0.7, 0.5, 0);
    [_parent addChildNode:_sunNode];
    _fillNode = [SCNNode node];
    _fillNode.light = [SCNLight light];
    _fillNode.light.type = SCNLightTypeOmni;
    _fillNode.light.intensity = 420;
    _fillNode.light.color = [SKColor colorWithRed:0.92 green:0.94 blue:1 alpha:1];
    _fillNode.light.attenuationEndDistance = 9;
    [_parent addChildNode:_fillNode];
    _shadowNode = [SCNNode node];
    _shadowNode.light = [SCNLight light];
    _shadowNode.light.type = SCNLightTypeSpot;
    _shadowNode.light.intensity = 280;
    _shadowNode.light.attenuationEndDistance = 7;
    _shadowNode.light.spotInnerAngle = 28;
    _shadowNode.light.spotOuterAngle = 62;
    _shadowNode.light.castsShadow = YES;
    _shadowNode.light.shadowRadius = 3;
    [_parent addChildNode:_shadowNode];
    _hangarLights = [SCNNode node];
    _hangarLights.name = @"DriftHangarPracticalLights";
    [_parent addChildNode:_hangarLights];
    for (NSNumber *z in @[@(-30), @(-10), @10, @30]) {
        SCNNode *lamp = [SCNNode node];
        lamp.light = [SCNLight light];
        lamp.light.type = SCNLightTypeOmni;
        lamp.light.intensity = 420;
        lamp.light.color = [SKColor colorWithRed:0.78 green:0.9 blue:1 alpha:1];
        lamp.light.attenuationEndDistance = 32;
        lamp.simdPosition = simd_make_float3(0, 14.5f, z.floatValue);
        [_hangarLights addChildNode:lamp];
    }
}

- (void)buildHangarFallback {
    SCNMaterial *deck = DTexture(@"industrial/foundry");
    SCNMaterial *wall = DTexture(@"industrial/oxide");
    SCNMaterial *hazard = DTexture(@"industrial/hazard");
    SCNMaterial *light = DTexture(@"lights/strip-cyan");
    DTileBox(deck, 72, 96);
    DTileBox(wall, 72, 16);
    [_hangar addChildNode:DBox(SCNVector3Make(72, 0.4, 96), simd_make_float3(0, -0.2f, 0), deck)];
    [_hangar addChildNode:DBox(SCNVector3Make(72, 0.4, 96), simd_make_float3(0, 16.2f, 0), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(0.4, 16, 96), simd_make_float3(-36, 8, 0), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(0.4, 16, 96), simd_make_float3(36, 8, 0), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(72, 16, 0.4), simd_make_float3(0, 8, 48), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(22, 16, 0.4), simd_make_float3(-25, 8, -48), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(22, 16, 0.4), simd_make_float3(25, 8, -48), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(28, 4, 0.4), simd_make_float3(0, 14, -48), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(28, 0.08, 1.4), simd_make_float3(0, 0.04f, -47.2f), hazard)];
    for (NSNumber *z in @[@(-30), @(-10), @10, @30])
        [_hangar addChildNode:DBox(SCNVector3Make(20, 0.08, 2.2), simd_make_float3(0, 15.9f, z.floatValue), light)];
}

- (void)buildHangar {
    _hangar = [SCNNode node];
    NSURL *baked = FSURL(@"models", @"HangarBay", @"scn");
    SCNScene *scene = baked ? [SCNScene sceneWithURL:baked options:nil error:nil] : nil;
    if (scene.rootNode.childNodes.count) {
        for (SCNNode *child in scene.rootNode.childNodes) {
            SCNNode *clone = child.clone;
            DDressHangar(clone);
            [_hangar addChildNode:clone];
        }
    } else {
        [self buildHangarFallback];
    }
    [_parent addChildNode:_hangar];
}

- (void)buildHangarCues {
    _cues = [SCNNode node];
    SCNMaterial *hazard = DTexture(@"industrial/hazard");
    SCNMaterial *mark = DTexture(@"andromeda-floor/loading-lane");
    SCNMaterial *padMaterial = DTexture(@"andromeda-floor/lift");
    DTileBox(mark, 1.2f, 3.2f);
    for (DShipFit *fit in _world.trade.fleet) {
        if (!fit.hasBay) continue;
        SCNNode *pad = DBox(SCNVector3Make(14, 0.05, 16), fit.bay + simd_make_float3(0, -0.85f, 0), padMaterial);
        [_cues addChildNode:pad];
        SCNNode *lip = DBox(SCNVector3Make(14.4, 0.04, 0.35), fit.bay + simd_make_float3(0, 0.1f, -8.1f), hazard);
        [_cues addChildNode:lip];
    }
    for (int i = 0; i < 6; i++) {
        float z = 28.0f - i * 12.0f;
        [_cues addChildNode:DBox(SCNVector3Make(1.2, 0.04, 3.2), simd_make_float3(0, 0.05f, z), mark)];
    }
    for (NSNumber *x in @[@(-13.4), @13.4]) {
        SCNNode *lamp = [SCNNode node];
        lamp.light = [SCNLight light];
        lamp.light.type = SCNLightTypeOmni;
        lamp.light.intensity = 700;
        lamp.light.attenuationEndDistance = 16;
        lamp.light.color = [SKColor colorWithRed:0.35 green:0.95 blue:1 alpha:1];
        lamp.simdPosition = simd_make_float3(x.floatValue, 6.0f, -46.5f);
        [_cues addChildNode:lamp];
    }
    SCNNode *desk = [SCNNode node];
    desk.light = [SCNLight light];
    desk.light.type = SCNLightTypeOmni;
    desk.light.intensity = 520;
    desk.light.attenuationEndDistance = 12;
    desk.light.color = [SKColor colorWithRed:1 green:0.82 blue:0.4 alpha:1];
    desk.simdPosition = _world.marketTerminal + simd_make_float3(0, 2.2f, 0);
    [_cues addChildNode:desk];
    [_parent addChildNode:_cues];
}

// Use the very same registered sky as Kestrel's flight scene. Only the
// presentation differs: Driftline retains its display-ready BSP lighting and
// practical bloom, without the space HDR pass or speed-line dust.
- (void)buildSky:(SCNScene *)scene device:(id<MTLDevice>)device {
    NSError *error=nil;
    _space=FlightSpaceForCurrentGame(&error);
    _sky=device?[_space makeSkyWithDevice:device seed:FlightSpaceDefaultSkySeed hdr:NO]:nil;
    if(!_sky.node){
        _spaceAssetError=error.localizedDescription ?: @"The shared space environment could not load.";
        NSLog(@"Driftline: %@",_spaceAssetError);
        return;
    }
    [scene.rootNode addChildNode:_sky.node];
}

- (ShipView *)shipView:(NSString *)identifier {
    const ShipDef *def = ShipDefNamed(identifier);
    ShipView *view = def ? [ShipView shipWithDefinition:def smoke:NO] : nil;
    return view.node ? view : nil;
}

- (SCNNode *)capital:(DBody *)body {
    if (body.prizeFit.length) {
        SCNNode *fighter=[self shipView:body.prizeFit].node;
        if (fighter) {
            fighter.name=body.identifier;
            [fighter addChildNode:[self navLight:SKColor.redColor offset:(simd_float3){0,1.8f,0}]];
            return fighter;
        }
    }
    id<FlightCapitalRenderer> view=[_space makeCapitalForAsset:body.asset style:body.style];
    SCNNode *node = view.node ?: [SCNNode node];
    if (!view.node) {
        SCNNode *fallback = [SCNNode nodeWithGeometry:[SCNSphere sphereWithRadius:MAX(4, body.radius * 0.4f)]];
        fallback.geometry.firstMaterial.diffuse.contents = [SKColor grayColor];
        [node addChildNode:fallback];
    }
    node.name = body.identifier;
    if (body.traffic) {
        [node addChildNode:[self navLight:[SKColor colorWithRed:0.95 green:0.18 blue:0.16 alpha:1]
                                   offset:simd_make_float3(-6, 1.2f, 0)]];
        [node addChildNode:[self navLight:[SKColor colorWithRed:0.18 green:0.95 blue:0.32 alpha:1]
                                   offset:simd_make_float3(6, 1.2f, 0)]];
        [node addChildNode:[self navLight:[SKColor colorWithRed:0.35 green:0.85 blue:1 alpha:1]
                                   offset:simd_make_float3(0, 0.4f, 10)]];
    } else if ([body.identifier isEqualToString:@"wreck"]) {
        SCNNode *glow = [self navLight:[SKColor colorWithRed:1 green:0.62 blue:0.18 alpha:1]
                                offset:simd_make_float3(0, 10, 0)];
        glow.name = @"distress";
        glow.geometry = [SCNSphere sphereWithRadius:4.2];
        glow.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
        glow.geometry.firstMaterial.diffuse.contents = [SKColor colorWithRed:1 green:0.62 blue:0.18 alpha:1];
        glow.geometry.firstMaterial.emission.contents = [SKColor colorWithRed:1 green:0.55 blue:0.12 alpha:1];
        [node addChildNode:glow];
        SCNNode *lamp = [SCNNode node];
        lamp.name = @"distress-lamp";
        lamp.light = [SCNLight light];
        lamp.light.type = SCNLightTypeOmni;
        lamp.light.intensity = 1600;
        lamp.light.attenuationEndDistance = 55;
        lamp.light.color = [SKColor colorWithRed:1 green:0.58 blue:0.16 alpha:1];
        [node addChildNode:lamp];
    } else if (body.beacon) {
        SCNNode *glow = [self navLight:[SKColor colorWithRed:0.25 green:0.95 blue:1 alpha:1]
                                offset:simd_make_float3(0, 4, 0)];
        glow.geometry = [SCNSphere sphereWithRadius:3.4];
        glow.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
        glow.geometry.firstMaterial.diffuse.contents = [SKColor colorWithRed:0.25 green:0.95 blue:1 alpha:1];
        glow.geometry.firstMaterial.emission.contents = [SKColor colorWithRed:0.25 green:0.95 blue:1 alpha:1];
        [node addChildNode:glow];
        SCNNode *lamp = [SCNNode node];
        lamp.light = [SCNLight light];
        lamp.light.type = SCNLightTypeOmni;
        lamp.light.intensity = 1400;
        lamp.light.attenuationEndDistance = 45;
        lamp.light.color = [SKColor colorWithRed:0.35 green:0.9 blue:1 alpha:1];
        [node addChildNode:lamp];
    }
    return node;
}

- (void)buildBodies {
    for (DBody *body in _world.bodies) {
        SCNNode *node = [self capital:body];
        if(body.station){
            NSDictionary *sector=FSJSON(FSURL(@"data",@"sector",@"json"));
            for(NSDictionary *row in JSONArray(sector,@"corridors")){
                if(![row[@"station"] isEqual:body.identifier] || ![row[@"frame"] isKindOfClass:NSDictionary.class])continue;
                NSDictionary *f=row[@"frame"];if(![f[@"asset"] isEqual:body.asset])continue;
                simd_float4x4 frame=[_world sectorFromPort:body.identifier];
                if(simd_determinant(frame)==0 || simd_distance(frame.columns[3].xyz,body.position)>1200)continue;
                SCNMaterial *metal=DTexture(@"industrial/zinc");
                SCNNode *world=[SCNNode node];world.name=@"berth-frame";
                world.simdTransform=frame;world.simdPosition-=body.position;
                NSDictionary *gate=FSJSON(FSURL(@"maps",body.identifier,@"json"))[@"dockingPortal"];
                SCNNode *far=DFarBerth(gate,metal,DTexture(@"industrial/oxide"));[world addChildNode:far];_farBerths[body.identifier]=far;
                NSArray *mounts=f[@"sockets"]; if(mounts.count!=4)continue;
                NSMutableArray *points=[mounts mutableCopy];[points addObject:f[@"hub"]];
                for(NSUInteger i=0;i<points.count;i++){
                    simd_float3 donor=JSONVec3(@{@"p":points[i]},@"p",0)+body.position;
                    simd_float3 end=simd_mul(simd_inverse(frame),simd_make_float4(donor,1)).xyz;
                    // Recess the mating surface 0.12m into the donor; there is no visible seam.
                    simd_float3 start=(simd_float3){end.x,end.y,-8.25};end.z+=.12f;
                    SCNNode *strut=DCoupling(start,end,i<4?.45f:1.75f,metal);
                    strut.name=i<4?@"mount-stanchion":@"pressure-coupling";[world addChildNode:strut];
                }
                [node addChildNode:world];break;
            }
        }
        node.simdPosition = body.position;
        [_parent addChildNode:node];
        _bodies[body.identifier] = node;
    }
}

- (void)buildCraft {
    for (NSString *key in _ships.allKeys) {
        BOOL present=NO;
        for (DCraft *craft in _world.craft) if ([key isEqual:craft.instanceID]) { present=YES; break; }
        if (present) continue;
        [_ships[key].node removeFromParentNode];
        [_ships removeObjectForKey:key];
        [_paintApplied removeObjectForKey:key];
    }
    for(DCraft *craft in _world.craft){
        if (_ships[craft.instanceID]) continue;
        const ShipDef *def=ShipDefNamed(craft.identifier);
        NSURL *model=def?FSURL(@"models",@(def->mesh),@"scn"):nil;
        SCNScene *actual=model?[SCNScene sceneWithURL:model options:nil error:nil]:nil;
        __block BOOL real=NO;
        [actual.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            if(n.geometry&&n.geometry.geometryElementCount>0){real=YES;*stop=YES;}
        }];
        ShipView *view=real?[self shipView:craft.identifier]:nil;
        if(!view.node){
            _fleetAssetError=[NSString stringWithFormat:@"Missing or invalid flyable hull %@. Rebuild the game resources.",craft.identifier];
            return;
        }
        // ShipView deliberately caches geometry by fit. A dealership can have
        // another real hull of the player's owned fit. Give each visual its
        // own material objects, sharing immutable geometry buffers only.
        [view.node enumerateHierarchyUsingBlock:^(SCNNode *child,BOOL *stop){
            if(!child.geometry)return;
            SCNGeometry *copy=[child.geometry copy];NSMutableArray *mats=[NSMutableArray array];
            for(SCNMaterial *m in child.geometry.materials)[mats addObject:[m copy]];
            copy.materials=mats;child.geometry=copy;
        }];
        view.node.name=[@"craft:" stringByAppendingString:craft.instanceID];
        _ships[craft.instanceID]=view;
        [_parent addChildNode:view.node];
    }
}

- (SCNNode *)buildPerson:(DPerson *)person {
    DPersonPlayback *playback=_retiredPeople[person.identifier];
    SCNNode *node=playback?[_characters nodeForPerson:person restoringPlayback:playback]:[_characters nodeForPerson:person];
    if (!node && (playback || [DPeople localPackRequested])) {
        _characterLoadError=[NSString stringWithFormat:@"Local crew appearance missing: %@ / %@",person.appearance,person.uniform?:@""];
        NSLog(@"Driftline: %@",_characterLoadError);
        return nil;
    }
    if (!node) {
        // Headless/public map witnesses may omit the separately licensed
        // release art package. Normal DMode validates it before entering;
        // an explicitly selected local preview may never take this path.
        node=[SCNNode nodeWithGeometry:[SCNCapsule capsuleWithCapRadius:.28 height:1.7]];
        node.geometry.firstMaterial.diffuse.contents=SKColor.orangeColor;
    }
    [_retiredPeople removeObjectForKey:person.identifier];
    [_parent addChildNode:node];
    _people[person.identifier]=node;
    return node;
}

- (void)buildPeople {
    NSMutableArray *people=[NSMutableArray arrayWithObject:_world.player];
    [people addObjectsFromArray:_world.crew];
    for (DPerson *person in people) [self buildPerson:person];
}

- (void)syncUtilityBeam {
    DBody *target=_world.utilityTarget;
    if (!target || _world.actionProgress<=0 || _world.activity!=DFlying) {
        _utilityBeam.hidden=YES;
        return;
    }
    if (!_utilityBeam) {
        _utilityBeam=[SCNNode nodeWithGeometry:[SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0]];
        _utilityBeam.name=@"utility-beam";
        SCNMaterial *material=_utilityBeam.geometry.firstMaterial;
        material.lightingModelName=SCNLightingModelConstant;
        material.blendMode=SCNBlendModeAdd;
        material.writesToDepthBuffer=NO;
        [_parent addChildNode:_utilityBeam];
    }
    simd_float3 start=_world.cameraFocus+QuatForward(_world.shipOrientation)*4.f;
    simd_float3 delta=target.position-start;
    float width=target.pirate?.55f:.18f;
    width*=1+.24f*sinf(_distressPulse*31.f);
    _utilityBeam.hidden=NO;
    _utilityBeam.simdPosition=start+delta*.5f;
    _utilityBeam.simdOrientation=LookRotation(simd_normalize(delta),QuatUp(_world.shipOrientation));
    _utilityBeam.simdScale=(simd_float3){width,width,simd_length(delta)};
    _utilityBeam.geometry.firstMaterial.diffuse.contents=target.pirate
        ? [SKColor colorWithRed:.25 green:.86 blue:1 alpha:.8]
        : [SKColor colorWithRed:1 green:.65 blue:.15 alpha:.92];
}

- (void)probeModel:(SCNNode *)node at:(simd_float3)point orientation:(simd_quatf)frame {
    if (!_viewIllumination) return;
    WorldLightSample sample;
    if (![_viewIllumination sampleLightAt:point result:&sample]) {
        // A missing corner is not a black light. Neutral low ambient is the
        // conservative interior fallback (also avoids flashing to PBR).
        sample=(WorldLightSample){.ambient={.025f,.025f,.025f},.direction={0,1,0}};
    }
    sample.direction=simd_act(frame,sample.direction);
    DProbeBinding *binding=[_probeMaterials objectForKey:node];
    if (!binding) {
        NSArray *mats=[DPeople externalMaterialsForNode:node];
        if (mats) {
            // External geometry keeps its original element/material slots.
            // A probe changes one actor-wide uniform, once per actual binding.
            NSMutableArray *bound=[NSMutableArray array];
            for (SCNMaterial *material in mats) {
                if ([bound indexOfObjectIdenticalTo:material]!=NSNotFound) continue;
                [bound addObject:material];
                WorldConfigureProbeMaterial(material);
            }
            mats=bound.copy;
        } else mats=WorldProbeMaterials(node);
        binding=[DProbeBinding new];binding.materials=mats;
        [_probeMaterials setObject:binding forKey:node];
    }
    if (binding.illumination!=_viewIllumination) {
        binding.illumination=_viewIllumination;
        binding->submittedValid=false;
    }
    DPaintProbe(binding,sample);
}

- (void)sync:(float)dt viewport:(CGSize)viewport {
    if(_fleetAssetError||_spaceAssetError)return;
    _distressPulse += dt;
    BOOL onFoot = _world.activity == DOnFoot;
    BOOL hangarView = _world.hangarVisible;
    NSString *port = onFoot?nil:_world.flightPort;
    NSString *localPort=onFoot&&[_world.interior isEqualToString:_world.dockedStation]?_world.dockedStation:nil;
    BOOL sectorBerth=port.length>0;
    simd_float4x4 portFrame=sectorBerth?[_world sectorFromPort:port]:matrix_identity_float4x4;
    simd_quatf displayFrame=onFoot&&localPort?simd_quaternion([_world sectorFromPort:localPort]):
        (onFoot&&_world.aboard?_world.shipOrientation:simd_quaternion(0,(simd_float3){0,1,0}));
    // Transport the last actually applied camera, not a sector-space vector
    // directly into a rotated cabin/berth (or vice versa).
    if(_camReady){
        simd_quatf transport=simd_mul(simd_inverse(displayFrame),_priorDisplayFrame);
        _lastBoom=simd_act(transport,_lastBoom);
        if(_wasWalking!=onFoot || (_wasWalking && ![_cameraInterior isEqualToString:_world.interior]))
            _camera.simdOrientation=simd_mul(transport,_camera.simdOrientation);
    }
    _priorDisplayFrame=displayFrame;
    if (onFoot) {
        [self showInterior:_world.interior];
        if (!_stationLoadError.length && _cargoRevision != _world.cargoRevision) [self rebuildRuntimeProps];
    } else if (sectorBerth) [self showInterior:port];
    else if (hangarView) [self showInterior:@"drift"];
    else {
        [_directShadow invalidate]; _directShadow=nil; _directReviewed=NO;
        _worldScene.renderer = nil;
        _viewCollision = nil;
        _viewIllumination=nil;
        _loadedInterior = nil;_interiorMap=nil;_bakedScannerLights=nil;_stationLoadError=nil;
        _pipeEffects=nil;
        _bspReady = NO;
        _props.hidden = YES;_propContacts.hidden=YES;
    }
    if(_stationLoadError.length)return;
    [_pipeEffects updateAtTime:_distressPulse];
    // Resolve the visible world first: on boarding/leaving, the old map's lighting
    // must not survive for a frame. Baked interiors need only a soft actor fill.
    BOOL interiorLit = _bspReady;
    _fillNode.light.intensity = interiorLit ? 12 : 420;
    _shadowNode.light.intensity = interiorLit ? 45 : 280;
    _ambientNode.light.intensity = interiorLit ? 70 : 170;
    _sunNode.light.intensity = interiorLit ? 160 : 1100;
    _sunNode.light.castsShadow = interiorLit;
    _fillNode.hidden = !onFoot;
    _shadowNode.hidden = !onFoot;
    if (onFoot) {
        simd_float3 body = _world.player.position;
        _fillNode.simdPosition = body + simd_make_float3(0, 2.35f, 0);
        _shadowNode.simdPosition = body + simd_make_float3(0.4f, 3.4f, 0.2f);
        _shadowNode.simdOrientation = LookRotation(simd_make_float3(-0.08f, -1, -0.04f), simd_make_float3(0, 0, 1));
    }
    if(_bspReady){
        _worldScene.renderer.node.simdTransform=portFrame;_props.simdTransform=portFrame;_propContacts.simdTransform=portFrame;
        if(!_propProbeReady || _propProbeSector!=sectorBerth){
            simd_quatf frame=simd_quaternion(portFrame);
            for(SCNNode *prop in _props.childNodes){
                SCNVector3 lo,hi;simd_float3 center={0,.5f,0};
                if([prop getBoundingBoxMin:&lo max:&hi]) center=(simd_float3){(lo.x+hi.x)*.5f,(lo.y+hi.y)*.5f,(lo.z+hi.z)*.5f};
                [self probeModel:prop at:prop.simdPosition+simd_act(prop.simdOrientation,center) orientation:frame];
            }
            _propProbeReady=YES;_propProbeSector=sectorBerth;
        }
    }
    for(NSString *sid in _farBerths)_farBerths[sid].hidden=sectorBerth && _bspReady && [sid isEqualToString:port];
    _hangar.hidden = !(onFoot || hangarView) || _bspReady;
    BOOL driftHangar = hangarView && [_loadedInterior isEqualToString:@"drift"];
    _hangarLights.hidden = !driftHangar;
    _cues.hidden = !driftHangar || _bspReady;
    // At most one extra view per capturable fit. Reuse it across loads,
    // even if checkpoint restoration enumerates prizes in a new order.
    if (_ships.count!=_world.craft.count) [self buildCraft];
    for (DCraft *craft in _world.craft) {
        if (!_ships[craft.instanceID]) [self buildCraft];
        ShipView *view=_ships[craft.instanceID];
        SCNNode *node=view.node;
        BOOL flyingThis=!onFoot&&[_world ownsCraft:craft]&&[craft.identifier isEqual:_world.trade.ledger.ship]&&!craft.parked;
        BOOL parkedLocal=onFoot&&!_world.aboard&&craft.parked&&[craft.station isEqual:_world.interior];
        BOOL parkedInFlight=!onFoot&&craft.parked&&((driftHangar&&[craft.station isEqual:@"drift"])||(sectorBerth&&[craft.station isEqual:port]));
        node.hidden=!(flyingThis||parkedLocal||parkedInFlight);
        node.simdPosition=parkedLocal?[_world localPositionForCraft:craft]:craft.position;
        node.simdOrientation=parkedLocal?[_world localOrientationForCraft:craft]:craft.orientation;
        if(!node.hidden)
            [view updateThrottle:flyingThis?craft.move.throttle:0 boost:flyingThis&&craft.move.boosting hull:1 alive:YES dt:dt];
        NSString *paint=[_world ownsCraft:craft]?[_world.trade liveryForShip:craft.identifier]:@"concord";
        if(![paint isEqual:_paintApplied[craft.instanceID]]){
            [self tintShip:node livery:paint];_paintApplied[craft.instanceID]=paint;
        }
    }
    if (onFoot || hangarView || sectorBerth) {_props.hidden=NO;_propContacts.hidden=NO;}
    BOOL alert = _world.trade.heat > 0 || [_world.trade contrabandTonnes] > 0;
    SKColor *scan = alert ? [SKColor colorWithRed:1 green:0.22 blue:0.16 alpha:1]
        : [SKColor colorWithRed:1 green:0.72 blue:0.22 alpha:1];
    if(!_scannerAlertKnown||_scannerAlert!=alert){
        for(SCNMaterial *m in _bakedScannerLights){m.emission.contents=scan;m.emission.intensity=1.5;}
        _scannerAlertKnown=YES;_scannerAlert=alert;
    }
    for (SCNNode *prop in _props.childNodes) {
        if (![prop.name isEqualToString:@"ScannerArch"]) continue;
        [prop enumerateChildNodesUsingBlock:^(SCNNode *child, BOOL *stop) {
            if (!child.geometry) return;
            for(SCNMaterial *m in child.geometry.materials)
                if([m.name isEqual:@"PropScanStatus"]) {m.emission.contents=scan;m.emission.intensity=1.5;}
        }];
    }
    NSMutableArray *people = [NSMutableArray arrayWithObject:_world.player];
    [people addObjectsFromArray:_world.crew];
    NSMutableSet *live = [NSMutableSet set];
    for (DPerson *person in people) [live addObject:person.identifier];
    for (NSString *key in _people.allKeys) {
        if ([live containsObject:key]) continue;
        SCNNode *node=_people[key];
        DPersonPlayback *playback=nil;
        if (![DPeople retireNode:node playback:&playback]) {
            // An unsupported provider must never silently discard the motion
            // or show an old station's resident. Fail closed, preserving its
            // current playback for an explicit diagnostic.
            _characterLoadError=[NSString stringWithFormat:@"Crew visual could not retire: %@",key];
            node.hidden=YES;
            continue;
        }
        if (playback) _retiredPeople[key]=playback;
        [_probeMaterials removeObjectForKey:node];
        [node removeFromParentNode];
        [_people removeObjectForKey:key];
    }
    for (DPerson *person in people) {
        SCNNode *node = _people[person.identifier];
        if (!node) node=[self buildPerson:person];
        if (!node) continue;
        BOOL show = onFoot;
        node.hidden = !show;
        BOOL animated=[DPeople pose:node person:person visible:show interiorRevision:_world.interiorRevision dt:dt];
        if (!animated && [DPeople localPackRequested]) {
            _characterLoadError=[NSString stringWithFormat:@"Local crew pose failed: %@",person.identifier];
            node.hidden=YES;
            continue;
        }
        if(show&&_bspReady) [self probeModel:node at:person.position+(simd_float3){0,.95f,0} orientation:simd_quaternion(0,(simd_float3){0,1,0})];
    }
    for (DBody *body in _world.bodies) {
        SCNNode *node = _bodies[body.identifier];
        if (body.pirate && body.hull<=0) {
            if (node) {
                [node removeFromParentNode];
                [_bodies removeObjectForKey:body.identifier];
            }
            continue;
        }
        if (!node) {
            node = body.canister
                ? [SCNNode nodeWithGeometry:[SCNBox boxWithWidth:3.2 height:2.4 length:3.2 chamferRadius:0.2]]
                : [self capital:body];
            if (body.canister) {
                BOOL rare = [body.identifier hasPrefix:@"salvage"];
                SKColor *glow = rare ? [SKColor colorWithRed:0.35 green:0.95 blue:0.85 alpha:1]
                    : [SKColor colorWithRed:1 green:0.82 blue:0.28 alpha:1];
                node.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
                node.geometry.firstMaterial.diffuse.contents = glow;
                node.geometry.firstMaterial.emission.contents = glow;
            }
            [_parent addChildNode:node];
            _bodies[body.identifier] = node;
        }
        node.simdPosition = body.position;
        node.hidden = (([body.identifier hasPrefix:@"can"] || [body.identifier hasPrefix:@"salvage"])
                && (!body.canister || body.position.y < -1000))
            || ([body.identifier isEqualToString:@"drift"] && hangarView);
        if (body.drivesDown) node.simdOrientation=body.disabledAttitude;
        else if (simd_length_squared(body.velocity) > 1)
            node.simdOrientation = LookRotation(simd_normalize(body.velocity), simd_make_float3(0, 1, 0));
        if ([body.identifier isEqualToString:@"wreck"]) {
            float pulse = 0.55f + 0.45f * (0.5f + 0.5f * sinf(_distressPulse * 4.2f));
            SCNNode *glow = [node childNodeWithName:@"distress" recursively:NO];
            glow.opacity = pulse;
            SCNNode *lamp = [node childNodeWithName:@"distress-lamp" recursively:NO];
            lamp.light.intensity = 900 + 1100 * pulse;
        }
    }
    [self syncUtilityBeam];
    NSArray<DShot *> *shots = _world.shots;
    while (_shotNodes.count < shots.count) {
        SCNNode *bolt = [SCNNode nodeWithGeometry:[SCNBox boxWithWidth:0.35 height:0.35 length:4.2 chamferRadius:0.08]];
        bolt.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
        [_parent addChildNode:bolt];
        [_shotNodes addObject:bolt];
    }
    for (NSUInteger s = 0; s < _shotNodes.count; s++) {
        SCNNode *bolt = _shotNodes[s];
        if (s >= shots.count) { bolt.hidden = YES; continue; }
        DShot *shot = shots[s];
        bolt.hidden = onFoot;
        bolt.simdPosition = shot.position;
        if (simd_length_squared(shot.velocity) > 1)
            bolt.simdOrientation = LookRotation(simd_normalize(shot.velocity), simd_make_float3(0, 1, 0));
        SKColor *tint = shot.fromPlayer ? [SKColor colorWithRed:0.35 green:0.95 blue:1 alpha:1]
            : [SKColor colorWithRed:1 green:0.32 blue:0.22 alpha:1];
        if (shot.fromPlayer && shot.damage>=25) tint=[SKColor colorWithRed:1 green:.81 blue:.32 alpha:1];
        if (shot.fromPlayer && shot.damage<=10) tint=[SKColor colorWithRed:.47 green:1 blue:.61 alpha:1];
        bolt.simdScale=(simd_float3){1,1,clampf(shot.damage/18.f,.55f,1.9f)};
        bolt.geometry.firstMaterial.diffuse.contents = tint;
        bolt.geometry.firstMaterial.emission.contents = tint;
    }
    simd_float3 focus = _world.cameraFocus;
    SandboxCameraProfile profile = SandboxHarborCameraProfile();
    profile.duration = 0.35f;
    // A conservative swept cube contains all four corners of the actual near
    // plane in any orientation, including the FOV eased in this frame.
    float fov = fmaxf(_camera.camera.fieldOfView, onFoot ? 58.f : (_world.boosting ? 76.f : 68.f));
    float halfY = _camera.camera.zNear*tanf(fov*(float)M_PI/360.f);
    float aspect = viewport.height>0 && viewport.width>0 ? viewport.width/viewport.height : 1.f;
    float radius = fmaxf(.14f, hypotf(_camera.camera.zNear, hypotf(halfY, halfY*aspect)) + .005f);
    if (_world.activity != DOnFoot) {
        simd_float3 back = -QuatForward(_world.shipOrientation);
        simd_float3 up = QuatUp(_world.shipOrientation);
        simd_float3 desired = focus + back * 18 + up * 5;
        if (_camReady && _wasWalking) {
            // Previous interior and flight use different origins. Carry the
            // actual last visible boom and look, never the unchecked desired pose.
            _entryBoom = _lastBoom;
            _entryLook = _camera.simdOrientation;
            _follow = SandboxFollowCameraMake();
        }
        if (!_followReady) {
            SandboxFollowCameraFollowVehicle(&_follow, focus);
            _followReady = YES;
        } else {
            float yaw = _world.lookYaw;
            SandboxFollowCameraEnter(&_follow, focus, focus, YES, &yaw, YES, atan2f(-back.x, -back.z), dt, profile.duration);
        }
        simd_float3 blended = desired;
        if (_follow.blend < 0.999f) {
            float t = _follow.blend * _follow.blend * (3.f - 2.f * _follow.blend);
            simd_float3 start = focus + _entryBoom;
            blended = start + (desired - start) * t;
        }
        if (_world.settle > 0) blended.y -= 0.35f * (_world.settle / 0.45f);
        if(sectorBerth && _viewCollision){
            simd_float4x4 inv=simd_inverse(portFrame);simd_float3 a=simd_mul(inv,simd_make_float4(focus,1)).xyz;
            simd_float3 b=simd_mul(inv,simd_make_float4(blended,1)).xyz;
            // Do not pull against the map compiler's sky from deep space.
            simd_float3 c=(a.z>=-60 && a.z<=-8 && fabsf(a.x)<17 && a.y>=0 && a.y<14.5f)
                ?SandboxPullCamera(_viewCollision,a,b,radius):b;
            _camera.simdPosition=simd_mul(portFrame,simd_make_float4(c,1)).xyz;
        }else _camera.simdPosition = SandboxPullCamera(_viewCollision, focus, blended, radius);
        simd_float3 ray = focus - _camera.simdPosition;
        simd_quatf view = LookRotation(simd_length_squared(ray) > 1.e-6f ? ray : -back, up);
        float orientT = _follow.blend * _follow.blend * (3.f - 2.f * _follow.blend);
        _camera.simdOrientation = orientT < 1.f ? simd_slerp(_entryLook, view, orientT) : view;
        float targetFov = _world.boosting ? 76.f : 68.f;
        _camera.camera.fieldOfView += (targetFov - _camera.camera.fieldOfView) * MIN(1.f, dt * 6.f);
    } else {
        SandboxFollowCameraWalk(&_follow, dt, profile.duration);
        _followReady = YES;
        simd_float3 desired = DWalkCameraDesired(focus, _world.lookYaw, _world.lookPitch, _world.interior, hangarView && onFoot);
        simd_float3 pulled = [_world pullCameraFrom:focus to:desired radius:radius];
        simd_float3 proposed = pulled;
        if (_camReady) {
            BOOL sameSpace = _wasWalking && [_cameraInterior isEqualToString:_world.interior];
            // Never interpolate absolute coordinates between two local BSPs.
            simd_float3 old = sameSpace ? _camera.simdPosition : focus + _lastBoom;
            if (!sameSpace) {
                float oldLength = simd_length(_lastBoom), newLength = simd_length(desired-focus);
                if (oldLength > newLength && oldLength > .001f) old = focus + _lastBoom*(newLength/oldLength);
            }
            float alpha = 1.f - expf(-fmaxf(0,dt) * 11.f);
            proposed = old + (pulled-old)*alpha;
        }
        // Two legal endpoints may lie either side of a corner. Retract THIS
        // frame's applied pose immediately; only extension is eased.
        _camera.simdPosition = [_world pullCameraFrom:focus to:proposed radius:radius];
        simd_float3 forward = SandboxWalkForward(_world.lookYaw);
        simd_float3 right = simd_make_float3(forward.z, 0, -forward.x);
        simd_float3 look = focus + forward * 1.15f - right * 0.16f;
        _camera.simdOrientation = LookRotation(look - _camera.simdPosition, simd_make_float3(0, 1, 0));
        _camera.camera.fieldOfView += (58.f - _camera.camera.fieldOfView) * MIN(1.f, dt * 5.f);
    }
    // Background stays fixed in sector coordinates when we leave one physical
    // frame for another. Use the actual final camera (including collision pull).
    _sky.node.simdWorldOrientation=simd_inverse(displayFrame);
    _sky.node.simdWorldPosition=_camera.simdWorldPosition;
    _camReady = YES;
    _wasWalking = onFoot;
    _lastBoom = _camera.simdPosition - focus;
    _cameraInterior = onFoot ? _world.interior : nil;
    // The optional fixture channel is already in the static BSP. It only
    // removes that source's direct contribution when real people block it;
    // no change to the shared gait, original lights, or baked ambient.
    if(onFoot&&_bspReady){
        id<WorldRenderer> renderer=_worldScene.renderer;
        if(!_directReviewed){
            _directReviewed=YES;
            if([renderer conformsToProtocol:@protocol(WorldBakedDirectLightingV1)])
                _directShadow=[[WorldDirectShadow alloc] initWithRenderer:(id<WorldRenderer,WorldBakedDirectLightingV1>)renderer parent:_parent];
        }
        if(_directShadow) [_directShadow updateCasters:_people.allValues];
    }else [_directShadow invalidate];
}

@end
