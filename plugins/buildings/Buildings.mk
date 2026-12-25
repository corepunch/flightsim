# Share one native archive per SDK with the game’s selected plugins.
buildings := plugins/buildings
building_src := $(wildcard $(buildings)/src/*.m)
building_scene := $(wildcard $(buildings)/scene-kit/*.m)
building_headers := $(buildings)/src/LCBuilding.h $(buildings)/scene-kit/LCScene.h $(buildings)/scene-kit/LCStaticVertex.h $(buildings)/scene-kit/LCScenePackedMesh.h
building_objects = $(patsubst $(buildings)/%.m,$(1)/Buildings/%.o,$(building_src) $(building_scene))

# Arguments are the target object directory, compiler, flags and toolchain stamp.
define buildings_library
$(1)/Buildings/%.o: $(buildings)/%.m $(buildings)/Buildings.mk $(4)
	@mkdir -p $$(@D)
	@$(2) $(3) -MMD -MP -c $$< -o $$@

$(1)/libLibertyBuildings.a: $(call building_objects,$(1)) $(buildings)/src $(buildings)/scene-kit $(buildings)/Buildings.mk
	@libtool -static -o $$@ $$(filter %.o,$$^)

-include $(patsubst %.o,%.d,$(call building_objects,$(1)))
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

# Renderer-only vertex conversion is also independently checked without Metal.
.PHONY: check-static-vertices
check-static-vertices: build/UnitChecks/StaticVertexTests
	@$<
build/UnitChecks/StaticVertexTests: $(buildings)/tests/StaticVertexTests.c $(buildings)/scene-kit/LCStaticVertex.m $(buildings)/scene-kit/LCStaticVertex.h $(buildings)/Buildings.mk
	@mkdir -p $(@D)
	@clang -x c -std=gnu11 -O2 -Wall -Wextra -Werror $(filter %.c %.m,$^) -o $@
