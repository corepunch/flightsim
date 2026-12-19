# macOS static kit and its photo catalogue contract. Hosts can override KIT or TEXTURE_DIR.
KIT ?= plugins/buildings
TEXTURE_DIR ?= $(KIT)/textures/facades
KIT_BUILD ?= build/LibertyBuildings
KIT_LIBRARY ?= $(KIT_BUILD)/libLibertyBuildings.a
kit_rules := $(KIT)/Standalone.mk
kit_dirs := $(KIT)/src $(KIT)/scene-kit
kit_headers := $(wildcard $(addsuffix /*.h,$(kit_dirs)))
kit_swift := $(wildcard $(addsuffix /*.swift,$(kit_dirs)))
kit_objects := $(patsubst $(KIT)/src/%.m,$(KIT_BUILD)/%.o,$(wildcard $(KIT)/src/*.m))
kit_frameworks := -framework Cocoa -framework SceneKit -framework ImageIO -framework QuartzCore
kit_flags := -fobjc-arc -O2 -Wall -Wextra -I$(KIT)/src -MMD -MP
$(KIT_BUILD)/%.o: $(KIT)/src/%.m $(kit_rules)
	@mkdir -p $(@D)
	@clang $(kit_flags) -c $< -o $@

$(KIT_BUILD)/Geometry.o: $(kit_swift) $(kit_headers) $(kit_dirs) $(kit_rules)
	@mkdir -p $(@D)
	@swiftc -parse-as-library -whole-module-optimization -module-name LibertyBuildings \
		-module-cache-path $(KIT_BUILD)/Modules -import-objc-header $(KIT)/scene-kit/Bridge.h \
		-emit-object $(kit_swift) -o $@

$(KIT_LIBRARY): $(kit_objects) $(KIT_BUILD)/Geometry.o $(kit_rules) $(KIT)/src
	@libtool -static -o $@ $(filter %.o,$^)

$(KIT_BUILD)/Specifications.o: $(KIT)/tests/Specifications.m $(kit_rules)
	@mkdir -p $(@D)
	@clang $(kit_flags) -c $< -o $@

$(KIT_BUILD)/Specifications: $(KIT_BUILD)/Specifications.o $(KIT_LIBRARY)
	@swiftc $^ $(kit_frameworks) -o $@

-include $(kit_objects:.o=.d) $(KIT_BUILD)/Specifications.d

.PHONY: check-building-specs
check-building-specs: $(KIT_BUILD)/Specifications
	@$< "$(TEXTURE_DIR)"
