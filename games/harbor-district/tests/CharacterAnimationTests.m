#import "Checks.h"
#import "../cgame/HCharacterAnimation.h"
#import "../cgame/HCharacterVisual.h"
#import "SkeletalLocalCharacterPack.h"
#import "SkeletalSceneMotion.h"
#import <CommonCrypto/CommonDigest.h>
#import <Metal/Metal.h>

static NSData *Pose(double angle,double shift) {
    simd_double4x4 root=simd_matrix4x4(simd_quaternion(angle,(simd_double3){0,0,1}));
    root.columns[3]=(simd_double4){shift,0,0,1};
    simd_double4x4 elbow=matrix_identity_double4x4,wrist=matrix_identity_double4x4;
    elbow.columns[3]=(simd_double4){1,0,0,1};wrist.columns[3]=(simd_double4){.5,0,0,1};
    elbow=simd_mul(root,elbow);wrist=simd_mul(elbow,wrist);
    simd_double4x4 world[]={root,elbow,wrist};
    return [NSData dataWithBytes:world length:sizeof(world)];
}

static simd_double4x4 Bone(NSData *data,NSUInteger bone) {
    simd_double4x4 m;memcpy(&m,(const uint8_t *)data.bytes+bone*sizeof(m),sizeof(m));return m;
}

static NSDictionary *Loop(NSArray *frames,double distance,double stance,NSArray *contacts) {
    NSMutableDictionary *d=[@{@"frames":frames,@"fps":@20,@"duration":@(.05*frames.count),@"loop":@YES} mutableCopy];
    if(distance>0) {
        d[@"distanceMetresPerCycle"]=@(distance);d[@"stancePhase"]=@(stance);d[@"contactPhases"]=contacts;
    }
    return d;
}

static SkeletalMotionRequest Action(HCharacterActionKind kind,HCharacterActionClock clock,float speed,float progress) {
    return HCharacterRequest((HCharacterAction){kind,clock,HCharacterAnchorGround,progress,speed,NSNotFound});
}

static NSString *Digest(NSData *data) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
    NSMutableString *hex=[NSMutableString string];
    for(NSUInteger i=0;i<sizeof(hash);i++)[hex appendFormat:@"%02x",hash[i]];
    return hex;
}
static NSDictionary *WritePacket(NSURL *folder,NSString *filename,NSDictionary *packet) {
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:packet format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    HCheck(data && [data writeToURL:[folder URLByAppendingPathComponent:filename] atomically:YES]);
    return @{@"file":filename,@"sha256":Digest(data)};
}
// Authored synthetic pixels: same dimensions, different content. No owner assets.
static NSData *Pixel(uint8_t green) {
    NSBitmapImageRep *image=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:1 pixelsHigh:1 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:4 bitsPerPixel:32];
    const uint8_t rgba[]={127,green,32,255};
    memcpy(image.bitmapData,rgba,sizeof(rgba));
    return [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

// A generated one-joint CPK1 fixture, not an external authored asset.
static void CompactTestU16(NSMutableData *d,uint16_t v){const uint8_t bytes[]={v&255,v>>8};[d appendBytes:bytes length:2];}
static void CompactTestFloat(NSMutableData *d,float v){uint32_t bits;memcpy(&bits,&v,4);const uint8_t bytes[]={bits&255,(bits>>8)&255,(bits>>16)&255,bits>>24};[d appendBytes:bytes length:4];}
static NSData *CompactTestTranslation(void){
    NSMutableData *d=[NSMutableData dataWithBytes:"CPK1" length:4];CompactTestU16(d,1);CompactTestU16(d,2);const uint8_t flags=6;[d appendBytes:&flags length:1];
    for(int i=0;i<3;i++)CompactTestFloat(d,0);CompactTestFloat(d,.3f);
    for(int i=0;i<4;i++)CompactTestFloat(d,i==3?1:0);CompactTestU16(d,0);CompactTestU16(d,65535);return d;
}
static NSData *CompactTestRotation(BOOL range,BOOL wide){
    NSMutableData *d=[NSMutableData dataWithBytes:"CPK1" length:4];CompactTestU16(d,1);CompactTestU16(d,2);const uint8_t flags=range?32:wide?1:0;[d appendBytes:&flags length:1];for(int i=0;i<3;i++)CompactTestFloat(d,0);
    if(range){const uint8_t mask=8;[d appendBytes:&mask length:1];for(int i=0;i<3;i++)CompactTestFloat(d,0);for(int i=0;i<3;i++)CompactTestFloat(d,i==2?.09983342f:0);}
    const uint8_t indices=15;[d appendBytes:&indices length:1]; // omitted w for both keys
    if(wide){for(int i=0;i<5;i++)CompactTestU16(d,0);CompactTestU16(d,(uint16_t)llround(sin(.1)*sqrt(2.)*32767));}
    else{const int8_t a[]={range?-127:0,range?-127:0,range?-127:0,range?-127:0,range?-127:0,range?127:(int8_t)llround(sin(.1)*sqrt(2.)*127)};[d appendBytes:a length:sizeof(a)];}
    return d;
}
static void CheckCompactTracks(void){
    simd_double4x4 identity=matrix_identity_double4x4;NSData *bind=[NSData dataWithBytes:&identity length:sizeof(identity)];SkeletalOffsetRig *rig=[[SkeletalOffsetRig alloc]initWithNames:@[@"root"] parents:@[@-1] bindWorld:bind];HCheck(rig);
    NSDictionary *base=@{@"compactPoseBytes":CompactTestTranslation(),@"fps":@20,@"duration":@.05,@"loop":@NO};
    SkeletalCompactClipPreparation *preparation=[[SkeletalCompactClipPreparation alloc]initWithRig:rig];SkeletalOffsetClip *a=[preparation clipWithSemantic:@"action" record:base],*b=[preparation clipWithSemantic:@"other" record:base];
    HCheck(a&&b&&a!=b&&a.frameCount==2&&!a.looping&&[a valueForKey:@"compactFrames"]==[b valueForKey:@"compactFrames"]);
    HCheck(![a valueForKey:@"frames"]&&![a valueForKey:@"localFrames"]);preparation=nil;
    HCheck(fabs(Bone([a samplePhase:0],0).columns[3].x)<1e-8&&fabs(Bone([a samplePhase:.5],0).columns[3].x-.15)<1e-6&&fabs(Bone([a samplePhase:1],0).columns[3].x-.3)<1e-6);
    for(NSUInteger mode=0;mode<3;mode++){
        NSMutableDictionary *r=base.mutableCopy;r[@"compactPoseBytes"]=CompactTestRotation(mode==2,mode==1);SkeletalOffsetClip *clip=[[SkeletalOffsetClip alloc]initWithSemantic:@"rotation" rig:rig record:r];HCheck(clip);
        simd_double4x4 world=Bone([clip samplePhase:1],0);double angle=atan2(world.columns[0].y,world.columns[0].x);HCheck(fabs(angle-.2)<(mode?1e-4:.012));
    }
    NSMutableDictionary *bad=base.mutableCopy;NSMutableData *bytes=[base[@"compactPoseBytes"] mutableCopy];[bytes appendBytes:"x" length:1];bad[@"compactPoseBytes"]=bytes;HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"bad" rig:rig record:bad]);
    bytes=[base[@"compactPoseBytes"] mutableCopy];[bytes setLength:bytes.length-1];bad[@"compactPoseBytes"]=bytes;HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"bad" rig:rig record:bad]);
    bytes=[base[@"compactPoseBytes"] mutableCopy];((uint8_t*)bytes.mutableBytes)[8]=128;bad[@"compactPoseBytes"]=bytes;HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"bad" rig:rig record:bad]);
    bytes=[CompactTestRotation(YES,NO) mutableCopy];((uint8_t*)bytes.mutableBytes)[21]=0;bad[@"compactPoseBytes"]=bytes;HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"bad" rig:rig record:bad]);
    bytes=[CompactTestRotation(NO,NO) mutableCopy];((uint8_t*)bytes.mutableBytes)[22]=128;bad[@"compactPoseBytes"]=bytes;HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"bad" rig:rig record:bad]);
    bad=base.mutableCopy;bad[@"frames"]=@[bind,bind];HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"bad" rig:rig record:bad]);
    bad=base.mutableCopy;bad[@"duration"]=@99;HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"bad" rig:rig record:bad]);
}

