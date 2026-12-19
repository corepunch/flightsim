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
IOS_FLAGS := -isysroot "$(IOS_SYSROOT)" -arch $(IOS_ARCH) $(IOS_DEPLOY) -fobjc-arc -O2 -g -Wall -Wno-unused-function -Wno-deprecated-declarations $(if $(filter HarborDistrict,$(GAME_ID)),-I$(IOS_BUILD)/game)
IOS_FRAMEWORKS := UIKit SceneKit SpriteKit Metal MetalKit CoreGraphics CoreText QuartzCore ImageIO GameController AVFoundation $(CAMPAIGN_FRAMEWORKS)
$(eval $(call buildings_library,$(IOS_BUILD),$(IOS_CC),$(IOS_FLAGS),Makefile Tools/iOS.mk))
IOS_BUILDINGS := $(if $(USES_BUILDINGS),$(IOS_BUILD)/libLibertyBuildings.a)
IOS_ENGINE_SOURCES := $(filter-out %/FXRecorder.m %/ShipPreview.m %/Input.m %/GameView.m %/main.m,$(ENGINE_SOURCES))
IOS_REGISTRATION := $(IOS_BUILD)/Packages.m
IOS_ENGINE_OBJECTS := $(addprefix $(IOS_BUILD)/engine/,$(addsuffix .o,$(IOS_ENGINE_SOURCES) $(call package_engine_sources,$(PACKAGES)))) \
	$(IOS_BUILD)/engine/Packages.m.o
IOS_MODULE_OBJECTS := $(addprefix $(IOS_BUILD)/module/,$(addsuffix .o,$(MODULE_SOURCES) $(call package_game_sources,$(PACKAGES))))
ios_game_objects = $(addprefix $(IOS_BUILD)/game/$(1)/,$(addsuffix .o,$(wildcard $(call game_dir,$(1))/Game/*.m)))
IOS_GAME_OBJECTS := $(foreach g,$(MODULE_GAMES),$(call ios_game_objects,$(g)))

ios_swift_target_iphoneos := ios$(IOS_MIN)
ios_swift_target_iphonesimulator := ios$(IOS_MIN)-simulator
ios_swift_target_appletvos := tvos$(IOS_MIN)
ios_swift_target_appletvsimulator := tvos$(IOS_MIN)-simulator
IOS_SWIFT := xcrun --sdk $(IOS_PLATFORM) swiftc -sdk "$(IOS_SYSROOT)" -target $(IOS_ARCH)-apple-$(ios_swift_target_$(IOS_PLATFORM))
IOS_SWIFT_OBJECT := $(if $(call swift_sources,$(GAME_ID)),$(IOS_BUILD)/game/$(GAME_ID)-swift.o)
IOS_SWIFT_HEADER := $(if $(call swift_sources,$(GAME_ID)),$(IOS_BUILD)/game/$(GAME_ID)-Swift.h)

.PHONY: ios
ios: $(IOS_BUILD)/KestrelFrontier

$(IOS_BUILD)/KestrelFrontier: $(IOS_ENGINE_OBJECTS) $(IOS_MODULE_OBJECTS) $(IOS_GAME_OBJECTS) $(IOS_SWIFT_OBJECT) $(IOS_BUILDINGS) $(MANIFESTS) Makefile Tools/iOS.mk
	@printf '  Linking %s (%s)\n' '$(@F)' '$(IOS_PLATFORM)'
	@$(if $(IOS_SWIFT_OBJECT),$(IOS_SWIFT),$(IOS_CC) $(IOS_FLAGS)) $(IOS_ENGINE_OBJECTS) $(IOS_MODULE_OBJECTS) $(IOS_GAME_OBJECTS) $(IOS_SWIFT_OBJECT) $(IOS_BUILDINGS) $(addprefix -framework ,$(IOS_FRAMEWORKS)) -o "$@"

$(IOS_BUILD)/game/$(GAME_ID)-swift.o: $(call swift_sources,$(GAME_ID)) $(call swift_headers,$(GAME_ID)) Sources/Shared/Shared.h Sources/World/World.h Makefile Tools/iOS.mk $(TOOLCHAIN) $(if $(wildcard $(IOS_SWIFT_HEADER)),,FORCE)
	@printf '  Compiling Swift game %s (%s)\n' '$(GAME_ID)' '$(IOS_PLATFORM)'
	@mkdir -p "$(@D)"
	@$(IOS_SWIFT) -O -whole-module-optimization -parse-as-library -module-name $(GAME_ID) \
		$(call swift_bridge,$(GAME_ID)) -emit-module-path "$(@D)/$(GAME_ID).swiftmodule" \
		-emit-objc-header-path "$(IOS_SWIFT_HEADER)" -c $(call swift_sources,$(GAME_ID)) -o "$@.tmp"
	@mv "$@.tmp" "$@"

ifeq ($(GAME_ID),HarborDistrict)
$(IOS_BUILD)/engine/Games/harbor-district/Native/HarborMode.m.o: $(IOS_SWIFT_OBJECT)
endif

$(IOS_REGISTRATION): FORCE
	@Tools/packages.py register "$@" $(GAME_ID)

$(IOS_BUILD)/engine/Packages.m.o: $(IOS_REGISTRATION) Makefile Tools/iOS.mk
	@mkdir -p "$(@D)"
	@$(IOS_CC) $(IOS_FLAGS) $(ENGINE_FLAGS) -include Sources/Prefix.h -MMD -MP -c "$<" -o "$@"

$(IOS_BUILD)/engine/%.m.o: %.m Makefile Tools/iOS.mk
	@mkdir -p "$(@D)"
	@$(IOS_CC) $(IOS_FLAGS) $(ENGINE_FLAGS) -include Sources/Prefix.h -MMD -MP -c "$<" -o "$@"

$(IOS_BUILD)/engine/%.c.o: %.c Makefile Tools/iOS.mk
	@mkdir -p "$(@D)"
	@$(IOS_CC) $(IOS_FLAGS) -MMD -MP -c "$<" -o "$@"

$(IOS_BUILD)/module/%.m.o: %.m Makefile Tools/iOS.mk
	@mkdir -p "$(@D)"
	@$(IOS_CC) $(IOS_FLAGS) $(MODULE_FLAGS) -MMD -MP -c "$<" -o "$@"

define ios_game_module
$(IOS_BUILD)/game/$(1)/%.m.o: %.m $(call game_dir,$(1))/Game/Prefix.h Makefile Tools/iOS.mk
	@mkdir -p "$$(@D)"
	@$$(IOS_CC) $$(IOS_FLAGS) $$(call game_flags,$(1)) -include $(call game_dir,$(1))/Game/Prefix.h -MMD -MP -c "$$<" -o "$$@"
endef
$(foreach game,$(MODULE_GAMES),$(eval $(call ios_game_module,$(game))))

-include $(addsuffix .d,$(basename $(IOS_ENGINE_OBJECTS) $(IOS_MODULE_OBJECTS) $(IOS_GAME_OBJECTS)))
