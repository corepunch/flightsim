# Native build rules. build.sh packages and signs these outputs.
.DEFAULT_GOAL := all
.DELETE_ON_ERROR:

NATIVE := build/Native$(if $(filter HarborDistrict,$(GAME)),/HarborDistrict)
TOOLCHAIN := $(NATIVE)/toolchain
# The Mac app ships for Apple silicon only.
COMMON_FLAGS := -arch arm64 -fobjc-arc -O2 -g -Wall -Wno-unused-function -mmacosx-version-min=13.0
SHARED := $(wildcard Sources/Shared/*.m Sources/Shared/*.c)
ENGINE_DIRS := $(filter-out Sources/Shared/,$(wildcard Sources/*/))
# Sources/Mission is the mission runtime for game modules: it compiles with
# the game modules' Foundation-only flags, not the engine's.
MISSION_SOURCES := $(wildcard Sources/Mission/*.m)
include Plugins/Buildings/Buildings.mk
$(eval $(call buildings_library,$(NATIVE),clang,$(COMMON_FLAGS),$(TOOLCHAIN) Makefile))
MAC_BUILDINGS := $(NATIVE)/libLibertyBuildings.a
ENGINE_SOURCES = $(buildings)/Flight/FlightBuildings.m $(SHARED) $(filter-out Sources/Shared/% $(MISSION_SOURCES),$(wildcard Sources/*/*.m)) $(wildcard $(addsuffix /Native/*.m,$(GAME_DIRS)))

# A folder in Games/ with a Game/ module or a game.json is a game; everything
# else in it is data (Tools/bundle-resources.sh). game.json "packages" (plus
# its base's) name the packages in Packages/ the game needs. The Mac app links
# every game's packages and Game/ module statically, and registers them by
# name in a generated EngineRegisterPackages (Tools/packages.py). GAME is the
# one the iOS app is built for.
GAME_DIRS := $(sort $(patsubst %/game.json,%,$(wildcard Games/*/game.json)) $(patsubst %/Game/,%,$(wildcard Games/*/Game/)))
GAME ?= KestrelFrontier
# Keep explicitly local prototypes out of ordinary product builds.
ifeq ($(GAME),HarborDistrict)
GAME_DIRS := Games/HarborDistrict
else
GAME_DIRS := $(filter-out Games/HarborDistrict,$(GAME_DIRS))
endif
GAMES := $(notdir $(GAME_DIRS))
MANIFESTS := $(wildcard Games/*/game.json Packages/*/package.json)
package_folders = $(shell Tools/packages.py folders $(1))
# A package's Game/ folder runs on the server: it gets the game modules'
# flags. The rest of the package (Client/, Render/, UI/) is engine code.
package_sources = $(wildcard $(foreach p,$(1),Packages/$(p)/*.m Packages/$(p)/*/*.m Packages/$(p)/*.c Packages/$(p)/*/*.c))
package_game_sources = $(filter $(addprefix Packages/,$(addsuffix /Game/%,$(1))),$(call package_sources,$(1)))
package_engine_sources = $(filter-out $(call package_game_sources,$(1)),$(call package_sources,$(1)))
PACKAGES := $(call package_folders,$(GAMES))
PACKAGE_INCLUDES := $(addprefix -IPackages/,$(PACKAGES))
# Every game with a module, and the game whose module a game runs (its own, else its base's).
MODULE_GAMES := $(notdir $(patsubst %/Game/,%,$(wildcard $(addsuffix /Game/,$(GAME_DIRS)))))
game_module_of = $(lastword $(shell Tools/packages.py modules $(1)))
game_flags = -ISources/Shared -ISources/Mission $(PACKAGE_INCLUDES) -IGames/$(1)/Game
MODULE_FLAGS := -ISources/Shared -ISources/Mission $(PACKAGE_INCLUDES)

