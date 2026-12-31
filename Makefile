# Native build rules. build.sh packages and signs these outputs.
.DEFAULT_GOAL := all
.DELETE_ON_ERROR:

# GAME and run-* use the source folder. The bundle and native modules use its ID.
GAME ?= kestrel-frontier
resolve = $(strip $(shell tools/packages.py $(1) $(2) || echo :manifest-error:))
checked = $(if $(filter :manifest-error:,$(1)),$(error Could not resolve $(GAME)'s build manifest),$(1))
GAME_PATHS := $(call checked,$(call resolve,games))
game_dir = $(patsubst $(1)=%,%,$(filter $(1)=%,$(GAME_PATHS)))
DISCOVERED_GAMES := $(notdir $(GAME_PATHS))
# Normalize a native module ID before passing GAME to the bundle scripts.
ifneq (,$(call game_dir,$(GAME)))
override GAME := $(notdir $(call game_dir,$(GAME)))
export GAME
endif
GAME_ID := $(patsubst %=games/$(GAME),%,$(filter %=games/$(GAME),$(GAME_PATHS)))
ifeq ($(GAME_ID),)
$(error Unknown GAME '$(GAME)'. Choose one of $(DISCOVERED_GAMES))
endif

GAME_SUFFIX := $(if $(filter-out KestrelFrontier,$(GAME_ID)),/$(GAME_ID))
NATIVE := build/Native$(GAME_SUFFIX)
TOOLCHAIN := $(NATIVE)/toolchain
# The Mac app ships for Apple silicon only.
COMMON_FLAGS := -arch arm64 -fobjc-arc -O2 -g -Wall -Wno-unused-function -mmacosx-version-min=13.0
ENGINE_DIRS := $(filter-out sources/shared/,$(wildcard sources/*/))
include plugins/buildings/Buildings.mk
include plugins/city/City.mk
include plugins/city-authoring/CityAuthoring.mk
$(eval $(call buildings_library,$(NATIVE),clang,$(COMMON_FLAGS),$(TOOLCHAIN) Makefile))
MAC_BUILDINGS = $(if $(USES_BUILDINGS),$(NATIVE)/libLibertyBuildings.a)

# Each product links just the selected game, its bases and their packages.
MANIFESTS := $(wildcard games/*/game.json plugins/*/package.json)
RUN_TARGETS := $(addprefix run-,$(DISCOVERED_GAMES))
GAMES := $(call checked,$(call resolve,chain,$(GAME_ID)))
GAME_DIRS := $(foreach g,$(GAMES),$(call game_dir,$(g)))
# A package's game/ folder runs on the server: it gets the game modules'
# flags. The rest of the package (client/, render/, ui/) is engine code.
# UI implementations can live in feature folders below a module's ui/ root.
ui_dirs = $(wildcard $(1)/ui/ $(1)/ui/*/)
package_dirs = $(foreach p,$(1),plugins/$(p) $(addprefix plugins/$(p)/,game client render app) $(patsubst %/,%,$(call ui_dirs,plugins/$(p))))
package_sources = $(wildcard $(foreach d,$(call package_dirs,$(1)),$(d)/*.m $(d)/*.c))
package_game_sources = $(filter $(addprefix plugins/,$(addsuffix /game/%,$(1))),$(call package_sources,$(1)))
package_engine_sources = $(filter-out $(call package_game_sources,$(1)),$(call package_sources,$(1)))
PACKAGES := $(call checked,$(call resolve,folders,$(GAME_ID)))
UI_DIRS := $(foreach root,sources $(addprefix plugins/,$(PACKAGES)),$(call ui_dirs,$(root)))
USES_BUILDINGS := $(filter buildings,$(PACKAGES))

# Some packages own whole engine subsystems. Keep their public headers on the
# shared include path, but only link the implementations requested by the game.
flight_engine := sources/shared/ShipMove.c $(wildcard sources/client/*.m) sources/server/Server.m
campaign_engine := $(wildcard sources/story/*.m sources/shop/*.m) \
    $(addprefix sources/app/,CampaignHost.m CampaignLaunch.m GameCenter.m GameCenterMatch.m CloudSaves.m KestrelStore.m StoreRating.m StoreReceipt.m)
mission_game := $(wildcard sources/mission/*.m)
terrain_engine := $(buildings)/flight/FlightBuildings.m
CORE_SOURCES := $(filter-out $(flight_engine) $(campaign_engine) $(mission_game),$(wildcard sources/*/*.m sources/ui/*/*.m sources/shared/*.c))
ENGINE_SOURCES := $(CORE_SOURCES) $(foreach p,$(PACKAGES),$($(p)_engine)) \
    $(foreach d,$(GAME_DIRS),$(wildcard $(d)/cgame/*.m $(d)/cgame/*/*.m $(d)/cgame/*/*/*.m))
MODULE_SOURCES := $(foreach p,$(PACKAGES),$($(p)_game))
CAMPAIGN_FRAMEWORKS := $(if $(filter campaign,$(PACKAGES)),GameKit StoreKit)
PACKAGE_INCLUDES := $(addprefix -Iplugins/,$(PACKAGES))
# Every game with a module, and the game whose module a game runs (its own, else its base's).
MODULE_GAMES := $(call checked,$(call resolve,modules,$(GAME_ID)))
game_flags = -Isources/shared -Isources/mission $(PACKAGE_INCLUDES) -I$(call game_dir,$(1))/game
MODULE_FLAGS := -Isources/shared -Isources/mission $(PACKAGE_INCLUDES)

ENGINE_FLAGS := -Isources/shared $(addprefix -I,$(ENGINE_DIRS)) $(PACKAGE_INCLUDES)
ENGINE_PCH := $(NATIVE)/engine.pch
ENGINE_FRAMEWORKS := Cocoa SceneKit SpriteKit Metal MetalKit CoreGraphics CoreText QuartzCore IOKit Carbon ImageIO AVFoundation CoreMedia CoreVideo GameController $(CAMPAIGN_FRAMEWORKS) $(if $(filter city,$(PACKAGES)),Accelerate)
REGISTRATION := $(NATIVE)/Packages.m
ENGINE_OBJECTS := $(addprefix $(NATIVE)/engine/,$(addsuffix .o,$(ENGINE_SOURCES) $(call package_engine_sources,$(PACKAGES)))) \
	$(NATIVE)/engine/Packages.m.o
MODULE_OBJECTS := $(addprefix $(NATIVE)/module/,$(addsuffix .o,$(MODULE_SOURCES) $(call package_game_sources,$(PACKAGES))))
game_objects = $(addprefix $(NATIVE)/games/$(1)/,$(addsuffix .o,$(wildcard $(call game_dir,$(1))/game/*.m)))
GAME_OBJECTS := $(foreach g,$(MODULE_GAMES),$(call game_objects,$(g)))
# Keep the prefix header and its dependency file tied to the source directory.
game_pch = $(NATIVE)/games/$(notdir $(call game_dir,$(1))).pch
GAME_PCHS := $(foreach g,$(MODULE_GAMES),$(call game_pch,$(g)))
MAC_LAUNCHER := $(if $(filter HarborDistrict,$(GAME_ID)),$(NATIVE)/LaunchHarborDistrict)

.PHONY: all FORCE
ifeq ($(GAME_ID),Arcline)
# Arcline's UIKit interface supports iOS and tvOS.
all: ios-simulator
else
all: $(ENGINE_PCH) $(GAME_PCHS) $(NATIVE)/KestrelFrontier $(MAC_LAUNCHER)
endif

# Game-specific generated C constants must match their human-readable source.
ifeq ($(GAME_ID),SignalBreach)
.PHONY: signal-balance-check
signal-balance-check:
	@python3 games/signal-breach/tools/compile_balance.py --check
# Only actual link targets; packaging/install wrappers delegate to these.
all: | signal-balance-check
ifneq ($(IOS_PLATFORM),)
ios: | signal-balance-check
endif
endif

# Reuse objects only while the selected compiler and SDK match.
$(TOOLCHAIN): FORCE
	@mkdir -p "$(@D)"
	@{ clang --version && xcrun --show-sdk-path; } > "$@.tmp"
	@if cmp -s "$@.tmp" "$@"; then rm "$@.tmp"; else mv "$@.tmp" "$@"; fi

# Rewritten only when the resolved packages change.
$(REGISTRATION): FORCE
	@tools/packages.py register "$@" $(GAMES)

# Source directories also trigger relinking when a file or directory is removed.
$(NATIVE)/KestrelFrontier: $(ENGINE_OBJECTS) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) sources sources/shared $(ENGINE_DIRS) $(UI_DIRS) plugins $(MANIFESTS) Makefile
	@printf '  Linking %s\n' '$(@F)'
	@clang $(COMMON_FLAGS) $(ENGINE_OBJECTS) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@.tmp"
	@mv "$@.tmp" "$@"

ifeq ($(GAME_ID),HarborDistrict)
$(MAC_LAUNCHER): games/harbor-district/tools/LaunchHarborDistrict.m Makefile $(TOOLCHAIN)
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

$(ENGINE_PCH): sources/Prefix.h Makefile $(TOOLCHAIN)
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

# A game's game/ module, linked into the app and registered as <Game>Register.
define game_module
$(call game_pch,$(1)): $(call game_dir,$(1))/game/Prefix.h Makefile $(TOOLCHAIN)
	$$(call compile,$(1) prefix,$(call game_flags,$(1)) -x objective-c-header)

$(NATIVE)/games/$(1)/%.m.o: %.m $(call game_pch,$(1)) Makefile $(TOOLCHAIN)
	$$(call compile,$(1),$(call game_flags,$(1)) -include-pch $(call game_pch,$(1)))

-include $(addsuffix .d,$(basename $(call game_objects,$(1)) $(call game_pch,$(1))))
endef
$(foreach game,$(MODULE_GAMES),$(eval $(call game_module,$(game))))

# Renders the procedural landscape to PNGs without starting the game (tools/TerrainPreview.m).
TERRAIN_PREVIEW_SOURCES := $(buildings)/flight/FlightBuildings.m tools/TerrainPreview.m plugins/terrain/render/Terrain.m plugins/terrain/render/TerrainMap.m sources/render/Post.m
build/tools/TerrainPreview: $(TERRAIN_PREVIEW_SOURCES) $(NATIVE)/libLibertyBuildings.a $(buildings)/flight/FlightBuildings.h sources/render/Render.h plugins/terrain/render/TerrainRender.h sources/render/SkyPanorama.h sources/shared/Shared.h Makefile
	@printf '  Linking %s\n' '$(@F)'
	@mkdir -p "$(@D)"
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) $(TERRAIN_PREVIEW_SOURCES) $(NATIVE)/libLibertyBuildings.a \
		-framework Cocoa -framework SceneKit -framework SpriteKit -framework Metal -framework MetalKit -framework QuartzCore -framework ImageIO -o "$@"


# Application bundles for local testing; these targets do not sign for distribution.
# Install a local BaseMesh release. Ordinary builds stay offline.
BASEMESH_ROOT ?= $(HOME)/Desktop/basemesh
.PHONY: characters
characters:
	@python3 -B tools/characters/fetch_pack.py --game $(if $(filter file,$(origin GAME)),harbor-district,$(GAME)) --basemesh-root "$(BASEMESH_ROOT)" $(if $(ARCHIVE),--archive "$(ARCHIVE)")

.PHONY: macos ios-simulator ios-device tvos-simulator tvos-device appletv terrain-assets
terrain-assets:
	@python3 tools/terrain-assets.py $(if $(filter file,$(origin GAME)),,$(GAME_ID))

macos:
	@./build.sh

.PHONY: $(RUN_TARGETS)
$(RUN_TARGETS): run-%:
	@GAME="$*" ./build.sh run

ios-simulator tvos-simulator tvos-device appletv ipad:
	@./build.sh "$@"

.PHONY: iphone ipad ios-devices ios-install
ios-install: iphone

# Games with external development data own the device update and its verification.
IOS_INSTALL_RULES := $(wildcard games/$(GAME)/tools/ios-install.mk)
ifneq ($(IOS_INSTALL_RULES),)
include $(IOS_INSTALL_RULES)
else
iphone ios-device:
	@./build.sh "$@"
endif

ios-devices:
	@xcrun devicectl list devices --timeout 15

# Signed App Store packages (tools/archive.sh): an .ipa or a Mac .pkg ready for
# `asc builds upload`, with the app's dSYMs, under build/Archives/. Nothing is uploaded.
.PHONY: archive-ios archive-macos archive-tvos racing-archive racing-tvos-archive
archive-ios:
	@tools/archive.sh ios

archive-macos:
	@tools/archive.sh macos

archive-tvos:
	@tools/archive.sh tvos

racing-archive:
	@tools/archive.sh racing-ios

racing-tvos-archive:
	@tools/archive.sh racing-tvos

ifneq ($(filter ios,$(MAKECMDGOALS)),)
# The bundle builder supplies the SDK explicitly and only needs the executable.
ifneq ($(if $(IOS_PLATFORM),,$(IOS_INSTALL_RULES)),)
.PHONY: ios
ios: ios-install
else
include tools/iOS.mk
endif
endif

# Compatibility targets for the Arcline mobile bundles.
.PHONY: racing-ios racing-simulator racing-tvos racing-tvos-simulator racing-net-test racing-iphone racing-ipad
racing-ios:
	$(MAKE) -C games/arcline ios-build

racing-simulator:
	$(MAKE) -C games/arcline ios-simulator

racing-tvos:
	$(MAKE) -C games/arcline tvos-build

racing-tvos-simulator:
	$(MAKE) -C games/arcline tvos-simulator

racing-net-test:
	games/arcline/tools/net-test.sh

racing-iphone racing-ipad:
	$(MAKE) -C games/arcline $(@:racing-%=%)

.PHONY: test-datagram-header
test-datagram-header:
	@mkdir -p build
	$(CC) -std=c11 -Wall -Wextra -Werror -Isources/net/packet-core 		tools/DatagramHeaderCheck.c -o build/DatagramHeaderCheck
	build/DatagramHeaderCheck

# Exercise the standalone caller path against the original photo catalogue.
include $(buildings)/Standalone.mk
