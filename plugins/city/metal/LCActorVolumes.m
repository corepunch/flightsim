#import "CityMetal.h"
#import "../../mesh/Mesh.h"

// A vehicle model owns the source hull. Keep its adjacency and bounds
// only while that same model is alive.
@interface LCModelHull : NSObject {
@public
    RCShadowMesh *mesh;
    simd_float3 low,high;
}
@end
@implementation LCModelHull
@end

static BOOL Visible(const LCShadowView *view,simd_float3 low,simd_float3 high,simd_float4x4 transform) {
    simd_float3 half=(high-low)*.5f;
    simd_float3 center=simd_mul(transform,simd_make_float4(low+half,1)).xyz;
    simd_float3 extent=simd_abs(transform.columns[0].xyz)*half.x+
        simd_abs(transform.columns[1].xyz)*half.y+simd_abs(transform.columns[2].xyz)*half.z;
    return LCShadowVisible(view,center,extent);
}

@implementation LCActorVolumes {
    LCShadowView _view;
    RCShadowBatch *_peopleBatch,*_vehicleBatch;
    NSMapTable<NSData *,LCModelHull *> *_vehicleMeshes;
    NSMapTable<NSArray<NSString *> *,LCWalkerProxy *> *_walkers;
    NSMutableData *_jointScratch;
}

- (instancetype)init {
    if (!(self=[super init])) return nil;
    NSPointerFunctionsOptions weak=NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality;
    _vehicleMeshes=[NSMapTable mapTableWithKeyOptions:weak valueOptions:NSPointerFunctionsStrongMemory];
    _walkers=[NSMapTable mapTableWithKeyOptions:weak valueOptions:NSPointerFunctionsStrongMemory];
    _jointScratch=[NSMutableData data];
    _peopleBatch=[RCShadowBatch new];
    _vehicleBatch=[RCShadowBatch new];
    return self;
}

- (void)beginWithView:(const LCShadowView *)view {
    _view=*view;
    [_peopleBatch resetWithSun:view->sun];
    [_vehicleBatch resetWithSun:view->sun];
    _personCount=_vehicleCount=0;
    _people=_vehicles=nil;
}

- (void)pose:(id<MeshShadowPose>)provider node:(SCNNode *)node {
    NSArray<NSString *> *names=provider.posedJointNames;
    NSUInteger count=names.count;
    if (!count || count>UINT16_MAX) return;
    if (_jointScratch.length<count*sizeof(simd_float3)) _jointScratch.length=count*sizeof(simd_float3);
    simd_float3 *joints=_jointScratch.mutableBytes;
    if (![provider copyPosedJointPositions:joints capacity:count]) return;
    // The provider already converted joint positions to actor metres.
    simd_float4x4 transform=node.simdWorldTransform;
    for (unsigned j=0;j<3;j++) {
        float scale=simd_length(transform.columns[j].xyz);
        if (!(scale>0)) return;
        transform.columns[j].xyz/=scale;
    }
    simd_float3 low=joints[0],high=joints[0];
    for (unsigned i=1;i<count;i++) {
        low=simd_min(low,joints[i]);
        high=simd_max(high,joints[i]);
    }
    // Include the torso radius and the end caps beyond the joint centres.
    if (!Visible(&_view,low-.25f,high+.25f,transform)) return;
    LCWalkerProxy *proxy=[_walkers objectForKey:names];
    if (!proxy) {
        proxy=[[LCWalkerProxy alloc] initWithJointNames:names];
        if (!proxy) return;
        [_walkers setObject:proxy forKey:names];
    }
    [proxy pose:joints];
    [_peopleBatch add:proxy.mesh transform:transform];
    _personCount++;
}

- (uint32_t)addNode:(SCNNode *)node {
    id<MeshShadowPose> provider=MeshShadowPoseForNode(node);
    if (provider) {
        [self pose:provider node:node];
        return LCShadowPerson;
    }
    NSData *positions=MeshShadowPositions(node);
    if (!positions) return 0;
    LCModelHull *hull=[_vehicleMeshes objectForKey:positions];
    if (!hull) {
        NSData *faces=MeshShadowFaces(node);
        const simd_float3 *points=positions.bytes;
        NSUInteger n=positions.length/sizeof(*points);
        if (!n || positions.length%sizeof(*points) || !faces.length || faces.length%sizeof(RCFace)) return 0;
        hull=[LCModelHull new];
        hull->low=hull->high=points[0];
        for (NSUInteger i=1;i<n;i++) {
            hull->low=simd_min(hull->low,points[i]);
            hull->high=simd_max(hull->high,points[i]);
        }
        hull->mesh=[RCShadowMesh points:points count:n faces:faces.bytes count:faces.length/sizeof(RCFace) closed:YES];
        [_vehicleMeshes setObject:hull forKey:positions];
    }
    simd_float4x4 transform=node.simdWorldTransform;
    if (Visible(&_view,hull->low,hull->high,transform)) {
        [_vehicleBatch add:hull->mesh transform:transform];
        _vehicleCount++;
    }
    return LCShadowVehicle;
}

- (void)finish:(RCShadowAllocate)allocate {
    _people=[_peopleBatch upload:allocate];
    _vehicles=[_vehicleBatch upload:allocate];
}
@end
