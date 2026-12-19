# Native build rules. build.sh packages and signs these outputs.
.DEFAULT_GOAL := all
.DELETE_ON_ERROR:

# GAME and run-* use the source folder. The bundle and native modules use its ID.
GAME ?= kestrel-frontier
resolve = $(strip $(shell Tools/packages.py $(1) $(2) || echo :manifest-error:))
checked = $(if $(filter :manifest-error:,$(1)),$(error Could not resolve $(GAME)'s build manifest),$(1))
GAME_PATHS := $(call checked,$(call resolve,games))
game_dir = $(patsubst $(1)=%,%,$(filter $(1)=%,$(GAME_PATHS)))
DISCOVERED_GAMES := $(notdir $(GAME_PATHS))
GAME_ID := $(patsubst %=Games/$(GAME),%,$(filter %=Games/$(GAME),$(GAME_PATHS)))
ifeq ($(GAME_ID),)
$(error Unknown GAME '$(GAME)'. Choose one of $(DISCOVERED_GAMES))
endif

GAME_SUFFIX := $(if $(filter-out KestrelFrontier,$(GAME_ID)),/$(GAME_ID))
NATIVE := build/Native$(GAME_SUFFIX)
TOOLCHAIN := $(NATIVE)/toolchain
# The Mac app ships for Apple silicon only.
COMMON_FLAGS := -arch arm64 -fobjc-arc -O2 -g -Wall -Wno-unused-function -mmacosx-version-min=13.0
ENGINE_DIRS := $(filter-out Sources/Shared/,$(wildcard Sources/*/))
include Plugins/Buildings/Buildings.mk
$(eval $(call buildings_library,$(NATIVE),clang,$(COMMON_FLAGS),$(TOOLCHAIN) Makefile))
MAC_BUILDINGS = $(if $(USES_BUILDINGS),$(NATIVE)/libLibertyBuildings.a)

# Each product links just the selected game, its bases and their packages.
MANIFESTS := $(wildcard Games/*/game.json Plugins/*/package.json)
RUN_TARGETS := $(addprefix run-,$(DISCOVERED_GAMES))
GAMES := $(call checked,$(call resolve,chain,$(GAME_ID)))
GAME_DIRS := $(foreach g,$(GAMES),$(call game_dir,$(g)))
# A package's Game/ folder runs on the server: it gets the game modules'
# flags. The rest of the package (Client/, Render/, UI/) is engine code.
package_dirs = $(foreach p,$(1),Plugins/$(p) $(addprefix Plugins/$(p)/,Game Client Render UI App))
package_sources = $(wildcard $(foreach d,$(call package_dirs,$(1)),$(d)/*.m $(d)/*.c))
package_game_sources = $(filter $(addprefix Plugins/,$(addsuffix /Game/%,$(1))),$(call package_sources,$(1)))
package_engine_sources = $(filter-out $(call package_game_sources,$(1)),$(call package_sources,$(1)))
PACKAGES := $(call checked,$(call resolve,folders,$(GAME_ID)))
USES_BUILDINGS := $(filter Buildings,$(PACKAGES))

# Some packages own whole engine subsystems. Keep their public headers on the
# shared include path, but only link the implementations requested by the game.
Flight_engine := Sources/Shared/ShipMove.c $(wildcard Sources/Client/*.m) Sources/Server/Server.m
Campaign_engine := $(wildcard Sources/Story/*.m Sources/Shop/*.m) \
    $(addprefix Sources/App/,CampaignHost.m CampaignLaunch.m GameCenter.m GameCenterMatch.m CloudSaves.m KestrelStore.m StoreRating.m StoreReceipt.m) \
    $(addprefix Sources/UI/,Briefing.m FrontEnd.m Hangar.m HangarShelf.m LANGame.m Loading.m MainMenu.m PauseMenu.m ServerBrowser.m)
Mission_game := $(wildcard Sources/Mission/*.m)
Terrain_engine := $(buildings)/Flight/FlightBuildings.m
CORE_SOURCES := $(filter-out $(Flight_engine) $(Campaign_engine) $(Mission_game),$(wildcard Sources/*/*.m Sources/Shared/*.c))
ENGINE_SOURCES := $(CORE_SOURCES) $(foreach p,$(PACKAGES),$($(p)_engine)) \
    $(wildcard $(addsuffix /Native/*.m,$(GAME_DIRS)))
MODULE_SOURCES := $(foreach p,$(PACKAGES),$($(p)_game))
CAMPAIGN_FRAMEWORKS := $(if $(filter Campaign,$(PACKAGES)),GameKit StoreKit)
PACKAGE_INCLUDES := $(addprefix -IPlugins/,$(PACKAGES))
# Every game with a module, and the game whose module a game runs (its own, else its base's).
MODULE_GAMES := $(call checked,$(call resolve,modules,$(GAME_ID)))
game_flags = -ISources/Shared -ISources/Mission $(PACKAGE_INCLUDES) -I$(call game_dir,$(1))/Game
MODULE_FLAGS := -ISources/Shared -ISources/Mission $(PACKAGE_INCLUDES)

ENGINE_FLAGS := -ISources/Shared $(addprefix -I,$(ENGINE_DIRS)) $(PACKAGE_INCLUDES) $(if $(filter HarborDistrict,$(GAME_ID)),-I$(NATIVE)/games)
ENGINE_PCH := $(NATIVE)/engine.pch
ENGINE_FRAMEWORKS := Cocoa SceneKit SpriteKit Metal MetalKit CoreGraphics CoreText QuartzCore IOKit Carbon ImageIO AVFoundation CoreMedia CoreVideo GameController $(CAMPAIGN_FRAMEWORKS)
REGISTRATION := $(NATIVE)/Packages.m
ENGINE_OBJECTS := $(addprefix $(NATIVE)/engine/,$(addsuffix .o,$(ENGINE_SOURCES) $(call package_engine_sources,$(PACKAGES)))) \
	$(NATIVE)/engine/Packages.m.o
MODULE_OBJECTS := $(addprefix $(NATIVE)/module/,$(addsuffix .o,$(MODULE_SOURCES) $(call package_game_sources,$(PACKAGES))))
game_objects = $(addprefix $(NATIVE)/games/$(1)/,$(addsuffix .o,$(wildcard $(call game_dir,$(1))/Game/*.m)))
GAME_OBJECTS := $(foreach g,$(MODULE_GAMES),$(call game_objects,$(g)))
# Keep the prefix header and its dependency file tied to the source directory.
game_pch = $(NATIVE)/games/$(notdir $(call game_dir,$(1))).pch
GAME_PCHS := $(foreach g,$(MODULE_GAMES),$(call game_pch,$(g)))
swift_dirs = $(patsubst %/,%,$(wildcard $(call game_dir,$(1))/Swift $(call game_dir,$(1))/Swift/*/)) $(if $(and $(USES_BUILDINGS),$(wildcard $(call game_dir,$(1))/Swift)),$(buildings)/src $(buildings)/SceneKit)
swift_sources = $(wildcard $(addsuffix /*.swift,$(call swift_dirs,$(1))))
swift_headers = $(wildcard $(addsuffix /*.h,$(call swift_dirs,$(1)))) $(if $(filter HarborDistrict,$(1)),Sources/Render/SkyPanorama.h)
swift_bridge = $(if $(wildcard $(call game_dir,$(1))/Swift/GameBridge.h),-import-objc-header $(call game_dir,$(1))/Swift/GameBridge.h)
MAC_SWIFT_OBJECT := $(if $(call swift_sources,$(GAME_ID)),$(NATIVE)/games/lib$(GAME_ID).a)
MAC_SWIFT_HEADER := $(if $(call swift_sources,$(GAME_ID)),$(NATIVE)/games/$(GAME_ID)-Swift.h)
MAC_SWIFT := xcrun --sdk macosx swiftc -sdk "$(shell xcrun --sdk macosx --show-sdk-path)" -target arm64-apple-macos13.0
MAC_LAUNCHER := $(if $(filter HarborDistrict,$(GAME_ID)),$(NATIVE)/LaunchHarborDistrict)

.PHONY: all FORCE
all: $(ENGINE_PCH) $(GAME_PCHS) $(NATIVE)/KestrelFrontier $(MAC_LAUNCHER)

# Reuse objects only while the selected compiler and SDK match.
$(TOOLCHAIN): FORCE
	@mkdir -p "$(@D)"
	@{ clang --version && xcrun --show-sdk-path $(if $(MAC_SWIFT_OBJECT),&& swiftc --version 2>&1); } > "$@.tmp"
	@if cmp -s "$@.tmp" "$@"; then rm "$@.tmp"; else mv "$@.tmp" "$@"; fi

# Rewritten only when the resolved packages change.
$(REGISTRATION): FORCE
	@Tools/packages.py register "$@" $(GAMES)

# Source directories also trigger relinking when a file or directory is removed.
$(NATIVE)/KestrelFrontier: $(ENGINE_OBJECTS) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_SWIFT_OBJECT) $(MAC_BUILDINGS) Sources Sources/Shared $(ENGINE_DIRS) Plugins $(MANIFESTS) Makefile
	@printf '  Linking %s\n' '$(@F)'
	@$(if $(MAC_SWIFT_OBJECT),$(MAC_SWIFT),clang $(COMMON_FLAGS)) $(ENGINE_OBJECTS) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_SWIFT_OBJECT) $(MAC_BUILDINGS) $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@.tmp"
	@mv "$@.tmp" "$@"

# Keep the module intact for Swift dependency tracking. The driver batches
# changed files, then archives exactly the current source list for the linker.
$(NATIVE)/games/lib$(GAME_ID).a: $(call swift_sources,$(GAME_ID)) $(call swift_headers,$(GAME_ID)) $(call swift_dirs,$(GAME_ID)) Sources/Shared/Shared.h Sources/World/World.h Makefile Tools/swift-output-map.py $(TOOLCHAIN) $(if $(wildcard $(MAC_SWIFT_HEADER)),,FORCE)
	@printf '  Compiling Swift game %s\n' '$(GAME_ID)'
	@python3 Tools/swift-output-map.py "$(@D)/Swift" $(call swift_sources,$(GAME_ID))
	@$(MAC_SWIFT) -module-cache-path "$(NATIVE)/ModuleCache" -O -parse-as-library -module-name $(GAME_ID) \
		-incremental -enable-batch-mode -j 8 -emit-dependencies -output-file-map "$(@D)/Swift/outputs.json" \
		$(call swift_bridge,$(GAME_ID)) -emit-module-path "$(@D)/$(GAME_ID).swiftmodule" \
		-emit-objc-header-path "$(MAC_SWIFT_HEADER)" -emit-library -static $(call swift_sources,$(GAME_ID)) -o "$@.tmp"
	@mv "$@.tmp" "$@"

ifeq ($(GAME_ID),HarborDistrict)
$(NATIVE)/engine/Games/harbor-district/Native/HarborMode.m.o: $(MAC_SWIFT_OBJECT)

$(MAC_LAUNCHER): Games/harbor-district/Tools/LaunchHarborDistrict.m Makefile $(TOOLCHAIN)
	@printf '  Linking %s\n' '$(@F)'
	@clang $(COMMON_FLAGS) -framework Cocoa "$<" -o "$@.tmp"
	@mv "$@.tmp" "$@"
endif

define compile
	@printf '  Compiling %s (%s)\n' '$<' '$(1)'
	@mkdir -p "$(@D)"
	@clang $(COMMON_FLAGS) $(2) -MMD -MP -MT "$@" -MF "$(basename $@).d.tmp" -c "$<" -o "$@.tmp"
	@mv "$(basename $@).d.tmp" "$(basename $@).d"
	@mv "$@.tmp" "$@"
endef

$(ENGINE_PCH): Sources/Prefix.h Makefile $(TOOLCHAIN)
	$(call compile,engine prefix,$(ENGINE_FLAGS) -x objective-c-header)

$(NATIVE)/engine/Packages.m.o: $(REGISTRATION) $(ENGINE_PCH) Makefile $(TOOLCHAIN)
	$(call compile,engine,$(ENGINE_FLAGS) -include-pch $(ENGINE_PCH))

$(NATIVE)/engine/%.m.o: %.m $(ENGINE_PCH) Makefile $(TOOLCHAIN)
	$(call compile,engine,$(ENGINE_FLAGS) -include-pch $(ENGINE_PCH))

$(NATIVE)/engine/%.c.o: %.c Makefile $(TOOLCHAIN)
	$(call compile,engine,$(ENGINE_FLAGS))

$(NATIVE)/module/%.m.o: %.m Makefile $(TOOLCHAIN)
	$(call compile,module,$(MODULE_FLAGS))

$(NATIVE)/module/%.c.o: %.c Makefile $(TOOLCHAIN)
	$(call compile,module,$(MODULE_FLAGS))

-include $(addsuffix .d,$(basename $(ENGINE_OBJECTS) $(MODULE_OBJECTS) $(ENGINE_PCH)))

# A game's Game/ module, linked into the app and registered as <Game>Register.
define game_module
$(call game_pch,$(1)): $(call game_dir,$(1))/Game/Prefix.h Makefile $(TOOLCHAIN)
	$$(call compile,$(1) prefix,$(call game_flags,$(1)) -x objective-c-header)

$(NATIVE)/games/$(1)/%.m.o: %.m $(call game_pch,$(1)) Makefile $(TOOLCHAIN)
	$$(call compile,$(1),$(call game_flags,$(1)) -include-pch $(call game_pch,$(1)))

-include $(addsuffix .d,$(basename $(call game_objects,$(1)) $(call game_pch,$(1))))
endef
$(foreach game,$(MODULE_GAMES),$(eval $(call game_module,$(game))))

# Renders the procedural landscape to PNGs without starting the game (Tools/TerrainPreview.m).
TERRAIN_PREVIEW_SOURCES := $(buildings)/Flight/FlightBuildings.m Tools/TerrainPreview.m Plugins/Terrain/Render/Terrain.m Plugins/Terrain/Render/TerrainMap.m Sources/Render/Post.m
build/tools/TerrainPreview: $(TERRAIN_PREVIEW_SOURCES) $(NATIVE)/libLibertyBuildings.a $(buildings)/Flight/FlightBuildings.h Sources/Render/Render.h Plugins/Terrain/Render/TerrainRender.h Sources/Render/SkyPanorama.h Sources/Shared/Shared.h Makefile
	@printf '  Linking %s\n' '$(@F)'
	@mkdir -p "$(@D)"
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) $(TERRAIN_PREVIEW_SOURCES) $(NATIVE)/libLibertyBuildings.a \
		-framework Cocoa -framework SceneKit -framework SpriteKit -framework Metal -framework MetalKit -framework QuartzCore -framework ImageIO -o "$@"


# Application bundles for local testing; these targets do not sign for distribution.
.PHONY: macos ios-simulator ios-device tvos-simulator tvos-device appletv terrain-assets
terrain-assets:
	@python3 Tools/terrain-assets.py $(if $(filter file,$(origin GAME)),,$(GAME_ID))

macos:
	@./build.sh

.PHONY: $(RUN_TARGETS)
$(RUN_TARGETS): run-%:
	@GAME="$*" ./build.sh run

ios-simulator ios-device tvos-simulator tvos-device appletv:
	@./build.sh "$@"

.PHONY: iphone ipad ios-devices
iphone ipad:
	@./build.sh "$@"

ios-devices:
	@xcrun devicectl list devices --timeout 15

# Signed App Store packages (Tools/archive.sh): an .ipa or a Mac .pkg ready for
# `asc builds upload`, with the app's dSYMs, under build/Archives/. Nothing is uploaded.
.PHONY: archive-ios archive-macos archive-tvos racing-archive racing-tvos-archive
archive-ios:
	@Tools/archive.sh ios

archive-macos:
	@Tools/archive.sh macos

archive-tvos:
	@Tools/archive.sh tvos

racing-archive:
	@Tools/archive.sh racing-ios

racing-tvos-archive:
	@Tools/archive.sh racing-tvos

ifneq ($(filter ios,$(MAKECMDGOALS)),)
include Tools/iOS.mk
endif

# Arcline is a separately packaged product. Do not ship it inside the flight app.
.PHONY: racing-ios racing-simulator racing-tvos racing-tvos-simulator racing-net-test racing-iphone racing-ipad
racing-ios:
	$(MAKE) -C Games/arcline ios-build

racing-simulator:
	$(MAKE) -C Games/arcline ios-simulator

racing-tvos:
	$(MAKE) -C Games/arcline tvos-build

racing-tvos-simulator:
	$(MAKE) -C Games/arcline tvos-simulator

racing-net-test:
	Games/arcline/Tools/net-test.sh

racing-iphone racing-ipad:
	$(MAKE) -C Games/arcline $(@:racing-%=%)

.PHONY: test-datagram-header
test-datagram-header:
	@mkdir -p build
	$(CC) -std=c11 -Wall -Wextra -Werror -ISources/Net/PacketCore 		Tools/DatagramHeaderCheck.c -o build/DatagramHeaderCheck
	build/DatagramHeaderCheck

# Exercise the standalone caller path against the original photo catalogue.
include $(buildings)/Standalone.mk
