#import "../Review.h"
#import "Route.h"
#import "SkeletalLocalCharacterPack.h"

// MARK: - Private street fixture
// The scene author validates the owner-local pack. Keep only the selected
// walk and skin inputs in the temporary pack, never a stream of posed meshes.
static NSData *Supports(NSDictionary *skin) {
    NSMutableIndexSet *feet=[NSMutableIndexSet indexSet];
    for (NSDictionary *element in skin[@"elements"]) if ([element[@"groundSupport"] boolValue]) {
        NSData *triangles=element[@"triangles"];
        const uint32_t *ids=triangles.bytes;
        for (NSUInteger i=0;i<triangles.length/4;i++) [feet addIndex:ids[i]];
    }
    NSMutableData *support=[NSMutableData dataWithLength:feet.count*sizeof(uint16_t)];
    uint16_t *out=support.mutableBytes;
    for (NSUInteger i=feet.firstIndex;i!=NSNotFound;i=[feet indexGreaterThanIndex:i]) *out++=(uint16_t)i;
    ReviewRequire(feet.count>0,@"Missing walk supports");
    return support;
}

// Two opposite crossings in six lanes. Each smaller trial is a prefix of
// the larger trial and uses the same authored ground, clock and lighting.
static RCWalkPath PathFor(unsigned i,BOOL crowd,NSUInteger profiles,NSDictionary *walk,LCCityMap *city) {
    double stride=[walk[@"distanceMetresPerCycle"] doubleValue],duration=[walk[@"duration"] doubleValue];
    ReviewRequire(walk[@"frames"] && stride>0 && duration>0 &&
                  [walk[@"continuousGroundContact"] boolValue],@"Expected authored ground walk");
    RCWalkPath p={.x=-96,.z=118,.step=stride/(RCWalkFPS*duration),.skin=i%profiles};
    if (crowd) {
        const int order[]={2,4,0,3,1,5};
        unsigned lane=order[i%6],row=(i/6+lane)%4;
        float dir=lane<3 ? 1.f : -1.f;
        p.phase=fmodf(.618034f*i+.08f,1.f);
        p.x=-96.f+(lane-2.5f)*1.48f+.19f*sinf(i*3.7f);
        float speed=1.04f+.09f*cosf(i*2.7f);
        p.step=dir*speed/RCWalkFPS;
        p.z=120.f+(row-1.5f)*1.61f+.22f*sinf(i*4.9f)-p.step*(RCWalkFrames-1)*.5f;
    }
    for (unsigned j=0;j<RCWalkFrames;j++)
        p.ground[j]=[city surface:(simd_float2){p.x,p.z+j*p.step} from:0];
    return p;
}

void RCWalkCook(NSString *directory,LCCityMap *city,uint32_t (^store)(SCNGeometry *)) {
    NSData *castData=[NSData dataWithContentsOfFile:@"games/harbor-district/data/characters/cast.json"];
    NSDictionary *cast=[NSJSONSerialization JSONObjectWithData:castData options:0 error:NULL];
    NSURL *folder=[NSURL fileURLWithPath:[@"LocalCharacterPacks" stringByAppendingPathComponent:cast[@"directory"]]];
    NSURL *url=[folder URLByAppendingPathComponent:@"manifest.json"];
    SkeletalLocalPack *pack=[[SkeletalLocalPack alloc] initWithURL:url manifestSHA256:cast[@"manifestSHA256"]];
    ReviewRequire(pack && !pack.comparisonOnly,@"Missing or invalid pinned Harbor character pack");
    NSDictionary *manifest=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:NULL];
    BOOL crowd=[NSProcessInfo.processInfo.environment[@"CITY_WALKER"] isEqual:@"crowd"];
    NSArray *roles=@[@"street",@"woman",@"local",@"ruth",@"street",@"local",@"vera",@"mara"];
    const unsigned variants[]={0,0,1,0,1,2,0,0};
    NSMutableArray *rigs=[NSMutableArray array],*skins=[NSMutableArray array];
    NSMutableArray *keys=[NSMutableArray array];
    for (unsigned i=0;i<(crowd ? roles.count : 1);i++) @autoreleasepool {
        SkeletalLocalCharacter *actor=[pack characterForAppearance:roles[i] variant:variants[i] identity:@"route-walk"];
        ReviewRequire(actor.node.geometry!=nil,@"Cannot present street pedestrian");
        NSDictionary *row=manifest[@"profiles"][actor.animationReceipt[@"model"]];
        NSString *key=row[@"rig"];
        NSUInteger index=[keys indexOfObject:key];
        ReviewRequire(!row[@"motionSet"],@"Expected family locomotion");
        if (index==NSNotFound) {
            index=keys.count;
            [keys addObject:key];
            NSDictionary *rigRow=manifest[@"rigs"][key];
            NSDictionary *rig=[NSDictionary dictionaryWithContentsOfURL:[folder URLByAppendingPathComponent:rigRow[@"file"]]];
            [rigs addObject:@{@"names":rig[@"names"],@"parents":rig[@"parents"],@"bind":rig[@"bindWorld"],
                              @"walk":rig[@"clips"][@"walk"]}];
        }
        NSDictionary *skin=[NSDictionary dictionaryWithContentsOfURL:[folder URLByAppendingPathComponent:row[@"file"]]];
        [skins addObject:@{@"mesh":@(store(actor.node.geometry)),@"rig":@(index),@"starts":skin[@"starts"],
            @"records":skin[@"records"],@"basis":skin[@"rawToScene"],@"count":skin[@"vertexCount"],
            @"support":Supports(skin)}];
    }
    NSUInteger count=crowd ? RCWalkLimit : 1;
    NSMutableData *paths=[NSMutableData dataWithLength:count*sizeof(RCWalkPath)];
    RCWalkPath *p=paths.mutableBytes;
    for (unsigned i=0;i<count;i++) {
        NSDictionary *rig=rigs[[skins[i%skins.count][@"rig"] unsignedIntValue]];
        p[i]=PathFor(i,crowd,skins.count,rig[@"walk"],city);
    }
    NSDictionary *fixture=@{@"skins":skins,@"rigs":rigs,@"paths":paths};
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:fixture
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    ReviewRequire([data writeToFile:[directory stringByAppendingPathComponent:@"walker.plist"] atomically:YES],
                  @"Cannot write walk fixture");
}
