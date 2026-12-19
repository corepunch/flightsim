# Static inputs trigger compilation. Missions and district data are read on every run.
include plugins/buildings/Buildings.mk
game := games/harbor-district
root := build/HarborChecks
build := $(root)$(if $(review),/Reviews/$(review))
rules := $(game)/Tests/Checks.mk tools/swift-output-map.py $(buildings)/Buildings.mk $(buildings)/src
bridge := $(game)/Swift/SimulationBridge.h
headers := $(bridge) $(buildings)/src/LCPhotoRecord.h $(buildings)/src/LCFacade.h $(buildings)/src/BuildingAO.h sources/shared/Shared.h
sources := $(building_swift) $(addprefix $(game)/Swift/,TerrainPlan.swift CitySectors.swift CarDamage.swift \
    CityMap.swift World.swift Mission.swift ElevatedRail.swift RoadDetails.swift RegionalBridges.swift \
    CarPhysics.swift CarTransition.swift CityMesh.swift DistrictDefinition.swift Buildings/WindowDamage.swift \
    MotionLibrary.swift Transit.swift)
checks := $(addprefix $(game)/Tests/,DistrictTests.swift SectorTests.swift Checks.swift \
    BuildingTests.swift InteriorTests.swift PlacementTests.swift GroundTests.swift \
    Playthrough.swift GlassTests.swift FacadeCutFixture.swift PedestrianTests.swift TrafficTests.swift)

module_cache = -module-cache-path $(root)/ModuleCache
swift_flags = $(module_cache) -enable-batch-mode -incremental -emit-dependencies
objects = $(addprefix $(1)/,$(notdir $(2:.swift=.o)))

.DELETE_ON_ERROR:
groups := playthrough district buildings simulation
.PHONY: check assets storefronts architecture facades geometry survey metal $(groups) FORCE
check: $(groups) survey assets

# These checks only read the source library and shipped textures.
assets: storefronts architecture facades
storefronts:
	@python3 -B $(game)/Tests/check-storefronts.py
architecture:
	@python3 -B $(game)/Tests/check-architecture.py
facades:
	@python3 -B $(game)/Tests/check-facade-catalog.py --assets-only

geometry: $(build)/checks
	@$< geometry
buildings: geometry
survey:
	@python3 -B $(game)/Tests/check-survey.py
metal: $(build)/checks
	@$< --check-metal
$(groups): $(build)/checks | metal
	@$< $@

$(build)/toolchain: FORCE
	@mkdir -p $(@D)
	@{ swiftc --version 2>&1 && xcrun --show-sdk-path; } > $@.tmp
	@if cmp -s $@.tmp $@; then rm $@.tmp; else mv $@.tmp $@; fi

# Emit the testable interface independently. The checks can compile while
# Swift specializes the simulation math used in the full traffic laps.
simulation := $(build)/Simulation
interface := $(simulation)/HarborSimulation.swiftmodule
runtime := $(call objects,$(simulation),$(sources))
simulation_flags := -module-name HarborSimulation -enable-testing -import-objc-header $(bridge) \
    -Osize -assert-config Debug -Xfrontend -disable-llvm-optzns

$(interface): $(sources) $(headers) $(build)/toolchain $(rules)
	@mkdir -p $(@D)
	@swiftc $(module_cache) $(simulation_flags) -whole-module-optimization -emit-module \
		-Xfrontend -experimental-skip-non-inlinable-function-bodies-without-types -emit-module-path $@ $(sources)

# Ask the incremental driver to reconstruct any individually missing object.
missing = $(if $(filter-out $(wildcard $(1)),$(1)),FORCE)
$(simulation)/compiled: $(sources) $(headers) $(build)/toolchain $(rules) $(call missing,$(runtime))
	@python3 tools/swift-output-map.py $(@D) $(sources)
	@swiftc $(swift_flags) -j8 -output-file-map $(@D)/outputs.json $(simulation_flags) -c $(sources)
	@touch $@

# Test bodies need assertions and fast compilation. Keep their dependency
# graph separate so editing a check never invalidates simulation objects.
# Match the simulation's Clang importer (-Os) to build the SDK modules once.
test_objects := $(call objects,$(build)/Tests,$(checks))
$(build)/Tests/compiled: $(checks) $(interface) $(build)/toolchain $(rules) $(call missing,$(test_objects))
	@python3 tools/swift-output-map.py $(@D) $(checks)
	@swiftc $(swift_flags) -j5 -output-file-map $(@D)/outputs.json -Onone -Xcc -Os \
		-I $(simulation) -module-name HarborChecks -c $(checks)
	@touch $@

$(build)/LCPhotoRecord.o: $(buildings)/src/LCPhotoRecord.m $(buildings)/src/LCPhotoRecord.h $(build)/toolchain $(rules)
	@clang -fobjc-arc -MMD -MP -c $< -o $@
-include $(build)/LCPhotoRecord.d

$(build)/checks: $(simulation)/compiled $(build)/Tests/compiled $(build)/LCPhotoRecord.o
	@swiftc $(test_objects) $(runtime) $(build)/LCPhotoRecord.o -o $@

# Review callers own temporary output directories. Keep compilation and
# dependency files here so deleting a capture never forces a rebuild.
ifneq ($(review),)
$(eval $(call buildings_library,$(build),clang,-fobjc-arc,$(build)/toolchain))
review_inputs := $(building_swift) $(building_scene) $(wildcard $(game)/Swift/*.swift $(game)/Swift/Buildings/*.swift) $(game)/Tests/$(review).swift
ifeq ($(review),SurveyReview)
review_inputs += $(game)/Tests/FacadeCutFixture.swift
endif
ifneq ($(filter VehicleLineup CheckPanelPaint,$(review)),)
review_inputs += $(game)/Tests/VehicleBudget.swift
endif
review_headers := $(building_headers) $(wildcard $(buildings)/scene-kit/*.h $(buildings)/src/*.h) $(wildcard $(game)/Swift/*.h $(game)/Swift/Buildings/*.h) sources/shared/Shared.h sources/render/SkyPanorama.h sources/world/World.h
support := $(addprefix $(build)/,sources/world/World.o sources/common/Localization.o sources/shared/FileSystem.o)

$(build)/%.o: %.m $(build)/toolchain $(rules)
	@mkdir -p $(@D)
	@clang -fobjc-arc -Isources/common -Isources/shared -MMD -MP -c $< -o $@
-include $(support:.o=.d)

$(build)/review: $(review_inputs) $(review_headers) $(game)/Swift $(game)/Swift/Buildings $(support) $(build)/libLibertyBuildings.a $(rules)
	@python3 tools/swift-output-map.py $(build) $(review_inputs)
	@swiftc $(swift_flags) -j8 -output-file-map $(build)/outputs.json $(if $(filter CityProfile,$(review)),-O,-Onone) \
		-import-objc-header $(game)/Swift/GameBridge.h -module-name $(review) -c $(review_inputs)
	@swiftc $(call objects,$(build),$(review_inputs)) $(support) $(build)/libLibertyBuildings.a -o $@
endif

.PHONY: sources
sources:
	@echo $(abspath $(sources))
