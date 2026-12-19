#pragma once

#import "SimulationBridge.h"
#import "../../../plugins/city/render/Bridge.h"

FOUNDATION_EXPORT NSString * _Nonnull L10n(NSString * _Nonnull key);
static inline NSString * _Nonnull L10nString(NSString * _Nonnull key) { return L10n(key); }
