# Build the mobile executable for one game (GAME, default kestrel-frontier): the
# same game chain and package selection as the Mac app.
IOS_PLATFORM ?= iphonesimulator
IOS_MIN := 16.0
IOS_DEVICE_SDKS := iphoneos appletvos
TVOS_SDKS := appletvos appletvsimulator
IOS_ARCH := $(if $(filter $(IOS_DEVICE_SDKS),$(IOS_PLATFORM)),arm64,$(shell uname -m))
IOS_BUILD := build/$(if $(filter $(TVOS_SDKS),$(IOS_PLATFORM)),tvOS,iOS)/$(IOS_PLATFORM)-$(IOS_ARCH)$(GAME_SUFFIX)
IOS_CC := xcrun --sdk $(IOS_PLATFORM) clang
IOS_SYSROOT := $(shell xcrun --sdk $(IOS_PLATFORM) --show-sdk-path)
ios_deploy_iphoneos := -miphoneos-version-min
ios_deploy_iphonesimulator := -mios-simulator-version-min
ios_deploy_appletvos := -mtvos-version-min
ios_deploy_appletvsimulator := -mtvos-simulator-version-min
IOS_DEPLOY := $(ios_deploy_$(IOS_PLATFORM))=$(IOS_MIN)
IOS_FLAGS := -isysroot "$(IOS_SYSROOT)" -arch $(IOS_ARCH) $(IOS_DEPLOY) -fobjc-arc -O2 -g -Wall -Wno-unused-function -Wno-deprecated-declarations
# UIKit games compile against their own sibling headers and the engine contracts.
ifeq ($(GAME_ID),Arcline)
ARC_LIVE_CAPTURE ?= 0
ENGINE_FLAGS += -Isources/net/packet-core -Isources/shared/shop-core -Isources/shared/screen-tree
IOS_RACE_FRAMEWORKS := Network
# A capture build must not reuse release objects (or vice versa).
IOS_BUILD := $(IOS_BUILD)$(if $(filter 1,$(ARC_LIVE_CAPTURE)),/capture)
IOS_FLAGS += -fmodules -fmodules-cache-path=$(IOS_BUILD)/modules -DARCLINE_LIVE_CAPTURE=$(ARC_LIVE_CAPTURE)
endif
IOS_CAPTURE_FRAMEWORKS := $(if $(filter capture,$(PACKAGES)),CoreMedia CoreVideo)
IOS_FRAMEWORKS := $(IOS_RACE_FRAMEWORKS) $(IOS_CAPTURE_FRAMEWORKS) UIKit SceneKit SpriteKit Metal MetalKit CoreGraphics CoreText QuartzCore ImageIO GameController AVFoundation $(CAMPAIGN_FRAMEWORKS) $(if $(filter city,$(PACKAGES)),Accelerate)
$(eval $(call buildings_library,$(IOS_BUILD),$(IOS_CC),$(IOS_FLAGS),Makefile tools/iOS.mk))
IOS_BUILDINGS := $(if $(USES_BUILDINGS),$(IOS_BUILD)/libLibertyBuildings.a)
IOS_ENGINE_SOURCES := $(filter-out %/FXRecorder.m %/ShipPreview.m %/Input.m %/GameView.m %/main.m,$(ENGINE_SOURCES))
IOS_REGISTRATION := $(IOS_BUILD)/Packages.m
IOS_ENGINE_OBJECTS := $(addprefix $(IOS_BUILD)/engine/,$(addsuffix .o,$(IOS_ENGINE_SOURCES) $(call package_engine_sources,$(PACKAGES)))) \
	$(IOS_BUILD)/engine/Packages.m.o
IOS_MODULE_OBJECTS := $(addprefix $(IOS_BUILD)/module/,$(addsuffix .o,$(MODULE_SOURCES) $(call package_game_sources,$(PACKAGES))))
ios_game_objects = $(addprefix $(IOS_BUILD)/game/$(1)/,$(addsuffix .o,$(wildcard $(call game_dir,$(1))/game/*.m)))
IOS_GAME_OBJECTS := $(foreach g,$(MODULE_GAMES),$(call ios_game_objects,$(g)))

.PHONY: ios
ios: $(IOS_BUILD)/KestrelFrontier

$(IOS_BUILD)/KestrelFrontier: $(IOS_ENGINE_OBJECTS) $(IOS_MODULE_OBJECTS) $(IOS_GAME_OBJECTS) $(IOS_BUILDINGS) $(UI_DIRS) $(MANIFESTS) Makefile tools/iOS.mk
	@printf '  Linking %s (%s)\n' '$(@F)' '$(IOS_PLATFORM)'
	@$(IOS_CC) $(IOS_FLAGS) $(IOS_ENGINE_OBJECTS) $(IOS_MODULE_OBJECTS) $(IOS_GAME_OBJECTS) $(IOS_BUILDINGS) $(addprefix -framework ,$(IOS_FRAMEWORKS)) -o "$@"

$(IOS_REGISTRATION): FORCE
	@tools/packages.py register "$@" $(GAME_ID)

$(IOS_BUILD)/engine/Packages.m.o: $(IOS_REGISTRATION) Makefile tools/iOS.mk
	@mkdir -p "$(@D)"
	@$(IOS_CC) $(IOS_FLAGS) $(ENGINE_FLAGS) -include sources/Prefix.h -MMD -MP -c "$<" -o "$@"

$(IOS_BUILD)/engine/%.m.o: %.m Makefile tools/iOS.mk
	@mkdir -p "$(@D)"
	@$(IOS_CC) $(IOS_FLAGS) $(ENGINE_FLAGS) -include sources/Prefix.h -MMD -MP -c "$<" -o "$@"

$(IOS_BUILD)/engine/%.c.o: %.c Makefile tools/iOS.mk
	@mkdir -p "$(@D)"
	@$(IOS_CC) $(IOS_FLAGS) -MMD -MP -c "$<" -o "$@"

$(IOS_BUILD)/module/%.m.o: %.m Makefile tools/iOS.mk
	@mkdir -p "$(@D)"
	@$(IOS_CC) $(IOS_FLAGS) $(MODULE_FLAGS) -MMD -MP -c "$<" -o "$@"

$(IOS_BUILD)/module/%.c.o: %.c Makefile tools/iOS.mk
	@mkdir -p "$(@D)"
	@$(IOS_CC) $(IOS_FLAGS) $(MODULE_FLAGS) -MMD -MP -c "$<" -o "$@"

define ios_game_module
$(IOS_BUILD)/game/$(1)/%.m.o: %.m $(call game_dir,$(1))/game/Prefix.h Makefile tools/iOS.mk
	@mkdir -p "$$(@D)"
	@$$(IOS_CC) $$(IOS_FLAGS) $$(call game_flags,$(1)) -include $(call game_dir,$(1))/game/Prefix.h -MMD -MP -c "$$<" -o "$$@"
endef
$(foreach game,$(MODULE_GAMES),$(eval $(call ios_game_module,$(game))))

-include $(addsuffix .d,$(basename $(IOS_ENGINE_OBJECTS) $(IOS_MODULE_OBJECTS) $(IOS_GAME_OBJECTS)))
