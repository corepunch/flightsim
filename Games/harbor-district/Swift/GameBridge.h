#pragma once

#import "SimulationBridge.h"
#import "RailAO.h"
#import "../../../Plugins/Buildings/SceneKit/Bridge.h"
#import "../../../Plugins/Buildings/src/LCRollingShutter.h"
#import "../../../Sources/Render/SkyPanorama.h"
#import "../../../Sources/World/World.h"

FOUNDATION_EXPORT NSString * _Nonnull L10n(NSString * _Nonnull key);
static inline NSString * _Nonnull L10nString(NSString * _Nonnull key) { return L10n(key); }