// Slots 0, 1 and 11 are the same draw state but have different geometry;
// 6 and 7 share a fractional authored color. Opaque/blend, front/two-sided,
// distinct pixels, implicit white and explicit calibrated RGB stay distinct.
static NSArray *PaletteRows(NSData *green,NSData *black) {
    NSArray *sources=@[@{@"imageBytes":green},
            @{@"imageBytes":green,@"color":@[@1,@2,@3],@"name":@"different part"},
            @{@"imageBytes":green,@"doubleSided":@YES},
            @{@"imageBytes":green,@"alpha":@"blend"},
            @{@"imageBytes":green,@"doubleSided":@YES,@"alpha":@"blend"},
            @{@"imageBytes":black},@{@"color":@[@12.25,@23,@45]},@{@"color":@[@12.25,@23.,@45]},
            @{@"color":@[@12.2501,@23,@45]},@{},@{@"color":@[@255,@255,@255]},@{@"imageBytes":green}];
    NSMutableArray *rows=[NSMutableArray array];
    for (NSUInteger i=0;i<sources.count;++i) {
        uint32_t first=(uint32_t)(i%3);
        const uint32_t tri[]={first,(first+1)%3,(first+2)%3};
        NSMutableDictionary *part=[sources[i] mutableCopy];
        part[@"triangles"]=[NSData dataWithBytes:tri length:sizeof(tri)];[rows addObject:part];
    }
    return rows;
}
// Compare the actual posed geometry returned by the pack with its original
// U32 triangle stream: identical material/face choice, position, normal, UV
// and misses. SceneKit receives the original skinned vertex sources in both.
static void CheckIndexPicking(SCNGeometry *posed, NSData *source) {
    SCNGeometryElement *u32=[SCNGeometryElement geometryElementWithData:source
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:1 bytesPerIndex:4];
    SCNGeometry *original=[SCNGeometry geometryWithSources:posed.geometrySources elements:@[u32]];
    original.materials=posed.materials;
    // Query a real, prepared scene, as the city's native facade/selection
    // path does. A detached node hierarchy has no active SceneKit scene.
    SCNRenderer *renderers[2];
    for(unsigned i=0;i<2;++i){
        renderers[i]=[SCNRenderer rendererWithDevice:nil options:nil];
        SCNScene *scene=[SCNScene scene];renderers[i].scene=scene;
        [scene.rootNode addChildNode:[SCNNode nodeWithGeometry:i?posed:original]];
        HCheck([renderers[i] prepareObject:scene shouldAbortBlock:nil]);
    }
    SCNGeometrySource *positions=[posed geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    HCheck(positions.vectorCount==3 && positions.dataStride==3*sizeof(float));
    const uint8_t *bytes=positions.data.bytes;
    float xyz[9];memcpy(xyz,bytes+positions.dataOffset,sizeof(xyz));
    CGFloat x=(xyz[0]+xyz[3]+xyz[6])/3,y=(xyz[1]+xyz[4]+xyz[7])/3;
    for (unsigned ray=0;ray<3;++ray) {
        CGFloat z=ray==1?-2:2,dx=ray==2?4:0;
        SCNVector3 start=SCNVector3Make(x+dx,y,z),end=SCNVector3Make(x+dx,y,-z);
        NSDictionary *opts=@{SCNHitTestBackFaceCullingKey:@NO,SCNHitTestBoundingBoxOnlyKey:@NO,
            SCNHitTestIgnoreChildNodesKey:@NO,SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest)};
        NSArray<SCNHitTestResult *> *a=[renderers[0].scene.rootNode hitTestWithSegmentFromPoint:start toPoint:end options:opts];
        NSArray<SCNHitTestResult *> *b=[renderers[1].scene.rootNode hitTestWithSegmentFromPoint:start toPoint:end options:opts];
        fprintf(stderr,"skeletal pick ray=%u U32=%lu U16=%lu origin=(%.3f %.3f %.3f)\n",
                ray,(unsigned long)a.count,(unsigned long)b.count,(double)start.x,(double)start.y,(double)start.z);
        HCheck(a.count==(ray==2?0:1));
        HCheck(b.count==a.count);
        if (a.count) {
            HCheck(a[0].geometryIndex==b[0].geometryIndex && a[0].faceIndex==b[0].faceIndex &&
                   SCNVector3EqualToVector3(a[0].localCoordinates,b[0].localCoordinates) &&
                   SCNVector3EqualToVector3(a[0].localNormal,b[0].localNormal) &&
                   CGPointEqualToPoint([a[0] textureCoordinatesWithMappingChannel:0],
                                       [b[0] textureCoordinatesWithMappingChannel:0]));
        }
    }
}

static void CheckCharacterLighting(SCNMaterial *m) {
    HCheck([m.lightingModelName isEqual:SCNLightingModelLambert] && m.locksAmbientWithDiffuse);
    HCheck(m.specular.intensity==0 && m.reflective.intensity==0 &&
           m.emission.intensity==0 && m.selfIllumination.intensity==0);
}

static void CheckMaterialSlots(SkeletalLocalPack *pack,NSArray *parts) {
    const uint8_t group[]={0,0,1,2,3,4,5,5,6,7,8,0};
    SkeletalLocalCharacter *a=[pack characterForAppearance:@"fixture" variant:3 identity:@"paletteA" targetHeight:1.8];
    SkeletalLocalCharacter *b=[pack characterForAppearance:@"fixture" variant:3 identity:@"paletteB"];
    HCheck(b && simd_all(b.node.simdScale == (simd_float3){1,1,1}));
    HCheck(fabs(a.height-1.8)<.00001 && b.height>0);
    HCheck(a && b && parts.count==sizeof(group) && a.materials.count==parts.count && b.materials.count==parts.count);
    HCheck(a.node.geometry.geometryElementCount==(NSInteger)parts.count && [a.node.geometry.materials isEqualToArray:a.materials]);
    for (NSUInteger i=0;i<parts.count;++i) {
        SCNMaterial *m=a.materials[i];
        SCNGeometryElement *element=[a.node.geometry geometryElementAtIndex:(NSInteger)i];
        NSData *authored=parts[i][@"triangles"];
        HCheck(element.primitiveType==SCNGeometryPrimitiveTypeTriangles && element.primitiveCount==1 &&
               element.bytesPerIndex==sizeof(uint16_t) && element.data.length*2==authored.length);
        for (NSUInteger j=0;j<authored.length/sizeof(uint32_t);++j) {
            uint32_t expected;uint16_t actual;
            memcpy(&expected,(const uint8_t *)authored.bytes+j*sizeof(expected),sizeof(expected));
            memcpy(&actual,(const uint8_t *)element.data.bytes+j*sizeof(actual),sizeof(actual));
            HCheck(actual==expected);
        }
        CheckCharacterLighting(m);
        HCheck(m.diffuse.wrapS==SCNWrapModeClamp &&
               m.diffuse.wrapT==SCNWrapModeClamp && m.diffuse.minificationFilter==SCNFilterModeLinear &&
               m.diffuse.mipFilter==SCNFilterModeLinear && m.diffuse.magnificationFilter==SCNFilterModeLinear);
        HCheck(m.doubleSided==(i==2||i==4) && m.writesToDepthBuffer!=(i==3||i==4));
        if (i==3 || i==4) HCheck(m.transparencyMode==SCNTransparencyModeAOne && m.blendMode==SCNBlendModeAlpha);
        for (NSUInteger j=0;j<parts.count;++j) {
            HCheck((m==a.materials[j])==(group[i]==group[j]));
            HCheck((b.materials[i]==b.materials[j])==(group[i]==group[j]) && m!=b.materials[j]);
        }
    }
    HCheck([a.materials[6].diffuse.contents isEqual:[NSColor colorWithRed:12.25/255 green:23./255 blue:45./255 alpha:1]]);
    a.materials[1].diffuse.wrapT=SCNWrapModeRepeat;
    HCheck(a.materials[11].diffuse.wrapT==SCNWrapModeRepeat && a.materials[2].diffuse.wrapT==SCNWrapModeClamp &&
           b.materials[1].diffuse.wrapT==SCNWrapModeClamp);
    NSArray *slots=a.materials;
    SkeletalMotionRequest gait={@"walk",SkeletalMotionClockDistance,0,YES,NO,0,.7f};
    HCheck([a applyRequest:gait deltaTime:.04] && slots==a.materials && [a.node.geometry.materials isEqualToArray:slots]);
    HCheck([a suspendPresentation] && !a.materials && [a resumePresentation] && a.materials!=slots);
    HCheck(a.materials[0]!=slots[0] && a.materials[0]==a.materials[1] && a.materials[0].diffuse.wrapT==SCNWrapModeClamp);
}

