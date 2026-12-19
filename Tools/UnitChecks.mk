# Keep the headless test build independent of the application build.
.DEFAULT_GOAL := check
.DELETE_ON_ERROR:

OUT := build/UnitChecks
RULES := Tools/UnitChecks.mk
TOOLCHAIN := $(OUT)/toolchain
PCH := $(OUT)/Foundation.pch
FLAGS := -fobjc-arc -Wall -Wno-unused-function -mmacosx-version-min=13.0 \
         -IPlugins/BSP -ISources/World $(addprefix -ISources/,App Input Shared Common Net Mission Story Collision Shop)
CORE_DIRS := Sources/World Plugins/BSP/Render Sources/Shared Sources/Common Sources/Mission Sources/Story Sources/Shop
CORE_OBJC := Tools/UnitChecks.m Plugins/BSP/BSP.m $(wildcard $(addsuffix /*.m,$(CORE_DIRS))) Sources/App/StoreReceipt.m \
             $(addprefix Sources/Net/,NetMsg.m NetProtocol.m NetChannel.m NetTransport.m) Sources/Collision/HullPartTrace.m
CORE_C := $(wildcard Sources/Shared/*.c)
BREACH_RULES := Games/SignalBreach/Game/BreachRules.m Games/SignalBreach/Tests/BreachRulesTests.c
BREACH_TACTICS := Games/SignalBreach/Game/BreachTactics.m Games/SignalBreach/Tests/BreachTacticsTests.c
BREACH_SPIDER := Games/SignalBreach/Native/BreachSpiderGait.m Games/SignalBreach/Tests/BreachSpiderTests.m
objects = $(addprefix $(OUT)/,$(addsuffix .o,$(1)))
CORE_OBJECTS := $(call objects,$(CORE_OBJC) $(CORE_C))
RULES_OBJECTS := $(call objects,$(BREACH_RULES))
TACTICS_OBJECTS := $(call objects,$(BREACH_TACTICS))
SPIDER_OBJECTS := $(call objects,$(BREACH_SPIDER))
OBJECTS := $(CORE_OBJECTS) $(RULES_OBJECTS) $(SPIDER_OBJECTS) $(TACTICS_OBJECTS)

.PHONY: check check-core check-breach-rules check-breach-tactics check-breach-spider check-strings check-ships check-story FORCE
include Plugins/Buildings/Buildings.mk
check: check-footprints check-core check-breach-rules check-breach-tactics check-breach-spider check-strings check-ships check-story

check-core: $(OUT)/UnitChecks
	@./Tools/run-unit-checks.sh --run-core "$(RUN_DIR)" "$<"

check-breach-rules: $(OUT)/BreachRulesTests
	@"$<"

check-breach-tactics: $(OUT)/BreachTacticsTests
	@"$<"

check-breach-spider: $(OUT)/BreachSpiderTests
	@"$<"

check-strings:
	@python3 -I Tools/validate_strings.py

check-ships:
	@python3 -I Tools/validate_ships.py

check-story:
	@python3 -I Tools/test_story_continuity.py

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

$(RULES_OBJECTS) $(TACTICS_OBJECTS): BREACH_FLAGS := -pedantic
$(RULES_OBJECTS) $(SPIDER_OBJECTS) $(TACTICS_OBJECTS): $(OUT)/%.o: % $(TOOLCHAIN) $(RULES)
	$(call compile,-std=c17 -O2 -Wall -Wextra -Werror -x c -I Games/SignalBreach/Game $(BREACH_FLAGS))

# If a dependency file is missing, compile its object again to recover it.
DEPS := $(wildcard $(addsuffix .d,$(OBJECTS)))
MISSING_DEPS := $(filter-out $(patsubst %.d,%,$(DEPS)),$(OBJECTS))
ifneq ($(MISSING_DEPS),)
$(MISSING_DEPS): FORCE
endif
-include $(DEPS)

# Directory prerequisites trigger a relink when a wildcard source is removed.
$(OUT)/UnitChecks: $(CORE_OBJECTS) $(CORE_DIRS) Resources/Info.plist $(RULES)
	@clang $(CORE_OBJECTS) $(addprefix -framework ,Foundation QuartzCore CoreGraphics SceneKit ImageIO) \
	    -sectcreate __TEXT __info_plist Resources/Info.plist -o "$@.tmp"
	@mv "$@.tmp" "$@"

$(OUT)/BreachRulesTests: $(RULES_OBJECTS)
	@clang $^ -o "$@.tmp"
	@mv "$@.tmp" "$@"

$(OUT)/BreachTacticsTests: $(TACTICS_OBJECTS)
	@clang $^ -o "$@.tmp"
	@mv "$@.tmp" "$@"

$(OUT)/BreachSpiderTests: $(SPIDER_OBJECTS)
	@clang $^ -o "$@.tmp"
	@mv "$@.tmp" "$@"
