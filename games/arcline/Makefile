.DEFAULT_GOAL := ios-build
.DELETE_ON_ERROR:

PYTHON ?= python3
BUILD_DIR ?= $(CURDIR)/build/ios
IOS_MIN := 16.0
IOS_ARCH = $(if $(filter iphoneos appletvos,$(IOS_SDK)),arm64,$(shell uname -m))
IOS_OUT = $(BUILD_DIR)/$(IOS_SDK)-$(IOS_ARCH)
IOS_APP = $(IOS_OUT)/Racing.app
.PHONY: ios-build ios-simulator tvos-build tvos-simulator iphone ipad ios-devices ios-app objc-check
ios-build:
	@$(MAKE) ios-app IOS_SDK=iphoneos

ios-simulator:
	@$(MAKE) ios-app IOS_SDK=iphonesimulator

tvos-build:
	@$(MAKE) ios-app IOS_SDK=appletvos BUILD_DIR="$(CURDIR)/build/tvos"

tvos-simulator:
	@$(MAKE) ios-app IOS_SDK=appletvsimulator BUILD_DIR="$(CURDIR)/build/tvos"

# These opt-in targets sign a copy and install it to a paired device.
# Normal builds stay unsigned and never invoke signing or publication.
iphone ipad: ios-build
	@$(PYTHON) tools/deploy-ios.py "$@" "$(BUILD_DIR)/iphoneos-arm64/Racing.app"

# Use the same game registration, host, engine objects and linker as every other game.
objc-check:
	@$(MAKE) -C ../.. ios GAME=arcline IOS_PLATFORM=iphonesimulator

ios-devices:
	@xcrun devicectl list devices --timeout 15

ios-app:
	@$(MAKE) -C ../.. ios GAME=arcline IOS_PLATFORM=$(IOS_SDK)
	@$(PYTHON) tools/package-ios.py "$(IOS_SDK)" "$(IOS_MIN)" \
		"../../build/$(if $(filter appletv%,$(IOS_SDK)),tvOS,iOS)/$(IOS_SDK)-$(IOS_ARCH)/Arcline$(if $(filter 1,$(ARC_LIVE_CAPTURE)),/capture)/KestrelFrontier" "$(IOS_APP)"
