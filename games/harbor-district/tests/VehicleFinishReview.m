#import "Checks.h"

static BOOL Equal(HVehicleFinish a,HVehicleFinish b) {
    return a.paint==b.paint && a.disc==b.disc && a.livery==b.livery && a.wear==b.wear;
}
// Use the original authored float values as an independent oracle for the
// new geometry-source deformation path, including every stock near/far model.
static simd_float3 AuthoredVector(NSArray *values,NSUInteger j) {
    return (simd_float3){[values[j] floatValue],[values[j+1] floatValue],[values[j+2] floatValue]};
}
static void ExactVectorSource(SCNGeometrySource *actual,SCNGeometrySource *expected) {
    HCheck(actual.vectorCount==expected.vectorCount && actual.componentsPerVector==expected.componentsPerVector &&
        actual.bytesPerComponent==expected.bytesPerComponent && actual.floatComponents==expected.floatComponents &&
        actual.dataOffset==expected.dataOffset && actual.dataStride==expected.dataStride && [actual.data isEqual:expected.data]);
}
static NSUInteger CheckDent(HVehicleArtLibrary *library,HCarModel *model,NSURL *directory) {
    NSURL *folder=[model.identifier isEqual:HCarModel.sedan.identifier]?directory:[directory URLByAppendingPathComponent:@"lineup"];
    NSData *file=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:[model.identifier stringByAppendingPathExtension:@"json"]]];
    NSDictionary *mesh=[NSJSONSerialization JSONObjectWithData:file options:0 error:nil];HCheck(mesh);
    NSDictionary *roof=nil,*body=nil;
    for(NSDictionary *part in mesh[@"parts"]){
        if(!roof&&[part[@"material"] isEqual:@"ivory"])roof=part;
        if(!body&&[part[@"material"] isEqual:@"body"])body=part;
    }
    float crown=-INFINITY;NSArray *roofValues=(roof?:body)[@"positions"];
    for(NSUInteger i=0;i<roofValues.count;i+=3){simd_float3 p=AuthoredVector(roofValues,i);if(p.x==0&&p.y>crown)crown=p.y;}
    HCheck(isfinite(crown));
    // A real multi-panel impact profile, including asymmetric front/rear,
    // doors and roof. The direct math below is the original pre-import path.
    const uint32_t damage=(3u<<HDamageNose)|(2u<<HDamageLeftFront)|(4u<<HDamageRightFront)|
        (2u<<HDamageTail)|(3u<<HDamageLeftRear)|(1u<<HDamageRightRear)|
        (2u<<HDamageFrontLeftDoor)|(3u<<HDamageFrontRightDoor)|(1u<<HDamageRearLeftDoor)|(2u<<HDamageRearRightDoor)|(2u<<30);
    VehicleDent *oracle=[[VehicleDent alloc]initWithProfile:(VehicleDentProfile){
        .front={3,2,4},.rear={2,3,1},.frontLeftDoor=2,.frontRightDoor=3,.rearLeftDoor=1,.rearRightDoor=2,.roof=2,
        .halfWidth=model.halfSize.x,.halfLength=model.halfSize.y,.lift=model.lift,.hinge=model.hinge.y,.pillar=HDamagePillar(model),.crown=crown}];
    HVehicleArt *art=[library required:model];SCNNode *root=SCNNode.node;
    HVehicleMounted *mount=[art mountOn:root finish:(HVehicleFinish){0x407786,3,-1,0}];
    // Check intact positions and normals through the shared stream before
    // comparing the independently deformed mesh with the original math.
    for (int lod=0;lod<2;++lod) {
        NSArray *parts=mesh[lod?@"farParts":@"parts"];
        NSArray<SCNNode *> *nodes=(lod?mount.far:mount.near).childNodes;
        HCheck(nodes.count>=parts.count);
        for (NSUInteger k=0;k<parts.count;++k) @autoreleasepool {
            NSDictionary *part=parts[k];
            SCNGeometry *geometry=nodes[k].geometry;
            SCNGeometrySource *p=[geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
            SCNGeometrySource *n=[geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
            HCheck(p && n && p.vectorCount==n.vectorCount && (NSUInteger)p.vectorCount==[part[@"positions"] count]/3);
            if (p.bytesPerComponent!=4 || n.bytesPerComponent!=4) continue;
            HCheck(p.data==n.data && p.dataOffset==0 && n.dataOffset==12 && p.dataStride==n.dataStride);
            for (SCNGeometrySource *s in geometry.geometrySources) {
                HCheck(s.data==p.data && s.dataStride==p.dataStride && s.vectorCount==p.vectorCount);
                HCheck(s.dataOffset+s.componentsPerVector*s.bytesPerComponent<=s.dataStride);
            }
            NSData *stream=p.data;
            HCheck(stream.length==(NSUInteger)(p.dataStride*p.vectorCount));
            for (NSInteger i=0;i<p.vectorCount;++i) {
                const uint8_t *row=(const uint8_t *)stream.bytes+i*p.dataStride;
                simd_float3 pos=AuthoredVector(part[@"positions"],i*3),normal=AuthoredVector(part[@"normals"],i*3);
                HCheck(!memcmp(row,&pos,3*sizeof(float)) && !memcmp(row+n.dataOffset,&normal,3*sizeof(float)));
            }
        }
    }
    [art setDamage:damage model:model on:mount departing:nil];
    NSUInteger total=0;
    for(int lod=0;lod<2;++lod){
        NSArray *parts=mesh[lod?@"farParts":@"parts"];NSArray<SCNNode *> *nodes=(lod?mount.far:mount.near).childNodes;
        HCheck(nodes.count>=parts.count);
        for(NSUInteger k=0;k<parts.count;++k)@autoreleasepool{
            NSDictionary *part=parts[k];NSArray *positions=part[@"positions"],*normals=part[@"normals"];NSUInteger count=positions.count/3;
            NSMutableData *pv=[NSMutableData dataWithLength:count*sizeof(SCNVector3)],*nv=[NSMutableData dataWithLength:pv.length];
            SCNVector3 *v=pv.mutableBytes,*d=nv.mutableBytes;
            for(NSUInteger i=0;i<count;++i){
                simd_float3 p=AuthoredVector(positions,3*i),n=AuthoredVector(normals,3*i),q=[oracle point:p];
                simd_float3 x=[oracle point:p+(simd_float3){.005,0,0}]-q,y=[oracle point:p+(simd_float3){0,.005,0}]-q,z=[oracle point:p+(simd_float3){0,0,.005}]-q;
                simd_float3 normal=simd_cross(y,z)*n.x+simd_cross(z,x)*n.y+simd_cross(x,y)*n.z;
                normal=simd_length_squared(normal)>1e-16f?simd_normalize(normal):n;
                v[i]=SCNVector3Make(q.x,q.y,q.z);d[i]=SCNVector3Make(normal.x,normal.y,normal.z);
            }
            SCNGeometry *actual=nodes[k].geometry;HCheck([actual.name isEqual:[@"Vehicle:" stringByAppendingString:part[@"material"]]]);
            ExactVectorSource([actual geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject,[SCNGeometrySource geometrySourceWithVertices:v count:count]);
            ExactVectorSource([actual geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject,[SCNGeometrySource geometrySourceWithNormals:d count:count]);
            total+=count;
        }
    }
    return total;
}
static SCNGeometry *Surface(SCNNode *root,NSString *name) {
    for(SCNNode *node in root.childNodes)if([node.geometry.name isEqual:name])return node.geometry;
    return nil;
}
static void ExactMaterialSharing(SCNGeometry *near,SCNGeometry *far) {
    // These are still two different meshes, but their complete paint set is
    // immutable apart from the shared model-wide night uniform.
    HCheck(near&&far&&near!=far&&near.materials.count&&near.materials.count==far.materials.count);
    for(NSUInteger i=0;i<near.materials.count;++i)HCheck(near.materials[i]==far.materials[i]);
}
static void ExactTrim(SCNGeometry *a,SCNGeometry *b,uint32_t paint) {
    HCheck(a&&b&&a==b&&a.firstMaterial==b.firstMaterial);
    CGColorRef actual=(__bridge CGColorRef)a.firstMaterial.diffuse.contents;
    CGColorRef expected=HVehicleCreatePaintColor(paint);
    HCheck(actual&&expected&&CGColorGetNumberOfComponents(actual)==CGColorGetNumberOfComponents(expected)&&
        !memcmp(CGColorGetComponents(actual),CGColorGetComponents(expected),CGColorGetNumberOfComponents(expected)*sizeof(CGFloat)));
    CGColorRelease(expected);
    HCheck(![a.firstMaterial.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"vehicleNight"]);
}
static void CheckPanelSigns(HVehicleArt *art) {
    // All supported service liveries, both LODs, both paint families. A
    // disabled sign must also stay off the police car's two-tone trim.
    for (NSInteger livery=0;livery<16;++livery) @autoreleasepool {
        HVehicleMounted *signedCar=[art mountOn:SCNNode.node finish:(HVehicleFinish){0,0,livery,3}];
        HVehicleMounted *plain=[art mountOn:SCNNode.node finish:(HVehicleFinish){0x407786,0,-1,signedCar.finish.wear}];
        for (int far=0;far<=1;++far) {
            SCNGeometry *body=Surface(far?signedCar.far:signedCar.near,@"Vehicle:body");
            SCNMaterial *marked=body.materials.lastObject;
            SCNMaterial *clean=Surface(far?plain.far:plain.near,@"Vehicle:body").firstMaterial;
            HCheck([marked.shaderModifiers isEqual:clean.shaderModifiers]);
            HCheck([[marked valueForKey:@"panelData"] SCNMatrix4Value].m13>0);
            HCheck([[clean valueForKey:@"panelData"] SCNMatrix4Value].m13==0);
            HCheck([marked valueForKey:@"companySign"]!=[clean valueForKey:@"companySign"]);
            if (livery==4) {
                HCheck(body.materials.count==2);
                HCheck([[body.firstMaterial valueForKey:@"panelData"] SCNMatrix4Value].m13==0);
            }
        }
    }
}

static void CheckMaterialSets(HVehicleArtLibrary *library,HCarModel *model,NSArray *__strong *sharedFaces) {
    HVehicleArt *art=[library required:model];SCNNode *root=SCNNode.node,*other=SCNNode.node;
    const HVehicleFinish finish={0x407786,3,-1,2};
    HVehicleMounted *first=[art mountOn:root finish:finish],*twin=[art mountOn:other finish:finish];
    SCNGeometry *near=Surface(first.near,@"Vehicle:body"),*far=Surface(first.far,@"Vehicle:body");
    ExactMaterialSharing(near,far);
    SCNMaterial *intact=near.firstMaterial;
    NSArray *faces=intact.reflective.contents;
    HCheck(faces.count==6);
    if (!*sharedFaces) *sharedFaces=faces;
    for (NSUInteger i=0;i<6;++i) HCheck(faces[i]==(*sharedFaces)[i]);
    HCheck(Surface(twin.near,@"Vehicle:body").firstMaterial==intact);
    [art setLampPower:NO on:first];
    ExactMaterialSharing(Surface(first.near,@"Vehicle:body"),Surface(first.far,@"Vehicle:body"));
    for (int lod=0;lod<2;lod++) {
        NSArray<SCNNode *> *off=(lod?first.far:first.near).childNodes,*on=(lod?twin.far:twin.near).childNodes;
        HCheck(off.count==on.count);
        for (NSUInteger i=0;i<off.count;i++) {
            SCNGeometry *a=off[i].geometry,*b=on[i].geometry;
            if (a==b) continue;
            HCheck([a.name isEqual:b.name] && a.materials.count==b.materials.count);
            HCheck([a.geometrySources isEqual:b.geometrySources] && [a.geometryElements isEqual:b.geometryElements]);
            for (NSUInteger j=0;j<a.materials.count;j++) {
                SCNMaterial *powered=b.materials[j];
                BOOL lamp=[powered.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"vehicleNight"];
                HCheck((a.materials[j]!=powered)==lamp);
            }
        }
    }
    [art setLampPower:YES on:first];
    HCheck(Surface(first.near,@"Vehicle:body")==near && Surface(first.far,@"Vehicle:body")==far);
    SCNGeometry *trimNear=Surface(first.near,@"Vehicle:molding"),*trimFar=Surface(first.far,@"Vehicle:molding");
    if(![model.identifier hasPrefix:@"bus"]){
        ExactMaterialSharing(trimNear,trimFar);
        HVehicleMounted *recolored=[art mountOn:SCNNode.node finish:(HVehicleFinish){0xA14831,8,-1,2}];
        HVehicleMounted *livery=[art mountOn:SCNNode.node finish:(HVehicleFinish){0,7,0,2}];
        for(HVehicleMounted *mount in @[twin,recolored,livery]){
            ExactTrim(trimNear,Surface(mount.near,@"Vehicle:molding"),0x545557);
            ExactTrim(trimFar,Surface(mount.far,@"Vehicle:molding"),0x545557);
            HCheck(Surface(mount.near,@"Vehicle:body").firstMaterial!=trimNear.firstMaterial);
        }
        const uint32_t colors[]={0x070709,0x303134,0x545557,0x737475};
        for(NSInteger wear=0;wear<=3;wear++){
            HVehicleMounted *a=[art mountOn:SCNNode.node finish:(HVehicleFinish){0xD6CAAC,0,-1,wear}];
            HVehicleMounted *b=[art mountOn:SCNNode.node finish:(HVehicleFinish){0x22658B,9,-1,wear}];
            SCNGeometry *near=Surface(a.near,@"Vehicle:molding"),*far=Surface(a.far,@"Vehicle:molding");
            ExactMaterialSharing(near,far);ExactTrim(near,Surface(b.near,@"Vehicle:molding"),colors[wear]);
            ExactTrim(far,Surface(b.far,@"Vehicle:molding"),colors[wear]);
            HCheck((near==trimNear)==(wear==2));
            SCNMaterial *paint=Surface(a.near,@"Vehicle:body").firstMaterial;
            SCNMatrix4 data=[[paint valueForKey:@"panelData"] SCNMatrix4Value];
            HCheck(fabs(data.m44-wear/3.f)<1e-6);
            if([paint.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"vehicleNight"]){
                HCheck(data.m21<data.m22&&data.m23<data.m24);
                HCheck(data.m31<data.m32&&data.m33<data.m34);
            }
        }
        [art setLampPower:NO on:first];
        ExactTrim(trimNear,Surface(first.near,@"Vehicle:molding"),0x545557);
        [art setOpening:.7f forPanel:HVehiclePanelFrontLeft on:first];
        ExactTrim(trimNear,Surface(twin.near,@"Vehicle:molding"),0x545557);
        [art setOpening:0 forPanel:HVehiclePanelFrontLeft on:first];
        [art setLampPower:YES on:first];
        HVehicleMounted *patrol=[art mountOn:SCNNode.node finish:(HVehicleFinish){0,6,4,0}];
        SCNGeometry *policeNear=Surface(patrol.near,@"Vehicle:body"),*policeFar=Surface(patrol.far,@"Vehicle:body");
        HCheck(policeNear.materials.count==2&&policeNear.firstMaterial!=intact);
        ExactMaterialSharing(policeNear,policeFar);
    }
    [art setDamage:3u<<HDamageNose model:model on:first departing:nil];
    HCheck(Surface(first.near,@"Vehicle:body").firstMaterial!=intact&&Surface(first.far,@"Vehicle:body").firstMaterial!=intact);
    HCheck(Surface(twin.near,@"Vehicle:body").firstMaterial==intact&&Surface(twin.far,@"Vehicle:body").firstMaterial==intact);
    if(trimNear&&![model.identifier hasPrefix:@"bus"])ExactTrim(trimNear,Surface(twin.near,@"Vehicle:molding"),0x545557);
    [art setDamage:0 model:model on:first departing:nil];
    [art repaint:first to:0xA14831];
    if(trimNear&&![model.identifier hasPrefix:@"bus"]){
        ExactTrim(trimNear,Surface(first.near,@"Vehicle:molding"),0x545557);
        ExactTrim(trimFar,Surface(first.far,@"Vehicle:molding"),0x545557);
        ExactTrim(trimNear,Surface(twin.near,@"Vehicle:molding"),0x545557);
    }
    SCNGeometry *repaintNear=Surface(first.near,@"Vehicle:body"),*repaintFar=Surface(first.far,@"Vehicle:body");
    ExactMaterialSharing(repaintNear,repaintFar);
    HCheck(repaintNear.firstMaterial!=intact&&Surface(twin.near,@"Vehicle:body").firstMaterial==intact);
    if(trimNear&&[model.identifier isEqual:HCarModel.sedan.identifier]){
        CheckPanelSigns(art);
        // Keep the art library alive while the last mount of a unique finish
        // leaves the scene. Neither direction of the lamp cache may own it.
        NSHashTable *variants=[NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality];
        @autoreleasepool {
            HVehicleMounted *temporary=[art mountOn:SCNNode.node finish:(HVehicleFinish){0x125690,1,-1,0}];
            [variants addObject:Surface(temporary.near,@"Vehicle:body").firstMaterial];
            [art setLampPower:NO on:temporary];
            [variants addObject:Surface(temporary.near,@"Vehicle:body").firstMaterial];
            HCheck(variants.count==2);
        }
        @autoreleasepool { [SCNTransaction flush]; }
        HCheck(!variants.allObjects.count);
        // Worn trim belongs to the model across successive paint choices.
        for(unsigned i=0;i<34;i++)@autoreleasepool{
            HVehicleMounted *other=[art mountOn:SCNNode.node finish:(HVehicleFinish){0x400000u+i*257,0,-1,2}];
            ExactTrim(trimNear,Surface(other.near,@"Vehicle:molding"),0x545557);
        }
    }
}
int main(void) {@autoreleasepool {
    NSError *error=nil;
    NSURL *directory=[HDataDirectory() URLByAppendingPathComponent:@"vehicles"];
    NSArray<HCarModel *> *models=[HCarModel lineupIn:directory error:&error];HCheck(models.count==11&&!error);
    NSMutableSet *paints=[NSMutableSet set],*discs=[NSMutableSet set],*liveries=[NSMutableSet set],*wear=[NSMutableSet set];
    for(HCarModel *model in models)for(int ordinal=0;ordinal<64;++ordinal)for(int style=0;style<10;++style) {
        NSString *identifier=[NSString stringWithFormat:@"finish-review-%@-%d",model.identifier,ordinal];
        HCar *car=[[HCar alloc]initWithID:identifier position:(simd_float2){0,0} yaw:0 style:style model:model];
        HVehicleFinish finish=HVehicleFinishForCar(car);HCheck(Equal(finish,HVehicleFinishForCar([car copy])));
        HCheck(finish.disc>=0&&finish.disc<10&&finish.livery>=-1&&finish.livery<16&&finish.wear>=0&&finish.wear<=3);
        [paints addObject:@(finish.paint)];[discs addObject:@(finish.disc)];[liveries addObject:@(finish.livery)];[wear addObject:@(finish.wear)];
        printf("%s %d %06x %ld %ld %ld\n",identifier.UTF8String,style,finish.paint,(long)finish.disc,(long)finish.livery,(long)finish.wear);
    }
    HCheck(paints.count>=16&&discs.count==10&&liveries.count>=10&&wear.count==4);
    HVehicleArtLibrary *library=[HVehicleArtLibrary new];NSUInteger vectors=0;
    NSArray *all=[models arrayByAddingObjectsFromArray:[HCarModel busesIn:directory error:&error]];HCheck(all.count==13&&!error);
    NSArray *sharedFaces=nil;
    for(HCarModel *model in all)@autoreleasepool{
        vectors+=CheckDent(library,model,directory);
        CheckMaterialSets(library,model,&sharedFaces);
    }
    fprintf(stderr,"PASS: intact near/far paint, worn trim and patrol sets share materials while damage and repaint remain independent in all %lu packs.\n",(unsigned long)all.count);
    HCheck(vectors>20000);fprintf(stderr,"PASS: %lu original authored vertex and normal pairs have byte-identical native dent deformation across all %lu vehicle packs.\n",(unsigned long)vectors,(unsigned long)all.count);
    fprintf(stderr,"PASS: 7040 actual fleet finishes retain variety and copied/restored identity; %lu paints, %lu discs, %lu liveries, %lu wear levels.\n",(unsigned long)paints.count,(unsigned long)discs.count,(unsigned long)liveries.count,(unsigned long)wear.count);
}return 0;}
