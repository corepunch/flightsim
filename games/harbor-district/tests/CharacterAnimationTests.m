#import "Checks.h"
#import "../cgame/HCharacterAnimation.h"
#import "SkeletalLocalCharacterPack.h"
#import <CommonCrypto/CommonDigest.h>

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

static void CheckInterleavedSkin(void) {
    // Distinct per-influence offsets on eight source bones, multiple vertex
    // strides and independent normal directions. A four-weight/shared-bind
    // conversion must not accidentally pass this exact layout oracle.
    NSMutableArray *names=[NSMutableArray array],*parents=[NSMutableArray array];
    simd_double4x4 bind[8],pose[8],next[8];
    for (NSUInteger i=0;i<8;i++) {
        [names addObject:[NSString stringWithFormat:@"joint%lu",(unsigned long)i]];
        [parents addObject:i?@0:@-1];bind[i]=matrix_identity_double4x4;
        pose[i]=simd_matrix4x4(simd_quaternion(.071*i,simd_normalize((simd_double3){1,2,3})));
        pose[i].columns[3]=(simd_double4){.13*i,-.041*i,.03*i,1};
        next[i]=simd_matrix4x4(simd_quaternion(-.097*i,simd_normalize((simd_double3){3,1,2})));
        next[i].columns[3]=(simd_double4){-.011*i,.19*i,.23*i,1};
    }
    SkeletalOffsetRig *rig=[[SkeletalOffsetRig alloc]initWithNames:names parents:parents
                                            bindWorld:[NSData dataWithBytes:bind length:sizeof(bind)]];
    HCheck(rig);
    typedef struct {uint32_t bone;float weight,x,y,z,nx,ny,nz;} W;
    W rows[14];NSUInteger j=0;
    for (NSUInteger i=0;i<8;i++)rows[j++]=(W){(uint32_t)i,.125f,.2f*i,.11f*i,-.037f*i,.04f*i,.21f,1};
    for (NSUInteger i=0;i<5;i++)rows[j++]=(W){(uint32_t)i,i<4?.125f:.5f,-.2f*i,.31f,-.01f*i,.17f,.07f*i,1};
    rows[j++]=(W){7,1,.4f,.3f,.2f,0,1,0};HCheck(j==14);
    uint32_t offsets[]={0,8,13,14};
    simd_double4x4 basis=matrix_identity_double4x4;basis.columns[0].x=.0254;basis.columns[1].y=.0254;basis.columns[2].z=.0254;basis.columns[3].z=.4;
    SkeletalOffsetSkin *skin=[[SkeletalOffsetSkin alloc]initWithRig:rig
        starts:[NSData dataWithBytes:offsets length:sizeof(offsets)] records:[NSData dataWithBytes:rows length:sizeof(rows)]
        basis:[NSData dataWithBytes:&basis length:sizeof(basis)] vertexCount:3];
    HCheck(skin);NSData *firstPose=[NSData dataWithBytes:pose length:sizeof(pose)],*secondPose=[NSData dataWithBytes:next length:sizeof(next)];
    NSData *first=[skin interleavedVertices:firstPose];HCheck(first.length==3*sizeof(SkeletalSkinnedVertex)&&![first isKindOfClass:NSMutableData.class]);
    NSString *preserved=Digest(first);
    for (NSData *sample in @[firstPose,secondPose]) {
        NSData *p=nil,*n=nil;HCheck([skin evaluate:sample positions:&p normals:&n]);
        NSData *data=[skin interleavedVertices:sample];HCheck(data.length==3*sizeof(SkeletalSkinnedVertex));
        for (NSUInteger v=0;v<3;v++) {
            SkeletalSkinnedVertex vertex;memcpy(&vertex,(const uint8_t *)data.bytes+v*sizeof(vertex),sizeof(vertex));
            HCheck(!memcmp(vertex.position,(const float *)p.bytes+3*v,sizeof(vertex.position))&&
                   !memcmp(vertex.normal,(const float *)n.bytes+3*v,sizeof(vertex.normal)));
        }
    }
    HCheck([Digest(first) isEqual:preserved]&&![skin interleavedVertices:[NSData data]]);
    next[7].columns[0].x=0;next[7].columns[0].y=0;next[7].columns[0].z=0;
    HCheck(![skin interleavedVertices:[NSData dataWithBytes:next length:sizeof(next)]]);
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
    const W rows[]={{0,1,0,0,0,0,0,1},{0,1,1,0,0,0,0,1},{0,1,0,1,0,0,0,1}};
    const uint32_t starts[]={0,1,2,3},triangles[]={0,1,2};
    const float uv[]={0,0,1,0,0,1};
    NSData *green=Pixel(255),*black=Pixel(0);
    NSDictionary *mesh=@{@"privateLocalOnly":@YES,@"names":names,@"parents":parents,
        @"bindWorldSHA256":Digest(bind),@"vertexCount":@3,@"triangleCount":@1,
        @"starts":[NSData dataWithBytes:starts length:sizeof(starts)],
        @"records":[NSData dataWithBytes:rows length:sizeof(rows)],@"rawToScene":bind,
        @"uv":[NSData dataWithBytes:uv length:sizeof(uv)],
        @"elements":@[@{@"triangles":[NSData dataWithBytes:triangles length:sizeof(triangles)],@"imageBytes":green}]};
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
    for (NSNumber *loop in @[@YES,@NO]) {
        NSMutableDictionary *clips=base.mutableCopy;
        clips[@"action"]=@{@"frames":keys,@"fps":@20,@"duration":loop.boolValue?@.1:@.05,@"loop":loop};
        NSMutableDictionary *rig=WritePacket(folder,@"rig.plist",@{@"privateLocalOnly":@YES,
            @"names":names,@"parents":parents,@"bindWorld":bind,@"clips":clips}).mutableCopy;
        rig[@"family"]=@"test";
        NSDictionary *manifest=@{@"schema":@2,@"privateLocalOnly":@YES,@"comparisonOnly":@NO,
            @"rigs":@{@"test":rig},@"profiles":profiles,
            @"appearances":@{@"fixture":@{@"family":@"test",@"variants":@[@"test",@"same",@"different"]}}};
        NSURL *url=[folder URLByAppendingPathComponent:@"manifest.json"];
        HCheck([[NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL] writeToURL:url atomically:YES]);
        SkeletalLocalPack *pack=[[SkeletalLocalPack alloc]initWithURL:url];
        HCheck(pack && [pack validateAppearance:@"fixture" family:@"test" requiredClips:@[]]);
        HCheck([pack validateAppearance:@"fixture" family:@"test" requiredClips:@[@"action"]]==!loop.boolValue);
        HCheck(![pack validateAppearance:@"fixture" family:@"wrong" requiredClips:@[]]);
        if (!loop.boolValue) {
            SkeletalLocalCharacter *a=[pack characterForAppearance:@"fixture" variant:0 identity:@"a" targetHeight:1.8];
            SkeletalLocalCharacter *b=[pack characterForAppearance:@"fixture" variant:0 identity:@"b" targetHeight:1.8];
            HCheck(a && b && a.node!=b.node && a.materials.firstObject!=b.materials.firstObject);
            SkeletalLocalCharacter *same=[pack characterForAppearance:@"fixture" variant:1 identity:@"c" targetHeight:1.8];
            SkeletalLocalCharacter *different=[pack characterForAppearance:@"fixture" variant:2 identity:@"d" targetHeight:1.8];
            SCNMaterial *aMat=a.materials.firstObject,*sameMat=same.materials.firstObject;
            HCheck(aMat!=sameMat && aMat.diffuse.contents==sameMat.diffuse.contents);
            HCheck(aMat.diffuse.contents!=different.materials.firstObject.diffuse.contents);
            HCheck(!aMat.doubleSided && sameMat.doubleSided && aMat.writesToDepthBuffer && !sameMat.writesToDepthBuffer);
            sameMat.diffuse.wrapT=SCNWrapModeRepeat;
            HCheck(aMat.diffuse.wrapT==SCNWrapModeClamp);
            SCNGeometry *originalGeometry=a.node.geometry;
            SCNGeometrySource *originalPosition=[originalGeometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
            SCNGeometrySource *originalNormal=[originalGeometry geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
            SCNGeometrySource *originalUV=[originalGeometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
            HCheck(originalPosition && originalNormal && originalUV &&
                   originalPosition.dataStride==sizeof(SkeletalSkinnedVertex)&&originalNormal.dataStride==sizeof(SkeletalSkinnedVertex)&&
                   originalPosition.dataOffset==offsetof(SkeletalSkinnedVertex,position)&&originalNormal.dataOffset==offsetof(SkeletalSkinnedVertex,normal)&&
                   originalPosition.data.bytes==originalNormal.data.bytes&&originalPosition.data.length==3*sizeof(SkeletalSkinnedVertex));
            NSString *originalVertexDigest=Digest(originalPosition.data);
            SkeletalMotionRequest request={@"action",SkeletalMotionClockNormalized,0,YES,NO,1,0};
            HCheck([a applyRequest:request deltaTime:0]);
            HCheck(a.node.geometry.materials.firstObject==a.materials.firstObject&&a.node.geometry!=originalGeometry);
            SCNGeometry *unchanged=a.node.geometry;
            HCheck([a applyRequest:request deltaTime:0]&&a.node.geometry==unchanged);
            HCheck([Digest(originalPosition.data) isEqual:originalVertexDigest]);
            SCNGeometrySource *currentUV=[unchanged geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
            HCheck([currentUV.data isEqual:originalUV.data]&&currentUV.dataStride==originalUV.dataStride&&
                   [unchanged.geometryElements.firstObject.data isEqual:originalGeometry.geometryElements.firstObject.data]);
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
    NSMutableDictionary *compactManifest=[@{@"schema":@3,@"privateLocalOnly":@YES,@"comparisonOnly":@NO,@"animationCodec":@"offset-cpk1",@"authoredSourceManifestSHA256":sourceManifest,@"rigs":@{@"test":compactRig},@"profiles":profiles,@"appearances":@{@"fixture":@{@"family":@"test",@"variants":@[@"test",@"same",@"different"]}}} mutableCopy];
    HCheck([[NSJSONSerialization dataWithJSONObject:compactManifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);
    SkeletalLocalPack *compactPack=[[SkeletalLocalPack alloc]initWithURL:manifestURL];HCheck(compactPack&&[compactPack validateAppearance:@"fixture" family:@"test" requiredClips:@[@"action"]]);
    SkeletalLocalCharacter *compactActor=[compactPack characterForAppearance:@"fixture" variant:0 identity:@"compact-fixture" targetHeight:1.8];HCheck(compactActor);
    SkeletalMotionRequest compactAction={@"action",SkeletalMotionClockNormalized,0,YES,NO,1,0};HCheck([compactActor applyRequest:compactAction deltaTime:0]);
    compactManifest[@"schema"]=@2;HCheck([[NSJSONSerialization dataWithJSONObject:compactManifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);HCheck(![[SkeletalLocalPack alloc]initWithURL:manifestURL]);
    compactManifest[@"schema"]=@3;[compactManifest removeObjectForKey:@"authoredSourceManifestSHA256"];HCheck([[NSJSONSerialization dataWithJSONObject:compactManifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);HCheck(![[SkeletalLocalPack alloc]initWithURL:manifestURL]);
    HCheck([NSFileManager.defaultManager removeItemAtURL:folder error:NULL]);
}

void HCheckCharacterAnimation(void) {
    CheckCompactTracks();
    CheckInterleavedSkin();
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
    CheckLocalPack();
    puts("PASS: common deterministic simulation clock, 60-way dt partition, stance-aligned transitions, transient root stop phase continuity, bounded ground-event blends, exact deferred hidden pose/reveal/anchor transitions, exact authored key/finite endpoint, hierarchical rotation and distinct per-influence source offsets.");
}
