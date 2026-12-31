#import "../../city-authoring/render/CityRender.h"
#import "../src/City.h"

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr,"Metal motion check failed at %d: %s\n",__LINE__,#test); \
    @throw [NSException exceptionWithName:@"MetalMotionReview" reason:@#test userInfo:nil]; \
} } while (0)

// Load the actual legacy line while avoiding city and coach art dependencies.
@interface LCRailLine : NSObject
- (instancetype)initWithTrack:(NSDictionary *)track art:(LCRailCoach *)art parent:(SCNNode *)parent;
- (void)update:(float)time height:(float)height;
- (void)enumerateCoachAnchors:(void (^)(SCNNode *,SCNNode *,SCNNode *))visit;
@end

@interface MotionReviewArt : NSObject
@end
@implementation MotionReviewArt
- (float)pitch { return 16; }
- (float)axleSpacing { return 2; }
- (float)halfGauge { return .72f; }
- (float)firstBogie { return -4; }
- (float)lastBogie { return 4; }
- (SCNNode *)mountWithTrucks:(NSArray **)trucks {
    SCNNode *body=SCNNode.node;
    *trucks=@[SCNNode.node,SCNNode.node];
    for (SCNNode *truck in *trucks) [body addChildNode:truck];
    return body;
}
@end

@interface MotionReviewRail : NSObject
@property(nonatomic) LCRailLine *line;
@end
@implementation MotionReviewRail
- (LCRailCoachMotion)coachMotion { return (LCRailCoachMotion){16,2,.72f,-4,4}; }
- (NSData *)covers {
    LCRailCover cover={{20,0},{1,0},{2,10},5};
    return [NSData dataWithBytes:&cover length:sizeof(cover)];
}
- (void)enumerateCoachAnchors:(void (^)(SCNNode *,SCNNode *,SCNNode *))visit {
    [_line enumerateCoachAnchors:visit];
}
@end

@interface MotionReviewGarage : NSObject
@property(nonatomic) SCNNode *root,*shutterNode;
@end
@implementation MotionReviewGarage
- (simd_float2)center { return (simd_float2){10,0}; }
- (float)lintel { return 4; }
@end

@interface MotionReviewCity : NSObject
@property(nonatomic) NSDictionary *elevatedRail;
@property(nonatomic) NSArray *garages;
@end
@implementation MotionReviewCity
- (simd_float2)low { return (simd_float2){-200,-200}; }
- (simd_float2)high { return (simd_float2){200,200}; }
@end

@interface MotionReviewGate : NSObject <HCityGate>
@property(nonatomic) float lift;
@end
@implementation MotionReviewGate
- (float)floor { return 1; }
@end

@interface MotionReviewPresentation : NSObject <LCCityMotionSource>
@property(nonatomic) MotionReviewRail *rail;
@property(nonatomic) MotionReviewGarage *garage;
@end
@implementation MotionReviewPresentation
- (LCElevatedRail *)motionRail { return (id)_rail; }
- (NSArray *)motionGarages { return @[_garage]; }
@end

