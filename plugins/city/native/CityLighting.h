#pragma once
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#include "../render/CityWeather.h"

#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
typedef NSColor LCPaint;
#else
#import <UIKit/UIKit.h>
typedef UIColor LCPaint;
#endif

LCPaint *LCCityPaint(uint32_t rgb, CGFloat alpha);

// MARK: - Time of day
typedef struct { simd_float3 scale,horizonLift; } LCSkyGrade;
typedef struct {
    float hour,ambient,sun,fill,street,reflection,windows;
    simd_float3 ambientColor,sunColor,fillColor;
    LCSkyGrade sky;
    float fogStart,fogEnd,fogExponent,sunPitch,sunYaw,fillYaw;
} LCDayState;
LCDayState LCCityDayState(float hour);
LCDayState LCCityWeatherDayState(LCDayState day,LCWeatherState weather);
simd_float3 LCGradeSkyColor(LCSkyGrade grade,simd_float3 rgb,float horizonWeight);

@class LCCityMap;
// MARK: - City daylight
// Lighting and weather are shared by the live renderer and the offline cooker.
@interface LCCityLighting : NSObject {
    SCNScene *_scene;
    SCNNode *_ambient,*_sun,*_fill;
    simd_float3 _horizonRGB,_overcastHorizonRGB;
    LCDayState _day;
    LCWeatherState _weather;
}
- (instancetype)initWithCity:(LCCityMap *)city scene:(SCNScene *)scene parent:(SCNNode *)parent
                    skyTile:(NSURL * __autoreleasing *)skyTile;
- (BOOL)updateClock:(float)time initial:(BOOL)initial;
@property(nonatomic,readonly) float nightLighting,viewDistance,shadowOpacity;
@property(nonatomic,readonly) simd_float3 shadowDirection;
@end
