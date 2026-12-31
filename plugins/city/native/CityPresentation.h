#pragma once
#import "CityNative.h"

@class SCNNode, SCNScene, WorldScene;
NS_ASSUME_NONNULL_BEGIN

// MARK: - Presentation

typedef struct { simd_float4x4 pose; simd_float3 center; simd_float2 extent; } LCShadePan;
enum { HCityHeadlightCount=2 };
// Select the process-wide city budget before creating presentation assets.
// Tools without a game manifest keep the full range unless explicitly overridden.
float HCityConfigureView(NSDictionary * _Nullable presentation);
@protocol LCActorSource;
@protocol HCityPresentation <NSObject>
@property(nonatomic,readonly) float nightLighting,viewDistance;
// World-space direction of the current sun rays, or zero when shadows are off.
@property(nonatomic,readonly) simd_float3 shadowDirection;
- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom;
- (void)setHeadlightSockets:(const simd_float3 * _Nullable)points direction:(simd_float3)direction strength:(float)strength;
// Borrow a contiguous array of LCShadePan for the duration of this update.
- (void)updateCamera:(nullable SCNNode *)camera viewport:(CGSize)size time:(float)time floorPans:(NSData *)pans;
@optional
- (void)setActorSource:(id<LCActorSource>)source;
- (void)setStreetCamera:(simd_float4x4)eye verticalFOV:(float)degrees;
@end
id<HCityPresentation> _Nullable HCityPresentationCreate(id<HCity> map, SCNScene * _Nullable scene, SCNNode * _Nullable parent, WorldScene *worldScene, NSArray *gates);
// Scene inspectors link an offline SceneKit city. It registers itself here
// and serves worlds without a native pass. Games never link one.
typedef id<HCityPresentation> _Nullable (*HCityPresentationFactory)(id<HCity> map, SCNScene * _Nullable scene, SCNNode * _Nullable parent, WorldScene *worldScene, NSArray *gates);
void HCityPresentationSetSceneFactory(HCityPresentationFactory factory);

// MARK: - City chart

NSData * _Nullable HCityChartData(id<HCity> map);
BOOL HCityChartTriangles(NSData *data, simd_float2 span, CGRect window,
                         void (^draw)(uint32_t rgb, const simd_float2 *vertices, NSUInteger count));
BOOL HCityDrawChart(NSData *data, simd_float2 span, CGRect window, void (^ _Nullable draw)(uint32_t rgb, CGPathRef path));
BOOL HCityReadChart(id<HCity> map, void (^ _Nullable draw)(uint32_t rgb, CGPathRef path));

// MARK: - City view demand

// Read once for the lifetime of a presentation process. Short views also
// bound ordinary material rasters and shadow resolution. Land-cover samples,
// cropped images, model UVs and the immutable survey keep their source scale.
float LCCityViewDistance(void);
static inline BOOL LCCompactView(float metres) { return metres<=125; }

// Physical map/collision does not use this visual demand window. Base and
// detail are the existing scene rings; prefetch is their one-cell halo.
typedef NS_OPTIONS(uint8_t, LCCityStreamDemand) {
    LCStreamBase=1, LCStreamDetail=2, LCStreamPrefetchBase=4, LCStreamPrefetchDetail=8,
};
static inline LCCityStreamDemand LCCityStreamDemandAt(simd_int2 offset) {
    simd_float2 d=__builtin_convertvector(offset,simd_float2);
    float radius=simd_length_squared(d);
    float next=simd_length_squared(simd_max((simd_float2){0},simd_abs(d)-1));
    if(radius>43) return next<=43 ? LCStreamPrefetchBase : 0;
    if(radius<=8) return LCStreamBase|LCStreamDetail;
    return LCStreamBase|(next<=8 ? LCStreamPrefetchDetail : 0);
}

// A cell is 100 metres wide. The nearest point in an offset cell can
// touch the edge of the current one. Keep everything inside the fog end
// from *any* camera position in this cell, and one prefetch ring beyond.
static inline LCCityStreamDemand LCCityDemandForView(simd_int2 offset,float metres) {
    if(metres>=525)return LCCityStreamDemandAt(offset);
    simd_float2 d=simd_abs(__builtin_convertvector(offset,simd_float2));
    float cells=metres/100.f;
    float minDistance=simd_length_squared(simd_max((simd_float2){0},d-1));
    float adjacent=simd_length_squared(simd_max((simd_float2){0},d-2));
    if(minDistance>=cells*cells){
        if(adjacent>=cells*cells)return 0;
        // At the smallest setting even detail cells touch the outer
        // edge. Queue their detail together with the base for the next hop.
        return LCStreamPrefetchBase|(metres<=100 ? LCStreamPrefetchDetail : 0);
    }
    float detail=metres<=200?1:2;
    float axis=fmaxf(d.x,d.y);
    return LCStreamBase|(axis<=detail?LCStreamDetail:axis<=detail+1?LCStreamPrefetchDetail:0);
}

NS_ASSUME_NONNULL_END
