#import "Checks.h"
#import <Metal/Metal.h>

// A mounted vehicle owns mutable transforms and damage. An immutable factory
// finish must survive cache churn while any car still uses it.
static SCNGeometry *BodyOf(SCNNode *root) {
    for (SCNNode *n in root.childNodes)
        if ([n.geometry.name isEqual:@"Vehicle:body"]) return n.geometry;
    return nil;
}
static SCNGeometry *WheelOf(HVehicleMounted *car) {
    return car.wheels.firstObject.childNodes.firstObject.geometry;
}
static void CheckCars(void) {
    HVehicleArtLibrary *library = [HVehicleArtLibrary new];
    HCarModel *sedan = HCarModel.sedan;
    HVehicleArt *art = [library required:sedan];
    HVehicleFinish finish = {0x407786,0,-1,0};
    HVehicleMounted *first = [art mountOn:SCNNode.node finish:finish];
    SCNGeometry *body = BodyOf(first.near), *wheel = WheelOf(first);
    HCheck(body && wheel && wheel.levelsOfDetail.firstObject.geometry);
    for (int i=0; i<40; ++i) @autoreleasepool {
        HVehicleFinish other = {0x205000+i,0,-1,0};
        HVehicleMounted *twin = [art mountOn:SCNNode.node finish:other];
        HCheck(BodyOf(twin.near)!=body && WheelOf(twin)==wheel);
    }
    HVehicleMounted *second = [art mountOn:SCNNode.node finish:finish lazyNear:YES];
    HCheck(!second.near.childNodes.count && BodyOf(second.far)==BodyOf(first.far));
    HCheck(second.wheels.firstObject!=first.wheels.firstObject && WheelOf(second)==wheel);
    [art ensureNear:second];
    [art ensureNear:second];
    HCheck(BodyOf(second.near)==body && second.near.childNodes.count==first.near.childNodes.count);
    uint32_t damage = HDamageStrike(0,(simd_float2){0,-2.4f},(simd_float2){0,1},8,sedan);
    HCheck(damage);
    [art setDamage:damage model:sedan on:second departing:nil];
    HCheck(BodyOf(first.near)==body && BodyOf(second.near)!=body);
    [art setDamage:0 model:sedan on:second departing:nil];
    HCheck(BodyOf(second.near)==body);
    NSURL *directory = [HDataDirectory() URLByAppendingPathComponent:@"vehicles"];
    NSUInteger matching=0,different=0;
    for (HCarModel *profile in [HCarModel lineupIn:directory error:NULL]) {
        HVehicleArt *other = [library required:profile];
        HVehicleMounted *car = [other mountOn:SCNNode.node finish:finish];
        SCNGeometry *g = WheelOf(car);
        HCheck(g.firstMaterial==wheel.firstMaterial);
        if ([profile.identifier isEqual:@"bahia"]) { HCheck(g==wheel); ++matching; }
        if ([profile.identifier isEqual:@"pico"]) { HCheck(g!=wheel); ++different; }
    }
    HCheck(matching && different);
    puts("PASS shared wheel geometry, distinct sizes, finish churn, deferred mount and independent damage");
}

static SCNSkinner *SkinOf(HSkinnedPerson *person) {
    __block SCNSkinner *skin=nil;
    [person.node enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop) {
        if(node.skinner) { HCheck(!skin); skin=node.skinner; }
    }];
    HCheck(skin); return skin;
}
static void CheckDyePalette(SCNGeometry *geometry,NSString *look,NSUInteger variant) {
    NSDictionary *doc=nil;
    for(NSURL *root in HDataDirectories()){
        NSURL *url=[root URLByAppendingPathComponent:@"people/wardrobe-colors/wardrobe-colors.json"];
        NSData *data=[NSData dataWithContentsOfURL:url];
        if(data){doc=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];break;}
    }
    NSDictionary *record=doc[@"looks"][look];
    NSDictionary *row=record[@"variants"][variant];
    NSArray *top=row[@"top"],*pants=row[@"pants"],*levels=record[@"baseLuma"];
    NSValue *value=[geometry.firstMaterial valueForKey:@"dyePalette"];
    HCheck([value isKindOfClass:NSValue.class] && top.count==3 && pants.count==3 && levels.count==2);
    simd_float4x4 m=SCNMatrix4ToMat4(value.SCNMatrix4Value);
    for (NSUInteger i=0;i<3;i++) {
        HCheck(m.columns[0][i]==[top[i] floatValue]);
        HCheck(m.columns[1][i]==[pants[i] floatValue]);
    }
    HCheck(m.columns[0].w==[levels[0] floatValue]&&m.columns[1].w==[levels[1] floatValue]);
}
static void CheckPeople(void) {
    NSUInteger count=0;
    for (NSString *look in HCivilianCast()) @autoreleasepool {
        HSkinnedPerson *a=[HSkinnedPerson make:look clothVariant:1];
        HSkinnedPerson *b=[HSkinnedPerson make:look clothVariant:1];
        HSkinnedPerson *c=[HSkinnedPerson make:look clothVariant:2];
        HCheck(a && b && c && a.clothVariant==1 && c.clothVariant==2);
        SCNSkinner *x=SkinOf(a), *y=SkinOf(b), *z=SkinOf(c);
        HCheck(x!=y && x.baseGeometry==y.baseGeometry && x.baseGeometry!=z.baseGeometry);
        CheckDyePalette(x.baseGeometry,look,1);
        CheckDyePalette(z.baseGeometry,look,2);
        HCheck(x.bones.count && x.bones.count==y.bones.count);
        for (NSUInteger i=0;i<x.bones.count;++i) HCheck(x.bones[i]!=y.bones[i]);
        HCheck([x.boneWeights.data isEqual:y.boneWeights.data] && [x.boneIndices.data isEqual:z.boneIndices.data]);
        id mask=[x.baseGeometry.firstMaterial valueForKey:@"dyeMask"];
        HCheck(mask && mask==[z.baseGeometry.firstMaterial valueForKey:@"dyeMask"]);
        SCNMaterialProperty *property=mask;
        if (MTLCreateSystemDefaultDevice()) {
            id<MTLTexture> tex=property.contents;
            HCheck([tex conformsToProtocol:@protocol(MTLTexture)]);
            HCheck(tex.pixelFormat==MTLPixelFormatA8Unorm && tex.width==256 && tex.height==256);
            HCheck(tex.mipmapLevelCount==9);
        }
        HCheck(property.mipFilter==SCNFilterModeLinear && property.minificationFilter==SCNFilterModeLinear &&
               property.magnificationFilter==SCNFilterModeLinear && property.wrapS==SCNWrapModeClamp && property.wrapT==SCNWrapModeClamp);
        SCNNode *bone=x.bones.firstObject, *other=y.bones.firstObject;
        simd_float3 before=other.simdPosition;
        bone.simdPosition+= (simd_float3){1,0,0};
        HCheck(simd_equal(before,other.simdPosition));
        ++count;
    }
    HCheck(count);
    printf("PASS %lu civilian appearances share meshes and dye masks with independent poses\n",(unsigned long)count);
}
int main(void) {
    @autoreleasepool { CheckCars(); CheckPeople(); }
    return 0;
}
