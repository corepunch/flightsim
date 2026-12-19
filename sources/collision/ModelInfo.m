#import "Collision.h"

@implementation ModelInfo {
    NSArray<HullPartTrace *> *_traces;
    GameModelInfo _info;
}

+ (int)partKindForName:(NSString *)name {
    if ([name hasPrefix:@"Turret_"]) return SubsystemTurret;
    if ([name hasPrefix:@"Engine_"]) return SubsystemEngine;
    if ([name hasPrefix:@"Shield_"]) return SubsystemShield;
    if ([name hasPrefix:@"Core_"]) return SubsystemCore;
    return -1;
}

+ (ModelInfo *)capitalAsset:(NSString *)asset {
    static NSMutableDictionary<NSString *, ModelInfo *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    // One lock for the whole load: two queues asking for the same asset wait
    // for one parse instead of doing it twice.
    @synchronized (cache) {
        ModelInfo *m = cache[asset];
        if (!m) cache[asset] = m = [[ModelInfo alloc] initWithAsset:asset];
        return m;
    }
}

- (instancetype)initWithAsset:(NSString *)asset {
    if ((self = [super init])) {
        _asset = [asset copy];
        NSURL *packed = FSURL(@"Models/Capital", asset, @"meshpack");
        NSArray<SCNNode *> *parts = packed ? PackedModelNodes([NSData dataWithContentsOfURL:packed])
                                          : SceneAssetNodes(asset, @"Models/Capital");
        if (!parts.count) {
            NSLog(@"ModelInfo: missing asset %@", asset);
            // SceneKit stores a unit mesh for boxes and applies the dimensions internally.
            SCNNode *box = [SCNNode nodeWithGeometry:[SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0]];
            box.simdScale = simd_make_float3(20, 20, 60);
            box.name = @"Body";
            parts = @[box];
        }
        _nodes = parts;
        SCNNode *root = [SCNNode node];
        NSMutableArray<HullPartTrace *> *traces = [NSMutableArray arrayWithCapacity:parts.count];
        for (SCNNode *n in parts) {
            SCNNode *copy = [SCNNode nodeWithGeometry:n.geometry];
            copy.name = n.name;
            copy.simdTransform = n.simdTransform;
            [root addChildNode:copy];
            int kind = [ModelInfo partKindForName:n.name];
            int part = -1;
            if (kind >= 0 && _info.numParts < MAX_PARTS) {
                SCNVector3 lo, hi;
                [copy getBoundingBoxMin:&lo max:&hi];
                simd_float3 c = (SCNVector3ToFloat3(lo) + SCNVector3ToFloat3(hi)) / 2;
                c = simd_mul(copy.simdTransform, simd_make_float4(c, 1)).xyz;
                part = _info.numParts++;
                _info.parts[part].kind = (uint8_t)kind;
                _info.parts[part].center = c;
            }
            HullPartTrace *trace = [[HullPartTrace alloc] initWithNode:copy part:part];
            if (trace) [traces addObject:trace];
        }
        _traces = [traces copy];
        SCNVector3 lo, hi;
        [root getBoundingBoxMin:&lo max:&hi];
        simd_float3 a = simd_make_float3(lo.x, lo.y, lo.z), b = simd_make_float3(hi.x, hi.y, hi.z);
        _radius = _info.radius = fmaxf(simd_length(a), simd_length(b));
    }
    return self;
}

- (const GameModelInfo *)info { return &_info; }

- (BOOL)traceFrom:(simd_float3)a to:(simd_float3)b deadParts:(uint64_t)deadParts
            point:(simd_float3 *)point part:(int *)part {
    double best = 1;
    BOOL found = NO;
    for (HullPartTrace *trace in _traces) {
        int p = trace.part;
        if (p >= 0 && (deadParts & (1ull << p))) continue;
        double fraction = best;
        if (![trace traceFrom:a to:b fraction:&fraction] || (found && fraction >= best)) continue;
        best = fraction;
        *part = p;
        found = YES;
    }
    if (found) *point = a + (b - a) * (float)best;
    return found;
}

@end