static void VerifyMotion(NSString *directory) {
    NSDictionary *track=@{@"speed":@10,@"phase":@9,@"headway":@15,@"points":@[@[@0,@0],@[@75,@0],@[@150,@50]]};
    MotionReviewCity *city=[MotionReviewCity new];
    city.elevatedRail=@{@"tracks":@[track],@"height":@8};
    MotionReviewPresentation *presentation=[MotionReviewPresentation new];
    presentation.rail=[MotionReviewRail new];
    SCNNode *root=SCNNode.node;
    LCRailLine *line=[[LCRailLine alloc] initWithTrack:track art:(id)[MotionReviewArt new] parent:root];
    presentation.rail.line=line;
    [line update:0 height:8];

    presentation.garage=[MotionReviewGarage new];
    presentation.garage.root=SCNNode.node;
    presentation.garage.shutterNode=SCNNode.node;
    SCNNode *shell=SCNNode.node;
    [presentation.garage.root addChildNode:shell];
    [presentation.garage.root addChildNode:presentation.garage.shutterNode];
    city.garages=@[presentation.garage];

    LCMetalMotionCook *cook=[[LCMetalMotionCook alloc] initWithPresentation:(id)presentation city:(id)city];
    CHECK(cook);
    NSMutableArray<SCNNode *> *nodes=[NSMutableArray array];
    NSMutableData *worldTransforms=[NSMutableData data];
    [line enumerateCoachAnchors:^(SCNNode *body,SCNNode *front,SCNNode *rear) {
        for (SCNNode *anchor in @[body,front,rear]) {
            SCNNode *part=SCNNode.node;
            part.simdPosition=(simd_float3){1,2,-1};
            [anchor addChildNode:part];
            CHECK([cook recordNode:part item:(uint32_t)nodes.count*2]);
            [nodes addObject:part];
            simd_float4x4 transform=part.simdWorldTransform;
            [worldTransforms appendBytes:&transform length:sizeof(transform)];
        }
    }];
    uint32_t shellItem=(uint32_t)nodes.count*2,shutterItem=shellItem+1;
    CHECK([cook recordNode:shell item:shellItem]);
    CHECK([cook recordNode:presentation.garage.shutterNode item:shutterItem]);
    CHECK([cook writeToDirectory:directory]);
    MotionReviewGate *gate=[MotionReviewGate new];
    LCMetalMotion *motion=[[LCMetalMotion alloc] initWithDirectory:directory city:(id)city gates:@[gate]];
    CHECK(motion);

    const simd_float4x4 *baked=worldTransforms.bytes;
    const float times[]={0,1.25f,8,14.4f,15,20};
    unsigned hidden=0,visible=0;
    for (unsigned k=0;k<sizeof(times)/sizeof(*times);++k) {
        [line update:times[k] height:8];
        [motion updateEye:(simd_float3){10,2,0} time:times[k]];
        for (NSUInteger i=0;i<nodes.count;++i) {
            simd_float2 shutter;
            simd_float4x4 fitted=baked[i];
            BOOL shown=[motion resolveItem:(uint32_t)i*2 model:&fitted shutter:&shutter];
            CHECK(shown==!nodes[i-i%3].parentNode.hidden && simd_all(shutter==0));
            if (!shown) { ++hidden; continue; }
            ++visible;
            simd_float4x4 legacy=nodes[i].simdWorldTransform;
            for (int c=0;c<4;++c) CHECK(simd_length(fitted.columns[c]-legacy.columns[c])<3e-4f);
        }
    }
    CHECK(hidden && visible);
    simd_float2 shutter;
    simd_float4x4 model=matrix_identity_float4x4;
    gate.lift=.25f;
    [motion updateEye:(simd_float3){10,2,0} time:20];
    CHECK([motion resolveItem:shellItem model:&model shutter:&shutter] && simd_all(shutter==0));
    CHECK([motion resolveItem:shutterItem model:&model shutter:&shutter] && shutter.x==.75f && shutter.y==3);
    gate.lift=1;
    [motion updateEye:(simd_float3){10,2,0} time:20];
    CHECK(![motion resolveItem:shutterItem model:&model shutter:&shutter]);
    [motion updateEye:(simd_float3){500,2,0} time:20];
    CHECK(![motion resolveItem:shellItem model:&model shutter:&shutter]);
    CHECK([motion resolveItem:3 model:&model shutter:&shutter] && simd_all(shutter==0));
    simd_float3 boom=[motion fitCamera:(simd_float3){20,1,0} boom:(simd_float3){0,7,0}];
    CHECK(fabsf(boom.y-3.62f)<1e-5f);
    boom=[motion fitCamera:(simd_float3){20,1,40} boom:(simd_float3){0,7,0}];
    CHECK(boom.y==7);
    printf("Metal motion matched %u visible and %u hidden train parts, garage shutters, and rail clearance\n",visible,hidden);
}

int main(void) {
    @autoreleasepool {
        char *path=strdup([[NSTemporaryDirectory() stringByAppendingPathComponent:@"city-motion.XXXXXX"] fileSystemRepresentation]);
        if (!mkdtemp(path)) { free(path); return 1; }
        NSString *directory=@(path);
        free(path);
        @try { VerifyMotion(directory); }
        @catch (NSException *exception) { return 1; }
        @finally { [NSFileManager.defaultManager removeItemAtPath:directory error:NULL]; }
    }
    return 0;
}
