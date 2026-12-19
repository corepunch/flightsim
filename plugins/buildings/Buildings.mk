# Link the native kit once per SDK. Swift clients specialize the survey
# pipeline for their own vertex and material types.
buildings := plugins/buildings
buildings_swift_dirs := $(buildings)/src $(buildings)/scene-kit
building_src := $(wildcard $(buildings)/src/*.m)
building_scene := $(wildcard $(buildings)/scene-kit/*.swift)
building_swift := $(wildcard $(buildings)/src/*.swift)
building_headers := $(buildings)/src/LCFacade.h $(buildings)/src/LCRollingShutter.h

# Arguments are the target object directory, compiler, flags and toolchain stamp.
define buildings_library
$(1)/Buildings/%.o: $(buildings)/src/%.m $(buildings)/Buildings.mk $(4)
	@mkdir -p $$(@D)
	@$(2) $(3) -MMD -MP -c $$< -o $$@

$(1)/libLibertyBuildings.a: $(patsubst $(buildings)/src/%.m,$(1)/Buildings/%.o,$(building_src)) $(buildings)/src $(buildings)/Buildings.mk
	@libtool -static -o $$@ $$(filter %.o,$$^)

-include $(patsubst $(buildings)/src/%.m,$(1)/Buildings/%.d,$(building_src))
endef

# Small CPU-only check for the flight survey adapter's geometry.
.PHONY: check-footprints
check-footprints: build/UnitChecks/Footprints
	@$<
footprint_objects := build/UnitChecks/Buildings/Footprints.o build/UnitChecks/Buildings/LCFootprint.o
build/UnitChecks/Footprints: $(footprint_objects)
	@clang -fobjc-arc $^ -framework Foundation -o $@

build/UnitChecks/Buildings/Footprints.o: $(buildings)/tests/Footprints.m
build/UnitChecks/Buildings/LCFootprint.o: $(buildings)/src/LCFootprint.m
$(footprint_objects): $(buildings)/Buildings.mk
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Werror -MMD -MP -c $(filter %.m,$^) -o $@
-include $(footprint_objects:.o=.d)
