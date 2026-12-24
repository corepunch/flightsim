#import "Harbor.h"

@implementation HNavigationGuide {
    id<HNavigation> _navigation;
    simd_float3 _lastStart,_lastDestination;
    float _lastYaw;
    BOOL _wasDriving,_valid;
}
- (instancetype)initWithNavigation:(id<HNavigation>)navigation {
    if((self=[super init]))_navigation=navigation;
    return self;
}
- (void)updateFrom:(simd_float3)start yaw:(float)yaw driving:(BOOL)driving
                to:(simd_float3)destination active:(BOOL)active personal:(BOOL)personal {
    // Hidden search or a completed mission must invalidate its old route even
    // if the camera/player has not moved at all. Personal pins remain separate.
    _hasDestination=active;
    if(!active){_route=nil;_district=nil;_personal=NO;_valid=NO;return;}
    if(!isfinite(destination.y)){
        // A pin in water with no physical deck is still a valid marker, not
        // a road destination. Clear its previous line immediately.
        _route=nil;_district=[_navigation districtAt:(simd_float2){destination.x,destination.z}];_personal=personal;_valid=NO;return;
    }
    float destinationThreshold=personal?.01f:4;
    BOOL changed=!_valid||_personal!=personal||driving!=_wasDriving||
        simd_distance(start,_lastStart)>=8||fabsf(start.y-_lastStart.y)>=1.2f||
        simd_distance(destination,_lastDestination)>=destinationThreshold||
        (driving&&cosf(yaw-_lastYaw)<.5f);
    _personal=personal;
    if(!changed)return;
    _lastStart=start;_lastDestination=destination;_lastYaw=yaw;_wasDriving=driving;_valid=YES;
    _district=[_navigation districtAt:(simd_float2){destination.x,destination.z}];
    _route=[_navigation routeFrom:start yaw:driving?@(yaw):nil to:destination allowOtherDestinationLevel:personal];
}
@end
