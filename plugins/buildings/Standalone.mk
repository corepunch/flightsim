# macOS static kit and its photo catalogue contract. Hosts can override KIT or TEXTURE_DIR.
KIT ?= plugins/buildings
TEXTURE_DIR ?= $(KIT)/textures
KIT_BUILD ?= build/LibertyBuildings
KIT_LIBRARY ?= $(KIT_BUILD)/libLibertyBuildings.a
kit_rules := $(KIT)/Standalone.mk
kit_dirs := $(KIT)/src $(KIT)/scene-kit
kit_sources := $(wildcard $(addsuffix /*.m,$(kit_dirs)))
kit_objects := $(patsubst $(KIT)/%.m,$(KIT_BUILD)/%.o,$(kit_sources))
kit_frameworks := -framework Cocoa -framework SceneKit -framework ImageIO -framework QuartzCore
kit_flags := -fobjc-arc -O2 -Wall -Wextra -I$(KIT)/src -MMD -MP
$(KIT_BUILD)/%.o: $(KIT)/%.m $(kit_rules)
	@mkdir -p $(@D)
	@clang $(kit_flags) -c $< -o $@

$(KIT_LIBRARY): $(kit_objects) $(kit_rules) $(kit_dirs)
	@libtool -static -o $@ $(filter %.o,$^)

$(KIT_BUILD)/Specifications.o: $(KIT)/tests/Specifications.m $(kit_rules)
	@mkdir -p $(@D)
	@clang $(kit_flags) -c $< -o $@

$(KIT_BUILD)/Specifications: $(KIT_BUILD)/Specifications.o $(KIT_LIBRARY)
	@clang -fobjc-arc $^ $(kit_frameworks) -o $@

-include $(kit_objects:.o=.d) $(KIT_BUILD)/Specifications.d

.PHONY: check-building-specs
check-building-specs: $(KIT_BUILD)/Specifications
	@$< "$(TEXTURE_DIR)"