ENGINE_FLAGS := -ISources/Shared $(addprefix -I,$(ENGINE_DIRS)) $(PACKAGE_INCLUDES) $(if $(filter HarborDistrict,$(GAME)),-I$(NATIVE)/games)
ENGINE_PCH := $(NATIVE)/engine.pch
ENGINE_FRAMEWORKS := Cocoa SceneKit SpriteKit Metal MetalKit CoreGraphics CoreText QuartzCore IOKit Carbon ImageIO AVFoundation CoreMedia CoreVideo GameKit GameController StoreKit
REGISTRATION := $(NATIVE)/Packages.m
ENGINE_OBJECTS := $(addprefix $(NATIVE)/engine/,$(addsuffix .o,$(ENGINE_SOURCES) $(call package_engine_sources,$(PACKAGES)))) \
	$(NATIVE)/engine/Packages.m.o
MODULE_OBJECTS := $(addprefix $(NATIVE)/module/,$(addsuffix .o,$(MISSION_SOURCES) $(call package_game_sources,$(PACKAGES))))
game_objects = $(addprefix $(NATIVE)/games/$(1)/,$(addsuffix .o,$(wildcard Games/$(1)/Game/*.m)))
GAME_OBJECTS := $(foreach g,$(MODULE_GAMES),$(call game_objects,$(g)))
GAME_PCHS := $(addprefix $(NATIVE)/games/,$(addsuffix .pch,$(MODULE_GAMES)))
swift_dirs = $(patsubst %/,%,$(wildcard Games/$(1)/Swift Games/$(1)/Swift/*/)) $(if $(filter HarborDistrict,$(1)),$(buildings)/src)
swift_sources = $(wildcard $(addsuffix /*.swift,$(call swift_dirs,$(1))))
swift_headers = $(wildcard $(addsuffix /*.h,$(call swift_dirs,$(1)))) $(if $(filter HarborDistrict,$(1)),Sources/Render/SkyPanorama.h)
swift_bridge = $(if $(wildcard Games/$(1)/Swift/GameBridge.h),-import-objc-header Games/$(1)/Swift/GameBridge.h)
MAC_SWIFT_OBJECT := $(if $(call swift_sources,$(GAME)),$(NATIVE)/games/lib$(GAME).a)
MAC_SWIFT_HEADER := $(if $(call swift_sources,$(GAME)),$(NATIVE)/games/$(GAME)-Swift.h)
MAC_SWIFT := xcrun --sdk macosx swiftc -sdk "$(shell xcrun --sdk macosx --show-sdk-path)" -target arm64-apple-macos13.0
MAC_LAUNCHER := $(if $(filter HarborDistrict,$(GAME)),$(NATIVE)/LaunchHarborDistrict)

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
$(NATIVE)/KestrelFrontier: $(ENGINE_OBJECTS) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_SWIFT_OBJECT) $(MAC_BUILDINGS) Sources Sources/Shared $(ENGINE_DIRS) Packages $(MANIFESTS) Makefile
	@printf '  Linking %s\n' '$(@F)'
	@$(if $(MAC_SWIFT_OBJECT),$(MAC_SWIFT),clang $(COMMON_FLAGS)) $(ENGINE_OBJECTS) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_SWIFT_OBJECT) $(MAC_BUILDINGS) $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@.tmp"
	@mv "$@.tmp" "$@"

# Keep the module intact for Swift dependency tracking. The driver batches
# changed files, then archives exactly the current source list for the linker.
$(NATIVE)/games/lib$(GAME).a: $(call swift_sources,$(GAME)) $(call swift_headers,$(GAME)) $(call swift_dirs,$(GAME)) Sources/Shared/Shared.h Sources/World/World.h Makefile Tools/swift-output-map.py $(TOOLCHAIN) $(if $(wildcard $(MAC_SWIFT_HEADER)),,FORCE)
	@printf '  Compiling Swift game %s\n' '$(GAME)'
	@python3 Tools/swift-output-map.py "$(@D)/Swift" $(call swift_sources,$(GAME))
	@$(MAC_SWIFT) -module-cache-path "$(NATIVE)/ModuleCache" -O -parse-as-library -module-name $(GAME) \
		-incremental -enable-batch-mode -j 8 -emit-dependencies -output-file-map "$(@D)/Swift/outputs.json" \
		$(call swift_bridge,$(GAME)) -emit-module-path "$(@D)/$(GAME).swiftmodule" \
		-emit-objc-header-path "$(MAC_SWIFT_HEADER)" -emit-library -static $(call swift_sources,$(GAME)) -o "$@.tmp"
	@mv "$@.tmp" "$@"

ifeq ($(GAME),HarborDistrict)
$(NATIVE)/engine/Games/HarborDistrict/Native/HarborMode.m.o: $(MAC_SWIFT_OBJECT)

$(MAC_LAUNCHER): Games/HarborDistrict/Tools/LaunchHarborDistrict.m Makefile $(TOOLCHAIN)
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
$(NATIVE)/games/$(1).pch: Games/$(1)/Game/Prefix.h Makefile $(TOOLCHAIN)
	$$(call compile,$(1) prefix,$(call game_flags,$(1)) -x objective-c-header)

$(NATIVE)/games/$(1)/%.m.o: %.m $(NATIVE)/games/$(1).pch Makefile $(TOOLCHAIN)
	$$(call compile,$(1),$(call game_flags,$(1)) -include-pch $(NATIVE)/games/$(1).pch)

-include $(addsuffix .d,$(basename $(call game_objects,$(1)) $(NATIVE)/games/$(1).pch))
endef
$(foreach game,$(MODULE_GAMES),$(eval $(call game_module,$(game))))

# Renders the procedural landscape to PNGs without starting the game (Tools/TerrainPreview.m).
TERRAIN_PREVIEW_SOURCES := $(buildings)/Flight/FlightBuildings.m Tools/TerrainPreview.m Sources/Render/Terrain.m Sources/Render/TerrainMap.m Sources/Render/Post.m
build/tools/TerrainPreview: $(TERRAIN_PREVIEW_SOURCES) $(MAC_BUILDINGS) $(buildings)/Flight/FlightBuildings.h Sources/Render/Render.h Sources/Render/SkyPanorama.h Sources/Shared/Shared.h Makefile
	@printf '  Linking %s\n' '$(@F)'
	@mkdir -p "$(@D)"
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) $(TERRAIN_PREVIEW_SOURCES) $(MAC_BUILDINGS) \
		-framework Cocoa -framework SceneKit -framework SpriteKit -framework Metal -framework MetalKit -framework QuartzCore -framework ImageIO -o "$@"


# Application bundles for local testing; these targets do not sign for distribution.
.PHONY: macos ios-simulator ios-device tvos-simulator tvos-device appletv terrain-assets
terrain-assets:
	@python3 Tools/terrain-assets.py $(if $(filter file,$(origin GAME)),,$(GAME))

macos:
	@./build.sh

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
	$(MAKE) -C Games/Racing ios-build

racing-simulator:
	$(MAKE) -C Games/Racing ios-simulator

racing-tvos:
	$(MAKE) -C Games/Racing tvos-build

racing-tvos-simulator:
	$(MAKE) -C Games/Racing tvos-simulator

racing-net-test:
	Games/Racing/Tools/net-test.sh

racing-iphone racing-ipad:
	$(MAKE) -C Games/Racing $(@:racing-%=%)

.PHONY: test-datagram-header
test-datagram-header:
	@mkdir -p build
	$(CC) -std=c11 -Wall -Wextra -Werror -ISources/Net/PacketCore 		Tools/DatagramHeaderCheck.c -o build/DatagramHeaderCheck
	build/DatagramHeaderCheck

# Exercise the standalone caller path against the original photo catalogue.
.PHONY: check-building-specs
check-building-specs: $(NATIVE)/BuildingSpecs
	@$< "$(BUILDING_TEXTURES)"

BUILDING_TEXTURES ?= ../buildings/textures
$(NATIVE)/BuildingSpecs: $(buildings)/Tests/Specifications.m $(MAC_BUILDINGS) Makefile
	@clang $(COMMON_FLAGS) -I$(buildings)/src $< $(MAC_BUILDINGS) -framework Cocoa -framework SceneKit -framework ImageIO -o $@