static void CheckFootPlacement(NSURL *folder, NSDictionary *mesh, NSData *bind) {
    // All keys deliberately float. A visual marked as supported should stand
    // on the actor plane without rewriting the root or pinning airborne poses.
    simd_double4x4 high=matrix_identity_double4x4;
    high.columns[3].y=.02;
    NSData *lift=[NSData dataWithBytes:&high length:sizeof(high)];
    NSArray *keys=@[lift,lift];
    NSMutableDictionary *idle=Loop(keys,0,0,@[]).mutableCopy;
    NSMutableDictionary *walk=Loop(keys,1,0,@[@0,@.5]).mutableCopy;
    idle[@"continuousGroundContact"]=walk[@"continuousGroundContact"]=@YES;
    NSDictionary *clips=@{@"idle":idle,@"walk":walk,@"run":Loop(keys,2,0,@[@0,@.5]),
                           @"jump":@{@"frames":keys,@"fps":@20,@"duration":@.05,@"loop":@NO}};
    NSMutableDictionary *rig=WritePacket(folder,@"feet-rig.plist",@{@"privateLocalOnly":@YES,
        @"names":mesh[@"names"],@"parents":mesh[@"parents"],@"bindWorld":bind,@"clips":clips}).mutableCopy;
    rig[@"family"]=@"test";
    NSMutableDictionary *shoe=[mesh mutableCopy], *element=[mesh[@"elements"][0] mutableCopy];
    element[@"groundSupport"]=@YES;
    shoe[@"elements"]=@[element];
    NSMutableDictionary *model=WritePacket(folder,@"feet.plist",shoe).mutableCopy;
    model[@"rig"]=@"test";model[@"height"]=@2.;
    NSDictionary *manifest=@{@"schema":@2,@"privateLocalOnly":@YES,@"comparisonOnly":@NO,
        @"rigs":@{@"test":rig},@"profiles":@{@"shoe":model},
        @"appearances":@{@"fixture":@{@"family":@"test",@"variants":@[@"shoe"]}}};
    NSURL *url=[folder URLByAppendingPathComponent:@"ground.json"];
    HCheck([[NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL] writeToURL:url atomically:YES]);
    SkeletalLocalPack *pack=[[SkeletalLocalPack alloc]initWithURL:url];
    SkeletalLocalCharacter *actor=[pack characterForAppearance:@"fixture" variant:0 identity:@"a" targetHeight:1.6];
    HCheck(actor && fabs(actor.node.simdPosition.y+.016)<1e-6);
    HCheck([actor.animationReceipt[@"worldPose"] isEqual:lift]);
    SkeletalMotionRequest gait={@"walk",SkeletalMotionClockDistance,0,YES,NO,0,1};
    HCheck([actor applyRequest:gait deltaTime:.2] && fabs(actor.node.simdPosition.y+.016)<1e-6);
    gait.semantic=@"run";
    HCheck([actor applyRequest:gait deltaTime:SkeletalMotionTransitionSeconds/2]);
    HCheck(fabs(actor.node.simdPosition.y+.008)<1e-6);
    HCheck([actor applyRequest:gait deltaTime:.2] && fabs(actor.node.simdPosition.y)<1e-6);
    gait.semantic=@"walk";
    HCheck([actor applyRequest:gait deltaTime:.2] && fabs(actor.node.simdPosition.y+.016)<1e-6);
    HCheck([actor suspendPresentation] && [actor resumePresentation] && fabs(actor.node.simdPosition.y+.016)<1e-6);
    SkeletalMotionRequest jump={@"jump",SkeletalMotionClockNormalized,0,YES,NO,.5,0};
    HCheck([actor applyRequest:jump deltaTime:0] && fabs(actor.node.simdPosition.y)<1e-6);
}

