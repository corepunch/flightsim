#pragma once
#import <TargetConditionals.h>

#if defined(COLD_RETURN_DEVICE_DEVELOPMENT) && (!TARGET_OS_IOS || TARGET_OS_SIMULATOR)
#error The dedicated Cold Return development binary must target a physical iPhone.
#endif

#if TARGET_OS_OSX || (TARGET_OS_IOS && (TARGET_OS_SIMULATOR || defined(COLD_RETURN_DEVICE_DEVELOPMENT)))
#define BREACH_STUDY_ENABLED 1
#endif
