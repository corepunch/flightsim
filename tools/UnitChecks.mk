# Keep the headless test build independent of the application build.
.DEFAULT_GOAL := check
.DELETE_ON_ERROR:

OUT := build/UnitChecks
RULES := tools/UnitChecks.mk
TOOLCHAIN := $(OUT)/toolchain
PCH := $(OUT)/Foundation.pch
FLAGS := -fobjc-arc -Wall -Wno-unused-function -mmacosx-version-min=13.0 \
         -Iplugins/bsp -Isources/world $(addprefix -Isources/,app input shared common net mission story collision shop)
CORE_DIRS := sources/world plugins/bsp/render sources/shared sources/common sources/mission sources/story sources/shop
CORE_OBJC := tools/UnitChecks.m plugins/bsp/BSP.m $(wildcard $(addsuffix /*.m,$(CORE_DIRS))) sources/app/StoreReceipt.m \
             $(addprefix sources/net/,NetMsg.m NetProtocol.m NetChannel.m NetTransport.m) sources/collision/HullPartTrace.m
CORE_C := $(wildcard sources/shared/*.c)
BREACH_RULES := games/signal-breach/Game/BreachRules.m games/signal-breach/Tests/BreachRulesTests.c
BREACH_SPIDER := games/signal-breach/Native/BreachSpiderGait.m games/signal-breach/Tests/BreachSpiderTests.m
objects = $(addprefix $(OUT)/,$(addsuffix .o,$(1)))
CORE_OBJECTS := $(call objects,$(CORE_OBJC) $(CORE_C))
RULES_OBJECTS := $(call objects,$(BREACH_RULES))
SPIDER_OBJECTS := $(call objects,$(BREACH_SPIDER))
OBJECTS := $(CORE_OBJECTS) $(RULES_OBJECTS) $(SPIDER_OBJECTS)

.PHONY: check check-core check-breach-rules check-breach-spider check-strings check-ships check-story FORCE
include plugins/buildings/Buildings.mk
check: check-footprints check-core check-breach-rules check-breach-spider check-strings check-ships check-story

check-core: $(OUT)/UnitChecks
	@./tools/run-unit-checks.sh --run-core "$(RUN_DIR)" "$<"

check-breach-rules: $(OUT)/BreachRulesTests
	@"$<"

check-breach-spider: $(OUT)/BreachSpiderTests
	@"$<"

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

$(RULES_OBJECTS): BREACH_FLAGS := -pedantic
$(RULES_OBJECTS) $(SPIDER_OBJECTS): $(OUT)/%.o: % $(TOOLCHAIN) $(RULES)
	$(call compile,-std=c17 -O2 -Wall -Wextra -Werror -x c -I games/signal-breach/Game $(BREACH_FLAGS))

# If a dependency file is missing, compile its object again to recover it.
DEPS := $(wildcard $(addsuffix .d,$(OBJECTS)))
MISSING_DEPS := $(filter-out $(patsubst %.d,%,$(DEPS)),$(OBJECTS))
ifneq ($(MISSING_DEPS),)
$(MISSING_DEPS): FORCE
endif
-include $(DEPS)

# Directory prerequisites trigger a relink when a wildcard source is removed.
$(OUT)/UnitChecks: $(CORE_OBJECTS) $(CORE_DIRS) resources/Info.plist $(RULES)
	@clang $(CORE_OBJECTS) $(addprefix -framework ,Foundation QuartzCore CoreGraphics SceneKit ImageIO) \
	    -sectcreate __TEXT __info_plist resources/Info.plist -o "$@.tmp"
	@mv "$@.tmp" "$@"

$(OUT)/BreachRulesTests: $(RULES_OBJECTS)
	@clang $^ -o "$@.tmp"
	@mv "$@.tmp" "$@"

$(OUT)/BreachSpiderTests: $(SPIDER_OBJECTS)
	@clang $^ -o "$@.tmp"
	@mv "$@.tmp" "$@"