static void CheckLocalPack(void) {
    // A wholly synthetic single-bone triangle validates the runtime loader,
    // without owner assets, hardcoded source bones or authored data.
    NSURL *folder=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL]);
    simd_double4x4 identity=matrix_identity_double4x4,moved=identity;
    moved.columns[3].x=.3;
    NSData *bind=[NSData dataWithBytes:&identity length:sizeof(identity)];
    NSData *other=[NSData dataWithBytes:&moved length:sizeof(moved)];
    NSArray *names=@[@"root"],*parents=@[@-1],*keys=@[bind,other];
    NSDictionary *base=@{@"idle":Loop(keys,0,0,@[]),@"walk":Loop(keys,1,0,@[@0,@.5]),@"run":Loop(keys,2,0,@[@0,@.5])};
    typedef struct {uint32_t bone;float weight,x,y,z,nx,ny,nz;} W;
    // Include depth like a real mesh; a zero-volume broad-phase bound is
    // not a portable witness for triangle hit testing.
    const W rows[]={{0,1,0,0,0,0,0,1},{0,1,1,0,0,0,0,1},{0,1,0,1,.25f,0,0,1}};
    const uint32_t starts[]={0,1,2,3},triangles[]={0,1,2};
    const float uv[]={0,0,1,0,0,1};
    NSData *green=Pixel(255),*black=Pixel(0);
    NSDictionary *mesh=@{@"privateLocalOnly":@YES,@"names":names,@"parents":parents,
        @"bindWorldSHA256":Digest(bind),@"vertexCount":@3,@"triangleCount":@1,
        @"starts":[NSData dataWithBytes:starts length:sizeof(starts)],
        @"records":[NSData dataWithBytes:rows length:sizeof(rows)],@"rawToScene":bind,
        @"uv":[NSData dataWithBytes:uv length:sizeof(uv)],
        @"elements":@[@{@"triangles":[NSData dataWithBytes:triangles length:sizeof(triangles)],@"imageBytes":green}]};
    CheckFootPlacement(folder,mesh,bind);
    NSMutableDictionary *model=WritePacket(folder,@"model.plist",mesh).mutableCopy;
    model[@"rig"]=@"test";model[@"height"]=@1.8;
    NSMutableDictionary *profiles=[@{@"test":model} mutableCopy];
    for (NSString *key in @[@"same",@"different"]) {
        NSMutableDictionary *variant=mesh.mutableCopy,*part=[mesh[@"elements"][0] mutableCopy];
        part[@"imageBytes"]=[key isEqual:@"same"]?green:black;
        part[@"doubleSided"]=@YES;
        part[@"alpha"]=@"blend";
        variant[@"elements"]=@[part];
        NSMutableDictionary *descriptor=WritePacket(folder,[key stringByAppendingPathExtension:@"plist"],variant).mutableCopy;
        descriptor[@"rig"]=@"test"; descriptor[@"height"]=@1.8;
        profiles[key]=descriptor;
    }
    NSArray *paletteRows=PaletteRows(green,black);
    NSMutableDictionary *palette=mesh.mutableCopy;
    palette[@"elements"]=paletteRows;palette[@"triangleCount"]=@(paletteRows.count);
    NSMutableDictionary *paletteModel=WritePacket(folder,@"palette.plist",palette).mutableCopy;
    paletteModel[@"rig"]=@"test";paletteModel[@"height"]=@1.8;profiles[@"palette"]=paletteModel;
    for (NSNumber *loop in @[@YES,@NO]) {
        NSMutableDictionary *clips=base.mutableCopy;
        clips[@"action"]=@{@"frames":keys,@"fps":@20,@"duration":loop.boolValue?@.1:@.05,@"loop":loop};
        NSMutableDictionary *rig=WritePacket(folder,@"rig.plist",@{@"privateLocalOnly":@YES,
            @"names":names,@"parents":parents,@"bindWorld":bind,@"clips":clips}).mutableCopy;
        rig[@"family"]=@"test";
        NSDictionary *manifest=@{@"schema":@2,@"privateLocalOnly":@YES,@"comparisonOnly":@NO,
            @"rigs":@{@"test":rig},@"profiles":profiles,
            @"appearances":@{@"fixture":@{@"family":@"test",@"variants":@[@"test",@"same",@"different",@"palette"]}}};
        NSURL *url=[folder URLByAppendingPathComponent:@"manifest.json"];
        HCheck([[NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL] writeToURL:url atomically:YES]);
        SkeletalLocalPack *pack=[[SkeletalLocalPack alloc]initWithURL:url];
        NSArray *order = manifest[@"appearances"][@"fixture"][@"variants"];
        HCheck([pack matchesAppearance:@"fixture" variants:order rig:@"test"]);
        HCheck(![pack matchesAppearance:@"fixture" variants:order.reverseObjectEnumerator.allObjects rig:@"test"]);
        HCheck(![pack matchesAppearance:@"fixture" variants:order rig:@"other"]);
        HCheck(pack.retainedSkinInfluenceBytes==profiles.count*(sizeof(starts)+sizeof(rows)));
        HCheck(pack && [pack validateAppearance:@"fixture" family:@"test" requiredClips:@[]]);
        HCheck([pack validateAppearance:@"fixture" family:@"test" requiredClips:@[@"action"]]==!loop.boolValue);
        HCheck(![pack validateAppearance:@"fixture" family:@"wrong" requiredClips:@[]]);
        if (loop.boolValue) {
            NSMutableDictionary *shared=manifest.mutableCopy,*neutral=rig.mutableCopy;
            [neutral removeObjectForKey:@"family"];
            shared[@"rigs"]=@{@"test":neutral};
            NSMutableDictionary *two=profiles.mutableCopy;
            for (NSString *key in profiles) {
                NSMutableDictionary *profile=[profiles[key] mutableCopy];
                profile[@"family"]=[key isEqual:@"different"]?@"other":@"test";
                two[key]=profile;
            }
            shared[@"profiles"]=two;
            shared[@"appearances"]=@{@"first":@{@"family":@"test",@"variants":@[@"test"]},
                                     @"second":@{@"family":@"other",@"variants":@[@"different"]}};
            HCheck([[NSJSONSerialization dataWithJSONObject:shared options:0 error:NULL] writeToURL:url atomically:YES]);
            SkeletalLocalPack *both=[[SkeletalLocalPack alloc]initWithURL:url];
            HCheck([both validateAppearance:@"first" family:@"test" requiredClips:@[]]);
            HCheck([both validateAppearance:@"second" family:@"other" requiredClips:@[]]);
            shared[@"rigs"]=manifest[@"rigs"];
            HCheck([[NSJSONSerialization dataWithJSONObject:shared options:0 error:NULL] writeToURL:url atomically:YES]);
            HCheck(![[SkeletalLocalPack alloc]initWithURL:url]);
            HCheck([[NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL] writeToURL:url atomically:YES]);
        }
        if (!loop.boolValue) {
            CheckMaterialSlots(pack,paletteRows);
            SkeletalLocalCharacter *a=[pack characterForAppearance:@"fixture" variant:0 identity:@"a" targetHeight:1.8];
            SkeletalLocalCharacter *b=[pack characterForAppearance:@"fixture" variant:0 identity:@"b" targetHeight:1.8];
            HCheck(a && b && a.node!=b.node && a.materials.firstObject!=b.materials.firstObject);
            CheckIndexPicking(a.node.geometry,mesh[@"elements"][0][@"triangles"]);
            SkeletalLocalCharacter *same=[pack characterForAppearance:@"fixture" variant:1 identity:@"c" targetHeight:1.8];
            SkeletalLocalCharacter *different=[pack characterForAppearance:@"fixture" variant:2 identity:@"d" targetHeight:1.8];
            SCNMaterial *aMat=a.materials.firstObject,*sameMat=same.materials.firstObject;
            HCheck(aMat!=sameMat && aMat.diffuse.contents==sameMat.diffuse.contents);
            HCheck(aMat.diffuse.contents!=different.materials.firstObject.diffuse.contents);
            HCheck(!aMat.doubleSided && sameMat.doubleSided && aMat.writesToDepthBuffer && !sameMat.writesToDepthBuffer);
            sameMat.diffuse.wrapT=SCNWrapModeRepeat;
            HCheck(aMat.diffuse.wrapT==SCNWrapModeClamp);
            SkeletalMotionRequest request={@"action",SkeletalMotionClockNormalized,0,YES,NO,1,0};
            HCheck([a applyRequest:request deltaTime:0]);
            CheckIndexPicking(a.node.geometry,mesh[@"elements"][0][@"triangles"]);
            HCheck(a.node.geometry.materials.firstObject==a.materials.firstObject);
            SkeletalLocalCharacter *shown=[pack characterForAppearance:@"fixture" variant:0 identity:@"same" targetHeight:1.8];
            SkeletalLocalCharacter *concealed=[pack characterForAppearance:@"fixture" variant:0 identity:@"same" targetHeight:1.8];
            HCheck(shown && concealed);
            SCNGeometry *retained=concealed.node.geometry;
            [concealed setVisible:NO];
            SkeletalMotionRequest gait={@"walk",SkeletalMotionClockDistance,0,YES,NO,0,.7f};
            for (NSUInteger i=0;i<30;i++) {
                HCheck([shown applyRequest:gait deltaTime:1./60] &&
                       [concealed applyRequest:gait deltaTime:1./60]);
                HCheck(concealed.node.hidden && concealed.node.geometry==retained &&
                       shown.footContacts==concealed.footContacts);
            }
            [concealed setVisible:YES];
            HCheck([shown applyRequest:gait deltaTime:1./60] &&
                   [concealed applyRequest:gait deltaTime:1./60]);
            HCheck(!concealed.node.hidden && concealed.node.geometry!=retained &&
                   [shown.animationReceipt isEqual:concealed.animationReceipt] &&
                   concealed.node.geometry.materials.firstObject==concealed.materials.firstObject);
            for (SCNGeometrySourceSemantic semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal]) {
                SCNGeometrySource *actual=[concealed.node.geometry geometrySourcesForSemantic:semantic].firstObject;
                SCNGeometrySource *expected=[shown.node.geometry geometrySourcesForSemantic:semantic].firstObject;
                HCheck(actual && expected && [actual.data isEqual:expected.data]);
            }
            // A station retirement freezes the logical timeline rather than
            // retaining a hidden model or resetting its active transition.
            SkeletalLocalCharacter *reference=nil,*retiring=nil;
            __weak SCNNode *oldNode=nil;
            __weak SCNGeometry *oldGeometry=nil;
            __weak SCNMaterial *oldMaterial=nil;
            SkeletalMotionRequest idle={@"idle",SkeletalMotionClockTime,0,YES,YES,0,0};
            @autoreleasepool {
                reference=[pack characterForAppearance:@"fixture" variant:0 identity:@"station" targetHeight:1.8];
                retiring=[pack characterForAppearance:@"fixture" variant:0 identity:@"station" targetHeight:1.8];
                HCheck(reference && retiring);
                for (SkeletalLocalCharacter *actor in @[reference,retiring]) {
                    HCheck([actor applyRequest:idle deltaTime:.03] && [actor applyRequest:gait deltaTime:.04]);
                }
                HCheck([reference.animationReceipt isEqual:retiring.animationReceipt]);
                oldNode=retiring.node;oldGeometry=retiring.node.geometry;oldMaterial=retiring.materials.firstObject;
                HCheck([retiring suspendPresentation] && !retiring.node && !retiring.materials && ![retiring suspendPresentation]);
                HCheck(![retiring applyRequest:idle deltaTime:.5]);
            }
            @autoreleasepool { [SCNTransaction flush]; [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]]; }
            HCheck(!oldNode&&!oldGeometry&&!oldMaterial);
            HCheck([retiring resumePresentation] && ![retiring resumePresentation] && [reference.animationReceipt isEqual:retiring.animationReceipt]);
            for (NSUInteger i=0;i<12;i++) {
                SkeletalMotionRequest action=i<3?gait:idle;
                HCheck([reference applyRequest:action deltaTime:1./60] && [retiring applyRequest:action deltaTime:1./60]);
                HCheck([reference.animationReceipt isEqual:retiring.animationReceipt]);
                for (SCNGeometrySourceSemantic semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal]) {
                    SCNGeometrySource *actual=[retiring.node.geometry geometrySourcesForSemantic:semantic].firstObject;
                    SCNGeometrySource *expected=[reference.node.geometry geometrySourcesForSemantic:semantic].firstObject;
                    HCheck(actual && expected && [actual.data isEqual:expected.data]);
                }
            }
        }
    }
    // Schema 3 references the exact authored source manifest/rig hash but
    // stores only compact animation bytes beside the unchanged model pins.
    NSURL *manifestURL=[folder URLByAppendingPathComponent:@"manifest.json"],*rigURL=[folder URLByAppendingPathComponent:@"rig.plist"];
    NSString *sourceManifest=Digest([NSData dataWithContentsOfURL:manifestURL]),*sourceRig=Digest([NSData dataWithContentsOfURL:rigURL]);
    NSMutableDictionary *compactClips=base.mutableCopy;compactClips[@"action"]=@{@"frames":keys,@"fps":@20,@"duration":@.05,@"loop":@NO};
    for(NSString *semantic in compactClips.allKeys){NSMutableDictionary *record=[compactClips[semantic] mutableCopy];[record removeObjectForKey:@"frames"];record[@"compactPoseBytes"]=CompactTestTranslation();record[@"authoredWorldSHA256"]=Digest(bind);compactClips[semantic]=record;}
    NSDictionary *compactDocument=@{@"privateLocalOnly":@YES,@"names":names,@"parents":parents,@"bindWorld":bind,@"animationCodec":@"offset-cpk1",@"sourceRigSHA256":sourceRig,@"clips":compactClips};
    NSMutableDictionary *compactRig=WritePacket(folder,@"rig.plist",compactDocument).mutableCopy;compactRig[@"family"]=@"test";compactRig[@"sourceRigSHA256"]=sourceRig;
    NSMutableDictionary *compactManifest=[@{@"schema":@3,@"privateLocalOnly":@YES,@"comparisonOnly":@NO,@"animationCodec":@"offset-cpk1",@"authoredSourceManifestSHA256":sourceManifest,@"rigs":@{@"test":compactRig},@"profiles":profiles,@"appearances":@{@"fixture":@{@"family":@"test",@"variants":@[@"test",@"same",@"different",@"palette"]}}} mutableCopy];
    HCheck([[NSJSONSerialization dataWithJSONObject:compactManifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);
    SkeletalLocalPack *compactPack=[[SkeletalLocalPack alloc]initWithURL:manifestURL];HCheck(compactPack&&[compactPack validateAppearance:@"fixture" family:@"test" requiredClips:@[@"action"]]);
    SkeletalLocalCharacter *compactActor=[compactPack characterForAppearance:@"fixture" variant:0 identity:@"compact-fixture" targetHeight:1.8];HCheck(compactActor);
    SkeletalMotionRequest compactAction={@"action",SkeletalMotionClockNormalized,0,YES,NO,1,0};HCheck([compactActor applyRequest:compactAction deltaTime:0]);
    // Same hash-pinned model records, compact only in a qualified schema-3 runtime.
    HCheck(compactPack.retainedSkinInfluenceBytes==profiles.count*(sizeof(starts)+3*16+28));
    CheckIndexPicking(compactActor.node.geometry,mesh[@"elements"][0][@"triangles"]);
    // The source comparison path remains exact even for a cooked clip pack.
    NSMutableDictionary *comparisonManifest=compactManifest.mutableCopy;
    comparisonManifest[@"comparisonOnly"]=@YES;
    HCheck([[NSJSONSerialization dataWithJSONObject:comparisonManifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);
    SkeletalLocalPack *referencePack=[[SkeletalLocalPack alloc]initWithURL:manifestURL];
    HCheck(referencePack.comparisonOnly && referencePack.retainedSkinInfluenceBytes==profiles.count*(sizeof(starts)+sizeof(rows)));
    SkeletalLocalCharacter *refActor=[referencePack characterForAppearance:@"fixture" variant:0 identity:@"compact-fixture" targetHeight:1.8];
    HCheck([refActor applyRequest:compactAction deltaTime:0]);
    for (NSString *sem in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal]) {
        NSData *p=[compactActor.node.geometry geometrySourcesForSemantic:sem].firstObject.data;
        NSData *r=[refActor.node.geometry geometrySourcesForSemantic:sem].firstObject.data;
        HCheck(p.length==r.length && p.length==9*sizeof(float));
        const float *a=p.bytes,*b=r.bytes;
        for(unsigned i=0;i<9;i++)HCheck(fabsf(a[i]-b[i])<0.000025f);
    }
    HCheck([[NSJSONSerialization dataWithJSONObject:compactManifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);
    // Re-pin invalid source packets so each failure is the loader's result,
    // not the checksum guard. 65,536 would silently become a valid 0 if
    // narrowed before range validation.
    const uint32_t high[]={0,1,65536},past[]={0,1,3},extra[]={0,1,2,2,1,0};
    for (NSData *bad in @[[NSData data],
                          [NSData dataWithBytes:high length:sizeof(high)],
                          [NSData dataWithBytes:past length:sizeof(past)],
                          [NSData dataWithBytes:extra length:sizeof(extra)],
                          [NSData dataWithBytes:high length:sizeof(high)-1]]) {
        NSMutableDictionary *broken=mesh.mutableCopy;
        broken[@"elements"]=@[@{@"triangles":bad}];
        NSMutableDictionary *descriptor=WritePacket(folder,@"bad.plist",broken).mutableCopy;
        descriptor[@"rig"]=@"test";descriptor[@"height"]=@1.8;
        NSMutableDictionary *rejected=profiles.mutableCopy;rejected[@"test"]=descriptor;
        NSMutableDictionary *invalid=compactManifest.mutableCopy;invalid[@"profiles"]=rejected;
        HCheck([[NSJSONSerialization dataWithJSONObject:invalid options:0 error:NULL] writeToURL:manifestURL atomically:YES]);
        HCheck(![[SkeletalLocalPack alloc]initWithURL:manifestURL]);
    }
    compactManifest[@"schema"]=@2;HCheck([[NSJSONSerialization dataWithJSONObject:compactManifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);HCheck(![[SkeletalLocalPack alloc]initWithURL:manifestURL]);
    compactManifest[@"schema"]=@3;[compactManifest removeObjectForKey:@"authoredSourceManifestSHA256"];HCheck([[NSJSONSerialization dataWithJSONObject:compactManifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);HCheck(![[SkeletalLocalPack alloc]initWithURL:manifestURL]);
    HCheck([NSFileManager.defaultManager removeItemAtURL:folder error:NULL]);
}

// Accumulate horizontal travel of a real shoe vertex over each uninterrupted
// planted interval. Test final skinned geometry, independently of IK targets.
static simd_float3 Vertex(SCNGeometrySource *source, NSUInteger index) {
    float point[3];
    memcpy(point, (const uint8_t *)source.data.bytes + source.dataOffset + source.dataStride*index, sizeof(point));
    return (simd_float3){point[0],point[1],point[2]};
}

static simd_double4x4 JointMatrix(NSData *pose, NSUInteger index) {
    simd_double4x4 joint;
    HCheck(index < pose.length / sizeof(joint));
    memcpy(&joint, (const uint8_t *)pose.bytes + index * sizeof(joint), sizeof(joint));
    return joint;
}

static void CheckPatrolGait(HCharacterVisualLibrary *library, NSString *role, float speed, NSUInteger head) {
    id<HCharacterVisual> actor = [library characterWithIdentity:role appearance:role clothVariant:0];
    HCheck(actor.node && [actor.animationReceipt[@"procedural"] boolValue]);
    HPerson *person = [[HPerson alloc] initWithID:role position:(simd_float2){35,70} yaw:0 appearance:@"player"];
    NSUInteger shoes[2] = {NSNotFound,NSNotFound};
    float drift[2] = {0}, worst = 0, penetration = 0;
    simd_float2 previous[2] = {0};
    unsigned lastMask = 0;
    int steps = 0, turns = 0;
    unsigned motionNodes = 0;
    NSData *idle = nil;
    for (int tick=0; tick<=126; ++tick) @autoreleasepool {
        person.speed = tick>=12 && tick<51 ? speed : 0;
        person.position += HForward(person.yaw)*(person.speed/30);
        if (tick>=78 && tick<93) person.yaw += (float)M_PI_2/15;
        HCharacterAction action = HCharacterActionForActor(person);
        HCheck([actor playAction:action identity:role player:YES deltaTime:1.f/30]);
        NSDictionary *receipt = actor.animationReceipt;
        HCheck([receipt[@"procedural"] boolValue] && ![receipt[@"transitioning"] boolValue]);
        const unsigned node = [receipt[@"motionNode"] unsignedIntValue];
        HCheck(node < LocomotionMotionCount);
        motionNodes |= 1u << node;
        const double blend = [receipt[@"motionWeight"] doubleValue], phase = [receipt[@"stepPhase"] doubleValue];
        HCheck(blend >= 0 && blend <= 1 && phase >= 0 && phase <= 1);
        if (tick<12 || tick==77 || tick==126) HCheck(node==LocomotionIdle);
        if (tick>=78 && tick<93) HCheck(node==LocomotionTurning);
        HCheck([receipt[@"semantic"] isEqual:person.speed ? @"walk" : @"idle"]);
        if (!tick) idle = receipt[@"worldPose"];
        if (tick==10) HCheck(![idle isEqual:receipt[@"worldPose"]]);
        if (tick==89 || tick==126) {
            // Read the evaluated head rotation, independently of controller weights.
            simd_double4x4 rest = JointMatrix(idle,head), now = JointMatrix(receipt[@"worldPose"],head);
            double lead = 0;
            for (int i=0; i<3; ++i) lead += now.columns[i].x * rest.columns[i].z;
            HCheck(tick==89 ? lead < -.18 : fabs(lead) < .001);
        }
        unsigned mask = [receipt[@"plantedMask"] unsignedIntValue];
        LocomotionBipedPose gait;
        simd_float3 landing;
        HCheck([actor readBipedPose:&gait landing:&landing] && !gait.slip);
        HCheck(LocomotionBipedSupportMask(&gait) && actor.node.simdPosition.y == 0);
        if (tick<12 || tick==77 || tick==126) HCheck(mask==3);
        if (tick<78) steps += actor.footContacts;
        else turns += actor.footContacts;
        penetration = fmaxf(penetration,-[receipt[@"supportY"] floatValue]);
        SCNGeometrySource *source = [actor.node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        HCheck(source && source.floatComponents && source.bytesPerComponent==sizeof(float));
        if (!tick) {
            float lowest[2] = {INFINITY,INFINITY};
            for (NSUInteger i=0; i<source.vectorCount; ++i) {
                simd_float3 v = Vertex(source,i);
                int foot = v.x < 0;
                if (v.y < lowest[foot]) { lowest[foot] = v.y; shoes[foot] = i; }
            }
            HCheck(fabsf(lowest[0])<.005f && fabsf(lowest[1])<.005f);
        }
        for (int foot=0; foot<2; ++foot) {
            if (!(mask & (1u<<foot))) continue;
            simd_float3 local = simd_act(actor.node.simdOrientation, Vertex(source,shoes[foot]));
            simd_float2 point = person.position + simd_act(simd_quaternion(-person.yaw,(simd_float3){0,1,0}),local).xz;
            if (lastMask & (1u<<foot)) drift[foot] += simd_distance(point,previous[foot]);
            else drift[foot] = 0;
            worst = fmaxf(worst,drift[foot]);
            previous[foot] = point;
        }
        lastMask = mask;
    }
    fprintf(stderr,"%s %.1f m/s: %d walk/stop and %d turn contacts, max drift %.2f mm, penetration %.2f mm\n",
            role.UTF8String,speed,steps,turns,1000*worst,1000*penetration);
    HCheck(steps>=3 && turns>=2 && worst<.005f && penetration<.005f);
    HCheck(motionNodes == (1u << LocomotionMotionCount)-1);
    person.speed = 4;
    HCheck([actor playAction:HCharacterActionForActor(person) identity:role player:YES deltaTime:.1f]);
    HCheck(![actor.animationReceipt[@"procedural"] boolValue]);
    person.speed = 0;
    HCheck([actor playAction:HCharacterActionForActor(person) identity:role player:YES deltaTime:.2f]);
    HCheck([actor.animationReceipt[@"procedural"] boolValue] && !actor.footContacts);
    HCheck([actor.animationReceipt[@"motionNode"] unsignedIntValue] == LocomotionIdle);
}

static double JointForward(NSData *pose, NSUInteger index) {
    return JointMatrix(pose,index).columns[3].z;
}

// Follow the same shoe vertices throughout a walk. A low vertex somewhere
// on the character cannot prove the arriving foot reached the floor.
static void CheckPatrolTransfer(HCharacterVisualLibrary *library, NSString *role, NSArray<NSString *> *names) {
    NSUInteger hips = [names indexOfObject:@"Hips"];
    NSUInteger left = [names indexOfObject:@"LeftHand"], right = [names indexOfObject:@"RightHand"];
    NSUInteger leftArm = [names indexOfObject:@"LeftArm"], rightArm = [names indexOfObject:@"RightArm"];
    id<HCharacterVisual> actor = [library characterWithIdentity:role appearance:role clothVariant:0];
    HPerson *person = [[HPerson alloc] initWithID:role position:0 yaw:0 appearance:@"player"];
    NSMutableData *sides = nil;
    float height[3] = {0}, knee[3][2] = {0};
    int landing = -1, trailing = -1, transfers = 0;
    float toe = 0, span = 0;
    for (int tick=0; tick<330; ++tick) @autoreleasepool {
        person.speed = tick>30 && tick<=270 ? 1.05f : 0;
        person.position += HForward(person.yaw)*(person.speed/60);
        HCheck([actor playAction:HCharacterActionForActor(person) identity:role player:YES deltaTime:1.f/60]);
        LocomotionBipedPose pose;
        simd_float3 target;
        HCheck([actor readBipedPose:&pose landing:&target] && !pose.slip);
        SCNGeometrySource *source = [actor.node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        if (!tick) {
            sides = [NSMutableData dataWithLength:source.vectorCount];
            uint8_t *side = sides.mutableBytes;
            for (NSUInteger i=0; i<source.vectorCount; ++i) {
                simd_float3 v = Vertex(source,i);
                // Split each shoe into rear and forefoot patches in the
                // neutral pose, before direction or foot pitch can change.
                if (v.y<.13f) side[i] = 1 + 2*(v.x<0) + (v.z>.04f);
            }
        }
        if (actor.footContacts) {
            simd_float3 low[2][2];
            for (int i=0; i<2; ++i) low[i][0].y = low[i][1].y = INFINITY;
            const uint8_t *side = sides.bytes;
            HCheck(source.vectorCount==sides.length);
            for (NSUInteger i=0; i<source.vectorCount; ++i) {
                if (!side[i]) continue;
                unsigned patch = side[i]-1;
                simd_float3 v = Vertex(source,i);
                if (v.y < low[patch/2][patch%2].y) low[patch/2][patch%2] = v;
            }
            for (int i=0; i<2; ++i) HCheck(fabsf(fminf(low[i][0].y,low[i][1].y))<.001f);
            if (tick>=90 && tick<=270) {
                landing = tick;
                trailing = pose.soles[0].pivot == LocomotionToePivot ? 0 : 1;
                const int lead = 1-trailing;
                HCheck(pose.soles[trailing].pivot==LocomotionToePivot && pose.soles[lead].pivot==LocomotionHeelPivot);
                HCheck(low[trailing][0].y>.012f && low[lead][1].y>.015f);
                HCheck(fabsf(low[trailing][1].y)<.001f && fabsf(low[lead][0].y)<.001f);
                // Check the visible pelvis between the two skinned contacts,
                // independent of the solver's own estimate of balance.
                NSData *joints = actor.animationReceipt[@"worldPose"];
                toe = low[trailing][1].z;
                span = low[lead][0].z - toe;
                const float fraction = (JointForward(joints,hips)-toe)/span;
                HCheck(span > .23f && fraction > .20f && fraction < .50f);
                double sign = trailing == 0 ? 1 : -1;
                HCheck(sign * (JointForward(joints,left) - JointForward(joints,right)) > .25);
                HCheck(sign * (JointForward(joints,leftArm) - JointForward(joints,rightArm)) > .015);
            }
        }
        // Three 60 Hz intervals span 50 ms. Catch a second extension
        // immediately after landing, even if neither shoe slid.
        int slot = tick%3;
        if (tick>=3) HCheck(fabsf(pose.pelvisOffset.y-height[slot]) < .020f);
        height[slot] = pose.pelvisOffset.y;
        for (int i=0; i<2; ++i) {
            LocomotionLegPose leg = pose.legs[i];
            float flex = acosf(fminf(1,simd_dot(simd_normalize(leg.knee-leg.hip),simd_normalize(leg.foot-leg.knee))));
            if (tick>=3) HCheck(fabsf(flex-knee[slot][i]) < .45f);
            if (tick==landing && i!=trailing) HCheck(flex < .40f);
            knee[slot][i] = flex;
        }
        if (landing>=0 && tick==landing+3) {
            HCheck(LocomotionBipedSupportMask(&pose)==3 && pose.soles[trailing].forward.y < -.02f);
            float travel = 3 * person.speed / 60;
            float fraction = (JointForward(actor.animationReceipt[@"worldPose"],hips) + travel - toe)/span;
            HCheck(fraction>.40f && fraction<.60f);
            ++transfers;
        }
    }
    HCheck(transfers>=4);
}

static void CheckPatrolDirect(HCharacterVisualLibrary *library) {
    // Capture one mid-step CPU sample before the same profile migrates to Metal.
    SCNGeometrySource *positions;
    NSData *pose;
    for (int direct=0; direct<=1; ++direct) {
        if (direct) HCheck([library prepareForCommandQueue:[MTLCreateSystemDefaultDevice() newCommandQueue]]);
        id<HCharacterVisual> actor = direct ?
            [library directCharacterWithIdentity:@"player" appearance:@"player" clothVariant:0 presented:YES] :
            [library characterWithIdentity:@"player" appearance:@"player" clothVariant:0];
        HPerson *person = [[HPerson alloc] initWithID:@"player" position:0 yaw:0 appearance:@"player"];
        person.speed = 1.4f;
        for (int i=0; i<10; ++i) {
            person.position += HForward(person.yaw)*(person.speed/60);
            HCheck([actor playAction:HCharacterActionForActor(person) identity:@"player" player:YES deltaTime:1.f/60]);
        }
        NSDictionary *receipt = actor.animationReceipt;
        HCheck([receipt[@"procedural"] boolValue] && [receipt[@"plantedMask"] intValue]!=3);
        if (!direct) {
            positions = [actor.node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
            pose = receipt[@"worldPose"];
        } else {
            [library waitForSkinning];
            SkeletalLocalDirectDrawData *data = actor.directDrawData;
            HCheck([pose isEqual:data.worldPose] && data.placementY==0 && positions.vectorCount==data.vertexCount);
            const float *vertices = data.vertexBuffer.contents;
            for (NSUInteger i=0; i<data.vertexCount; ++i) {
                simd_float3 gpu = {vertices[6*i],vertices[6*i+1],vertices[6*i+2]};
                HCheck(simd_distance(gpu,Vertex(positions,i))<.00002f);
            }
        }
    }
}

void HCheckCharacterAnimation(void) {
    HCheckCharacterAnimationCore();

    NSError *error = nil;
    HCharacterVisualLibrary *library = [[HCharacterVisualLibrary alloc] initWithError:&error];
    NSCAssert(library && !error, @"Cannot load the installed Harbor cast. %@", error.localizedDescription);
    // The next checks read the generated gait, which needs no private takes.
    library.groundClipsEnabled = NO;
    SkeletalLocalPack *rigs = [[SkeletalLocalPack alloc] initWithURL:HCharacterPackURL()
                                                   manifestSHA256:HCharacterRoster.shared.manifestSHA256];
    for (NSString *role in @[@"patrol-male", @"patrol-female"]) {
        SkeletalLocalCharacter *rig = [rigs characterForAppearance:role variant:0 identity:role presented:NO];
        CheckPatrolTransfer(library, role, rig.posedJointNames);
        const NSUInteger head = [rig.posedJointNames indexOfObject:@"Head"];
        CheckPatrolGait(library, role, 1.4f, head);
        CheckPatrolGait(library, role, 2.4f, head);
    }
    id<HCharacterVisual> player = [library characterWithIdentity:@"animation-player" appearance:@"player" clothVariant:0];
    HCheck(player && player.node && player.presentationHeight > 0);
    HCheck([player verticalMotionDuration:@"jump"] > 0);
    HCheck([player suspendPresentation]);
    HCheck([player resumePresentation]);
    NSString *expectedPatrol = HCharacterRoster.shared.roles[[@"patrol-" stringByAppendingString:HAppearanceFamily(@"player")]].variants.firstObject;
    HCheck([player.animationReceipt[@"model"] isEqual:expectedPatrol]);
    // A cold walker spends the same elapsed time offscreen as its visible twin.
    id<HCharacterVisual> near = [library characterWithIdentity:@"walker" appearance:@"street" clothVariant:0];
    id<HCharacterVisual> far = [library characterWithIdentity:@"walker" appearance:@"street" clothVariant:0 presented:NO];
    HCheck(near.node && far && !far.node && !far.materialInstances);
    HCharacterAction step = {HCharacterActionWalk,HCharacterClockDistance,HCharacterAnchorGround,0,1.3f,NSNotFound};
    for (int n=0; n<18; ++n) {
        HCheck([near playAction:step identity:@"walker" player:NO deltaTime:1./30]);
        HCheck([far playAction:step identity:@"walker" player:NO deltaTime:1./30]);
    }
    HCheck(!far.node && [far resumePresentation]);
    [far setVisible:YES];
    for (id<HCharacterVisual> walker in @[near,far])
        HCheck([walker playAction:step identity:@"walker" player:NO deltaTime:1./30]);
    HCheck([near.animationReceipt[@"worldPose"] isEqual:far.animationReceipt[@"worldPose"]]);
    HCheck([near.animationReceipt[@"phase"] isEqual:far.animationReceipt[@"phase"]]);
    CheckPatrolDirect(library);
    puts("PASS: procedural patrol CPU/Metal poses, jump, suspension and offscreen walker pose and phase.");
}

void HCheckCharacterAnimationCore(void) {
    HCheck(HCharacterRoster.shared);
    CheckCompactTracks();
    // Sequential IDs must span the idle cycle and replay deterministically.
    NSMutableIndexSet *bins = [NSMutableIndexSet indexSet];
    for (NSInteger i = 500; i < 600; ++i) {
        NSString *key = [NSString stringWithFormat:@"resident-%ld", (long)i];
        SkeletalMotionTimeline *first = [[SkeletalMotionTimeline alloc] initWithIdentity:key scale:1];
        SkeletalMotionTimeline *second = [[SkeletalMotionTimeline alloc] initWithIdentity:key scale:1];
        HCheck(first && second && first.sourcePhase == second.sourcePhase);
        HCheck(first.sourcePhase >= 0 && first.sourcePhase < 1);
        [bins addIndex:(NSUInteger)(first.sourcePhase * 16)];
    }
    HCheck(bins.count >= 14);

    NSArray *names=@[@"root",@"elbow",@"wrist"],*parents=@[@-1,@0,@1];
    NSData *bind=Pose(0,0),*end=Pose(M_PI_2,.3);
    SkeletalOffsetRig *rig=[[SkeletalOffsetRig alloc]initWithNames:names parents:parents bindWorld:bind];
    HCheck(rig && [rig validWorldPose:end]);
    HCheck(![[SkeletalOffsetRig alloc]initWithNames:names parents:@[@-1,@2,@1] bindWorld:bind]);
    HCheck(![[SkeletalOffsetRig alloc]initWithNames:@[@"root",@"root",@"wrist"] parents:parents bindWorld:bind]);
    NSData *mid=[rig interpolate:bind toward:end fraction:.5];
    simd_double3 a=Bone(mid,0).columns[3].xyz,b=Bone(mid,1).columns[3].xyz,c=Bone(mid,2).columns[3].xyz;
    HCheck(fabs(simd_distance(a,b)-1)<1e-10 && fabs(simd_distance(b,c)-.5)<1e-10);
    HCheck(fabs(a.x-.15)<1e-10 && fabs(c.y-1.5/sqrt(2))<1e-10);
    HCheck([rig interpolate:bind toward:end fraction:0]==bind);
    HCheck([rig interpolate:bind toward:end fraction:1]==end);
    HCheck(![rig interpolate:bind toward:end fraction:-.1]);

    SkeletalOffsetClip *idle=[[SkeletalOffsetClip alloc]initWithSemantic:@"idle" rig:rig record:Loop(@[bind,end],0,0,@[])];
    SkeletalOffsetClip *walk=[[SkeletalOffsetClip alloc]initWithSemantic:@"walk" rig:rig record:Loop(@[bind,end],1,.25,@[@.25,@.75])];
    SkeletalOffsetClip *run=[[SkeletalOffsetClip alloc]initWithSemantic:@"run" rig:rig record:Loop(@[end,bind],2,.5,@[@0,@.5])];
    SkeletalOffsetClip *jump=[[SkeletalOffsetClip alloc]initWithSemantic:@"jump" rig:rig record:@{
        @"frames":@[bind,end],@"fps":@20,@"duration":@.05,@"loop":@NO}];
    HCheck(idle&&walk&&run&&jump);
    HCheck([[walk samplePhase:.5] isEqual:end] && [[walk samplePhase:1] isEqual:bind]);
    HCheck([[jump samplePhase:1] isEqual:end]);
    // The final sample may differ from the first. Keep its outgoing interval
    // intact, then wrap to exactly the first key at phase one.
    NSMutableDictionary *cycle = [Loop(@[bind,mid,end],0,0,@[]) mutableCopy];
    cycle[@"includesLoopEnd"]=@YES;
    cycle[@"duration"]=@.1;
    SkeletalOffsetClip *authored=[[SkeletalOffsetClip alloc]initWithSemantic:@"idle" rig:rig record:cycle];
    HCheck(authored && authored.sampleIntervals==2 && walk.sampleIntervals==2);
    HCheck([[authored samplePhase:.5] isEqual:mid] && [[authored samplePhase:1] isEqual:bind]);
    HCheck(fabs(Bone([authored samplePhase:.75],0).columns[3].x-.225)<1e-10);
    cycle[@"loop"]=@NO;
    HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"invalid" rig:rig record:cycle]);
    HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"invalid" rig:rig record:Loop(@[bind,end],1,0,@[@-.1,@.5])]);
    NSMutableDictionary *wrong=[Loop(@[bind,end],0,0,@[]) mutableCopy];wrong[@"duration"]=@99;
    HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"invalid" rig:rig record:wrong]);
    SkeletalMotionTiming walkTiming={1,1,.25,1,YES},runTiming={.5,2,.5,1,YES},idleTiming={3,0,0,1,YES};
    SkeletalMotionTimeline *x=[[SkeletalMotionTimeline alloc]initWithIdentity:@"same-stable-id" scale:1];
    SkeletalMotionTimeline *y=[[SkeletalMotionTimeline alloc]initWithIdentity:@"same-stable-id" scale:1];
    SkeletalMotionRequest stand=Action(HCharacterActionIdle,HCharacterClockTime,0,0);
    SkeletalMotionRequest stroll=Action(HCharacterActionWalk,HCharacterClockDistance,1.5,0);
    HCheck([x advance:stand timing:idleTiming contactPhases:@[] deltaTime:.7]);
    HCheck([y advance:stand timing:idleTiming contactPhases:@[] deltaTime:.3]);
    HCheck([y advance:stand timing:idleTiming contactPhases:@[] deltaTime:.4]);
    HCheck(fabs(x.sourcePhase-y.sourcePhase)<1e-12);
    NSInteger contacts=0;
    for(int i=0;i<60;i++) {
        HCheck([x advance:stroll timing:walkTiming contactPhases:@[@.25,@.75] deltaTime:1./60]);
        contacts+=x.footContacts;
    }
    HCheck([y advance:stroll timing:walkTiming contactPhases:@[@.25,@.75] deltaTime:1]);
    HCheck(fabs(x.stridePhase-y.stridePhase)<1e-12 && contacts==y.footContacts && contacts==3);
    double phase=x.stridePhase;
    HCheck([x advance:Action(HCharacterActionRun,HCharacterClockDistance,4,0)
                   timing:runTiming contactPhases:@[@0,@.5] deltaTime:0]);
    HCheck(x.stridePhase==phase && fabs(x.sourcePhase-([x phaseForTiming:runTiming]))<1e-12);
    HCheck(fabs([x phaseForTiming:walkTiming]-y.sourcePhase)<1e-12);

    // Real route admission can request idle for one physics tick before
    // continuing the same footfall. A stopped root owns zero distance.
    SkeletalMotionTimeline *pulse=[[SkeletalMotionTimeline alloc]initWithIdentity:@"pulse" scale:1];
    HCheck([pulse advance:stroll timing:walkTiming contactPhases:@[@.25,@.75] deltaTime:.2]);
    double startStride=pulse.stridePhase;
    for (NSUInteger i=0;i<20;i++) {
        double dt=1./60; SkeletalMotionRequest held=[pulse resolveRequest:stand deltaTime:&dt];
        HCheck([held.semantic isEqual:@"walk"] && held.speed==0 && fabs(dt-1./60)<1e-12);
        double before=pulse.stridePhase;
        HCheck([pulse advance:held timing:walkTiming contactPhases:@[@.25,@.75] deltaTime:dt]);
        HCheck(pulse.stridePhase==before && !pulse.footContacts);
        dt=8./60; SkeletalMotionRequest moving=[pulse resolveRequest:stroll deltaTime:&dt];
        HCheck([pulse advance:moving timing:walkTiming contactPhases:@[@.25,@.75] deltaTime:dt]);
    }
    HCheck(fabs(pulse.stridePhase-startStride-20*1.5*8./60)<1e-11);
    // A long real stand consumes only time after the same fade window, even
    // when the publication combines several physics frames.
    double dt=.18; SkeletalMotionRequest stopped=[pulse resolveRequest:stand deltaTime:&dt];
    HCheck([stopped.semantic isEqual:@"idle"] && fabs(dt-.04)<1e-12);
    HCheck([pulse advance:stopped timing:idleTiming contactPhases:@[] deltaTime:dt]);
    double preserved=pulse.stridePhase;
    dt=.01; SkeletalMotionRequest resumed=[pulse resolveRequest:stroll deltaTime:&dt];
    HCheck([pulse advance:resumed timing:walkTiming contactPhases:@[@.25,@.75] deltaTime:dt]);
    HCheck(fabs(pulse.stridePhase-preserved-.015)<1e-12);
    HCheck([pulse advance:stand timing:idleTiming contactPhases:@[] deltaTime:.3]);
    HCheck([pulse advance:stroll timing:walkTiming contactPhases:@[@.25,@.75] deltaTime:0]);
    HCheck(pulse.stridePhase==0); // after a genuine stand, measured stance

    SkeletalOffsetPlayback *animation=[[SkeletalOffsetPlayback alloc]initWithRig:rig clips:@{
        @"idle":idle,@"walk":walk,@"run":run,@"jump":jump} identity:@"test" scale:1];
    HCheck(animation && [animation applyRequest:stand deltaTime:.1]);
    HCheck([animation applyRequest:stroll deltaTime:.07] && animation.transitioning && fabs(animation.blendFraction-.5)<1e-12);
    HCheck([animation applyRequest:Action(HCharacterActionRun,HCharacterClockDistance,3,0) deltaTime:.07] &&
           animation.transitioning && fabs(animation.blendFraction-.5)<1e-12);
    HCheck([animation applyRequest:Action(HCharacterActionRun,HCharacterClockDistance,3,0) deltaTime:.14] && !animation.transitioning);
    HCheck([animation applyRequest:Action(HCharacterActionJump,HCharacterClockNormalized,0,1) deltaTime:0]);
    HCheck([[animation worldPose] isEqual:end] && !animation.transitioning);
    NSData *last=animation.worldPose;
    HCheck(![animation applyRequest:Action(HCharacterActionPunch,HCharacterClockNormalized,0,.5) deltaTime:0]);
    HCheck(animation.worldPose==last);

    // Ground transitions are explicitly authored metadata, bounded before
    // the actual event. A subsequent source action with no such metadata is
    // still exact, and special/door frames never blend across anchors.
    SkeletalOffsetClip *groundJump=[[SkeletalOffsetClip alloc]initWithSemantic:@"jump" rig:rig record:@{
        @"frames":@[end,bind],@"fps":@20,@"duration":@.05,@"loop":@NO,
        @"groundBlendInEnd":@.16,@"groundBlendOutSeconds":@.10}];
    HCheck(groundJump);
    HCheck(![[SkeletalOffsetClip alloc]initWithSemantic:@"bad" rig:rig record:@{
        @"frames":@[end,bind],@"fps":@20,@"duration":@.10,@"loop":@YES,
        @"groundBlendInEnd":@.16,@"groundBlendOutSeconds":@.10}]);
    SkeletalOffsetPlayback *ground=[[SkeletalOffsetPlayback alloc]initWithRig:rig clips:@{
        @"idle":idle,@"walk":walk,@"run":run,@"jump":groundJump} identity:@"ground-test" scale:1];
    HCheck([ground applyRequest:stand deltaTime:.2]);
    HCheck([ground applyRequest:Action(HCharacterActionJump,HCharacterClockNormalized,0,.08) deltaTime:.02]);
    HCheck(ground.transitioning && fabs(ground.blendFraction-.5)<1e-6);
    HCheck([ground applyRequest:Action(HCharacterActionJump,HCharacterClockNormalized,0,.2) deltaTime:.02]);
    HCheck(!ground.transitioning && [ground.worldPose isEqual:[groundJump samplePhase:.2f]]);
    HCheck([ground applyRequest:Action(HCharacterActionJump,HCharacterClockNormalized,0,1) deltaTime:.2]);
    HCheck([ground applyRequest:stand deltaTime:.05] && ground.transitioning && fabs(ground.blendFraction-.5)<1e-12);
    HCheck([ground applyRequest:stand deltaTime:.05] && !ground.transitioning);

    // The hidden actor must carry the same timeline and physical event
    // state, but need not materialize an undisplayed, unblended raw pose.
    // Avoid reading deferred worldPose during long hidden runs; compare
    // interrupted fades, reveals and explicitly requested receipts exactly.
    SkeletalOffsetClip *seat=[[SkeletalOffsetClip alloc]initWithSemantic:@"seat" rig:rig record:@{
        @"frames":@[end,bind],@"fps":@20,@"duration":@.05,@"loop":@NO}];
    NSDictionary *complete=@{@"idle":idle,@"walk":walk,@"run":run,@"jump":groundJump,@"seat":seat};
    SkeletalOffsetPlayback *eager=[[SkeletalOffsetPlayback alloc]initWithRig:rig clips:complete identity:@"deferred" scale:1];
    SkeletalOffsetPlayback *deferred=[[SkeletalOffsetPlayback alloc]initWithRig:rig clips:complete identity:@"deferred" scale:1];
    HCheck(eager && deferred && [eager.worldPose isEqual:deferred.worldPose]);
    SkeletalMotionRequest sprint=Action(HCharacterActionRun,HCharacterClockDistance,3.8,0);
    for (NSUInteger i=0;i<240;i++) {
        SkeletalMotionRequest request=stand;
        if ((i>=21 && i<82) || i>=170) request=(i%19==0)?stand:stroll;
        if (i>=73 && i<82) request=sprint; // interrupt a distance fade
        if (i>=100 && i<127) request=Action(HCharacterActionJump,HCharacterClockNormalized,0,(float)(i-100)/26);
        if (i>=145 && i<154) request=(SkeletalMotionRequest){@"seat",SkeletalMotionClockNormalized,1,NO,NO,(float)(i-145)/8,0};
        if (i>=154 && i<162) request=(SkeletalMotionRequest){@"seat",SkeletalMotionClockHold,1,NO,NO,1,0};
        BOOL reveal=(i>=86 && i<92) || (i>=165 && i<169) || i>=235;
        double step=i%17==0?0:1./60;
        HCheck([eager applyRequest:request deltaTime:step] &&
               [deferred applyRequest:request deltaTime:step evaluatePose:reveal]);
        HCheck([eager.semantic isEqual:deferred.semantic] &&
               ((eager.outgoingSemantic==deferred.outgoingSemantic)||
                 [eager.outgoingSemantic isEqual:deferred.outgoingSemantic]) &&
               eager.sourcePhase==deferred.sourcePhase &&
               eager.outgoingPhase==deferred.outgoingPhase &&
               eager.blendFraction==deferred.blendFraction &&
               eager.transitioning==deferred.transitioning &&
               eager.footContacts==deferred.footContacts);
        if (reveal || i==39 || i==110 || i==158 || i==200)
            HCheck([eager.worldPose isEqual:deferred.worldPose]);
    }
    HCheck([eager.worldPose isEqual:deferred.worldPose]);

    // Nonidentical source offsets on two different joints cannot be
    // collapsed to one conventional bind-space vertex.
    typedef struct {uint32_t bone;float weight,x,y,z,nx,ny,nz;} W;
    W weights[]={{0,.25,0,2,0,1,0,0},{1,.75,1,0,0,1,0,0}};
    uint32_t offsets[]={0,2};
    simd_double4x4 basis=matrix_identity_double4x4;basis.columns[0].x=2;basis.columns[1].y=2;basis.columns[2].z=2;basis.columns[3].z=.4;
    NSData *rows=[NSData dataWithBytes:weights length:sizeof(weights)];
    NSData *starts=[NSData dataWithBytes:offsets length:sizeof(offsets)],*transform=[NSData dataWithBytes:&basis length:sizeof(basis)];
    SkeletalOffsetSkin *skin=[[SkeletalOffsetSkin alloc]initWithRig:rig starts:starts records:rows basis:transform vertexCount:1];
    HCheck(skin);NSData *p=nil,*n=nil;HCheck([skin evaluate:end positions:&p normals:&n]);
    const float *position=p.bytes,*normal=n.bytes;
    simd_double4 expected=.25*simd_mul(Bone(end,0),(simd_double4){0,2,0,1})+.75*simd_mul(Bone(end,1),(simd_double4){1,0,0,1});
    expected=simd_mul(basis,expected);
    HCheck(simd_distance((simd_double3){position[0],position[1],position[2]},expected.xyz)<1e-6);
    HCheck(fabs(normal[0])<1e-6 && fabs(normal[1]-1)<1e-6 && fabs(normal[2])<1e-6);
    weights[1].bone=9;HCheck(![[SkeletalOffsetSkin alloc]initWithRig:rig starts:starts
        records:[NSData dataWithBytes:weights length:sizeof(weights)] basis:transform vertexCount:1]);
    // Two influence rows and two decode frames would grow this skin. The
    // compact request retains exact source, including the authored positions.
    weights[1].bone=1;
    SkeletalOffsetSkin *small=[[SkeletalOffsetSkin alloc]initCompactWithRig:rig starts:starts
        records:rows basis:transform vertexCount:1];
    HCheck(small && small.retainedInfluenceBytes==rows.length+starts.length);
    // Precision refusals must not reject a valid source. One exaggerated
    // joint-local range or one nearly-zero vector must stay exact.
    simd_double4x4 ident=matrix_identity_double4x4;
    NSData *oneBind=[NSData dataWithBytes:&ident length:sizeof(ident)];
    SkeletalOffsetRig *one=[[SkeletalOffsetRig alloc]initWithNames:@[@"root"] parents:@[@-1] bindWorld:oneBind];
    uint32_t linear[]={0,1,2,3};NSData *line=[NSData dataWithBytes:linear length:sizeof(linear)];
    W edge[]={{0,1,0,0,0,0,1,0},{0,1,.5,0,0,0,1,0},{0,1,1,0,0,0,1,0}};
    for (unsigned mode=0;mode<3;mode++) {
        edge[2].x=mode==1?2048:1; edge[1].ny=mode==2?0.00001f:1;
        NSData *bytes=[NSData dataWithBytes:edge length:sizeof(edge)];
        SkeletalOffsetSkin *candidate=[[SkeletalOffsetSkin alloc]initCompactWithRig:one starts:line
            records:bytes basis:oneBind vertexCount:3];
        HCheck(candidate && candidate.retainedInfluenceBytes==line.length+(mode?bytes.length:3*16+28));
        NSData *pos=nil,*norm=nil;HCheck([candidate evaluate:oneBind positions:&pos normals:&norm]);
        if (mode) {
            SkeletalOffsetSkin *reference=[[SkeletalOffsetSkin alloc]initWithRig:one starts:line
                 records:bytes basis:oneBind vertexCount:3];
            NSData *rp=nil,*rn=nil;HCheck([reference evaluate:oneBind positions:&rp normals:&rn]);
            HCheck([rp isEqual:pos] && [rn isEqual:norm]);
        }
    }
    CheckLocalPack();
    puts("PASS: common deterministic simulation clock, 60-way dt partition, stance-aligned transitions, transient root stop phase continuity, bounded ground-event blends, exact deferred hidden pose/reveal/anchor transitions, exact authored key/finite endpoint, hierarchical rotation and distinct per-influence source offsets.");
}
