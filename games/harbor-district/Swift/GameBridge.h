#pragma once

#import "SimulationBridge.h"
#import "RailAO.h"
#import "../../../plugins/buildings/scene-kit/Bridge.h"
#import "../../../plugins/buildings/src/LCRollingShutter.h"
#import "../../../sources/render/SkyPanorama.h"
#import "../../../sources/world/World.h"

FOUNDATION_EXPORT NSString * _Nonnull L10n(NSString * _Nonnull key);
static inline NSString * _Nonnull L10nString(NSString * _Nonnull key) { return L10n(key); }
