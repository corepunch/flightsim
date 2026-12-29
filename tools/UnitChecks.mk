# Keep the headless test build independent of the application build.
.DEFAULT_GOAL := check
.DELETE_ON_ERROR:

OUT := build/UnitChecks
RULES := tools/UnitChecks.mk
TOOLCHAIN := $(OUT)/toolchain
PCH := $(OUT)/Foundation.pch
FLAGS := -fobjc-arc -Wall -Wno-unused-function -mmacosx-version-min=13.0 \
         -Iplugins/bsp -Iplugins/event-actions -Isources/world $(addprefix -Isources/,app input shared common net mission story collision shop)
CORE_DIRS := plugins/event-actions/game sources/world plugins/bsp/render sources/shared sources/common sources/mission sources/story sources/shop
CORE_OBJC := tools/UnitChecks.m \
             plugins/bsp/BSP.m $(wildcard $(addsuffix /*.m,$(CORE_DIRS))) sources/app/StoreReceipt.m \
             $(addprefix sources/net/,NetMsg.m NetProtocol.m NetChannel.m NetTransport.m) sources/collision/HullPartTrace.m
CORE_C := $(wildcard sources/shared/*.c)
BREACH_RULES := games/signal-breach/game/BreachTactics.m plugins/grid/game/Grid.m
BREACH_TACTICS := $(BREACH_RULES) games/signal-breach/tests/BreachTacticsTests.c
BREACH_SPIDER := plugins/locomotion/client/Locomotion.m games/signal-breach/cgame/BreachSpiderGait.m games/signal-breach/tests/BreachSpiderTests.m
objects = $(addprefix $(OUT)/,$(addsuffix .o,$(1)))
CORE_OBJECTS := $(call objects,$(CORE_OBJC) $(CORE_C))
TACTICS_OBJECTS := $(call objects,$(BREACH_TACTICS))
SPIDER_OBJECTS := $(call objects,$(BREACH_SPIDER))
OBJECTS := $(CORE_OBJECTS) $(TACTICS_OBJECTS) $(SPIDER_OBJECTS)

.PHONY: check check-core check-breach-tactics check-breach-spider check-strings check-ships check-story check-bsp-direct FORCE
include plugins/buildings/Buildings.mk
check: check-stock-tracks check-authored-clips check-footprints check-core check-breach-tactics check-breach-spider check-strings check-ships check-story check-bsp-direct

.PHONY: check-stock-tracks
check-stock-tracks: $(OUT)/StockTracksTests
	@"$<"
$(OUT)/StockTracksTests: sources/skeletal/tests/StockTracksTests.c sources/skeletal/SkeletalStockTracks.h $(RULES)
	@mkdir -p "$(@D)"
	@$(CC) -std=c11 -O2 -Wall -Wextra -Werror -pedantic "$<" -lm -o "$@"

.PHONY: check-authored-clips
check-authored-clips: $(OUT)/ClipLibraryTests
	@"$<"
$(OUT)/ClipLibraryTests: sources/skeletal/tests/ClipLibraryTests.m sources/skeletal/Skeletal.m sources/skeletal/Skeletal.h \
        sources/skeletal/SkeletalStockTracks.h $(TOOLCHAIN) $(RULES)
	@mkdir -p "$(@D)"
	@clang $(FLAGS) -Isources/skeletal $(filter %.m,$^) -framework Foundation -framework AppKit -framework SceneKit -framework QuartzCore -o "$@"

STOCK_POSE_MODE ?= strict
.PHONY: check-stock-poses
check-stock-poses: $(OUT)/StockPoseTests
	@test -n "$(HARBOR_STOCK_TRACKS_DIR)" || { echo "Set HARBOR_STOCK_TRACKS_DIR to the cooked SKL1 directory" >&2; exit 2; }
	@"$<" games/harbor-district/data/people "$(HARBOR_STOCK_TRACKS_DIR)" "$(STOCK_POSE_MODE)"
$(OUT)/StockPoseTests: sources/skeletal/tests/StockPoseTests.m sources/skeletal/Skeletal.m \
        sources/skeletal/SkeletalSceneMotion.m sources/skeletal/SkeletalCharacterMotion.m \
        $(wildcard sources/skeletal/*.h) $(TOOLCHAIN) $(RULES)
	@mkdir -p "$(@D)"
	@clang $(FLAGS) -O2 $(filter %.m,$^) -framework Foundation -framework AppKit -framework SceneKit \
	    -framework QuartzCore -framework Metal -o "$@"

check-core: $(OUT)/UnitChecks
	@./tools/run-unit-checks.sh --run-core "$(RUN_DIR)" "$<"

check-breach-tactics: $(OUT)/BreachTacticsTests
	@"$<"

check-breach-spider: $(OUT)/BreachSpiderTests
	@"$<"

BREACH_TOOLS := games/signal-breach/tools
BREACH_CHECKS := $(OUT)/check-character-models $(OUT)/check-tactics-soldier
.PHONY: check-breach-models
check-breach-models: $(BREACH_CHECKS)
	@$(OUT)/check-character-models games/signal-breach/models
	@$(OUT)/check-tactics-soldier games/signal-breach/data/people --require-combat

BREACH_RIG := sources/skeletal/Skeletal.m sources/skeletal/Skeletal.h games/signal-breach/cgame/BreachActors.h
BREACH_ENEMIES := $(addprefix games/signal-breach/cgame/Breach,ActorShadow Monster FlyingInsect Arachnid RollingMonster SpiderGait)
$(OUT)/check-character-models: $(addsuffix .m,$(BREACH_ENEMIES)) $(addsuffix .h,$(BREACH_ENEMIES)) \
                              plugins/locomotion/client/Locomotion.m plugins/locomotion/Locomotion.h
$(BREACH_CHECKS): $(OUT)/%: $(BREACH_TOOLS)/%.m $(BREACH_TOOLS)/ModelChecks.m $(BREACH_TOOLS)/ModelChecks.h $(BREACH_RIG) $(TOOLCHAIN) $(RULES)
	@clang $(FLAGS) -Isources/skeletal $(filter %.m,$^) -framework Foundation -framework AppKit -framework SceneKit -o "$@"

check-bsp-direct:
	@python3 -m unittest discover -s tools/bsp -p test_extract_direct_spot.py

check-strings:
	@python3 -I tools/validate_strings.py

check-ships:
	@python3 -I tools/validate_ships.py

check-story:
	@python3 -I tools/test_story_continuity.py

# Preserve the timestamp when the active compiler and SDK are unchanged.
$(TOOLCHAIN): FORCE
	@mkdir -p "$(@D)"
	@{ clang --version && xcrun --show-sdk-path; } > "$@.tmp"
	@if cmp -s "$@.tmp" "$@"; then rm "$@.tmp"; else mv "$@.tmp" "$@"; fi

$(OUT)/Foundation.h: $(RULES)
	@mkdir -p "$(@D)"
	@printf '%s\n' '#import <Foundation/Foundation.h>' '#import <CoreGraphics/CoreGraphics.h>' \
	    '#include <simd/simd.h>' > "$@"

$(PCH): $(OUT)/Foundation.h $(TOOLCHAIN)
	@clang $(FLAGS) -x objective-c-header "$<" -o "$@.tmp"
	@mv "$@.tmp" "$@"

define compile
	@mkdir -p "$(@D)"
	@clang $(1) -MMD -MP -MT "$@" -MF "$@.d.tmp" -c "$<" -o "$@.tmp"
	@mv "$@.d.tmp" "$@.d"
	@mv "$@.tmp" "$@"
endef

$(call objects,$(CORE_OBJC)): $(OUT)/%.m.o: %.m $(PCH) $(RULES)
	$(call compile,$(FLAGS) -include-pch $(PCH))

$(call objects,$(CORE_C)): $(OUT)/%.c.o: %.c $(TOOLCHAIN) $(RULES)
	$(call compile,$(FLAGS))

$(TACTICS_OBJECTS): BREACH_FLAGS := -pedantic
$(TACTICS_OBJECTS) $(SPIDER_OBJECTS): $(OUT)/%.o: % $(TOOLCHAIN) $(RULES)
	$(call compile,-std=c17 -O2 -Wall -Wextra -Werror -x c -I games/signal-breach/game $(BREACH_FLAGS))

# If a dependency file is missing, compile its object again to recover it.
DEPS := $(wildcard $(addsuffix .d,$(OBJECTS)))
MISSING_DEPS := $(filter-out $(patsubst %.d,%,$(DEPS)),$(OBJECTS))
ifneq ($(MISSING_DEPS),)
$(MISSING_DEPS): FORCE
endif
-include $(DEPS)

# Directory prerequisites trigger a relink when a wildcard source is removed.
CORE_LINK := $(CORE_OBJECTS)
$(OUT)/UnitChecks: $(CORE_LINK) $(CORE_DIRS) resources/Info.plist $(RULES)
	@clang $(CORE_LINK) $(addprefix -framework ,Foundation QuartzCore CoreGraphics CoreText SceneKit ImageIO) \
	    -sectcreate __TEXT __info_plist resources/Info.plist -o "$@.tmp"
	@mv "$@.tmp" "$@"

$(OUT)/BreachTacticsTests: $(TACTICS_OBJECTS)
	@clang $^ -o "$@.tmp"
	@mv "$@.tmp" "$@"

$(OUT)/BreachSpiderTests: $(SPIDER_OBJECTS)
	@clang $^ -o "$@.tmp"
	@mv "$@.tmp" "$@"

.PHONY: check-campaign-rigs
check-campaign-rigs: $(OUT)/check-campaign-rigs $(OUT)/BreachAttackMotionTests
	@"$(OUT)/BreachAttackMotionTests"
	@"$(OUT)/check-campaign-rigs" games/signal-breach/models $(if $(RIG_PROOF),"$(RIG_PROOF)")

$(OUT)/BreachAttackMotionTests: games/signal-breach/tests/BreachAttackMotionTests.c games/signal-breach/cgame/BreachAttackMotion.h $(wildcard games/signal-breach/game/BreachContactTiming.h)
	@mkdir -p "$(@D)"
	@clang -std=c11 -O2 -Wall -Wextra -Werror "$<" -o "$@"
$(OUT)/check-campaign-rigs: $(BREACH_TOOLS)/check-campaign-rigs.m $(BREACH_TOOLS)/ModelChecks.m \
        $(addsuffix .m,$(BREACH_ENEMIES)) games/signal-breach/cgame/BreachEnemyArt.m \
        games/signal-breach/cgame/BreachCampaignRig.m sources/skeletal/Skeletal.m \
        plugins/locomotion/client/Locomotion.m $(TOOLCHAIN) $(RULES) \
        $(BREACH_TOOLS)/ModelChecks.h $(addsuffix .h,$(BREACH_ENEMIES)) \
        games/signal-breach/cgame/BreachEnemyArt.h games/signal-breach/cgame/BreachCampaignRig.h games/signal-breach/cgame/BreachCampaignStances.inc \
        games/signal-breach/cgame/BreachAttackMotion.h $(wildcard games/signal-breach/game/BreachContactTiming.h) \
        sources/skeletal/Skeletal.h plugins/locomotion/Locomotion.h
	@mkdir -p "$(@D)"
	@clang $(FLAGS) -Isources/skeletal $(filter %.m,$^) -framework Foundation -framework AppKit -framework SceneKit -o "$@"
