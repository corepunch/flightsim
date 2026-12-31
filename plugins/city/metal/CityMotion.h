#pragma once
#import "../native/CityNative.h"

@protocol MTLDevice, MTLTexture;
NS_ASSUME_NONNULL_BEGIN

// MARK: - City transit motion

@class LCCityMap;
static inline simd_float3 LCAtHeight(simd_float2 p,float y) { return (simd_float3){p.x,y,p.y}; }
static inline simd_float2 LCJSONRenderPoint(NSArray *p) { return (simd_float2){[p[0] floatValue],[p[1] floatValue]}; }
static inline simd_float2 LCFloor2(simd_float2 v) { return (simd_float2){floorf(v.x),floorf(v.y)}; }

typedef struct { simd_float2 center, along, half; float underside; } LCRailCover;

@interface LCRailClearance : NSObject
- (instancetype)initWithCovers:(NSData *)covers;
- (simd_float3)fit:(simd_float3)focus boom:(simd_float3)boom;
@end

NSData *LCBuildFloorPanGrid(NSData *poses);
id<MTLTexture> LCNewFloorPanTexture(id<MTLDevice> device, NSData *grid);

typedef struct { simd_float2 center,travel; } RailTruckPose;

@interface LCRailTrack : NSObject
@property(nonatomic,readonly) NSData *pointsData,*stationData;
@property(nonatomic,readonly) float length;
- (instancetype)initWithPoints:(NSArray *)points halfGauge:(float)halfGauge;
- (simd_float2)point:(float)station;
- (simd_float2)head:(float)station side:(int)side;
- (RailTruckPose)truck:(float)station axleSpacing:(float)spacing;
@end

typedef struct {
    float pitch, axleSpacing, halfGauge, firstBogie, lastBogie;
} LCRailCoachMotion;

typedef struct {
    float speed, phase, spacing;
} LCRailSchedule;

typedef struct {
    simd_float2 center;
    float yaw;
    RailTruckPose trucks[2];
} LCRailCarPose;

LCRailSchedule LCRailScheduleForTrack(NSDictionary *track);
NSUInteger LCRailCarCount(LCRailTrack *path,LCRailSchedule schedule);
float LCRailLeadingStation(LCRailSchedule schedule,float time);
BOOL LCRailPose(LCRailTrack *path,LCRailCoachMotion shape,LCRailSchedule schedule,float leading,NSUInteger car,LCRailCarPose *pose);
BOOL LCGarageVisible(simd_float3 eye,simd_float3 origin);

// Local Metal pack, little-endian IEEE-754, with no pointer-sized fields.
// Sections follow the header in this order: parts, bindings, rail covers.
#define LC_METAL_MOTION_FILE @"motion.bin"
enum { LCMetalMotionMagic=0x4d4d434c, LCMetalMotionVersion=1 };
enum { LCMetalRailPart, LCMetalGarageShell, LCMetalGarageShutter };

typedef struct {
    uint32_t magic, version, partCount, bindingCount, coverCount, garageCount;
    LCRailCoachMotion coach;
    uint32_t reserved;
} LCMetalMotionHeader;

typedef struct { float inverse[4][3]; } LCMetalMotionPart;
typedef struct { uint32_t item; uint16_t index, kind; } LCMetalMotionBinding;

_Static_assert(sizeof(LCMetalMotionHeader)==48 && sizeof(LCMetalMotionPart)==48 &&
               sizeof(LCMetalMotionBinding)==8 && sizeof(LCRailCover)==32,"City motion pack ABI");

@interface LCMetalMotion : NSObject
- (nullable instancetype)initWithDirectory:(NSString *)directory city:(LCCityMap *)city gates:(NSArray<id<HCityGate>> *)gates;
- (void)updateEye:(simd_float3)eye time:(float)time;
- (BOOL)resolveItem:(uint32_t)index model:(simd_float4x4 *)model shutter:(simd_float2 *)shutter;
- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom;
@end
NS_ASSUME_NONNULL_END
