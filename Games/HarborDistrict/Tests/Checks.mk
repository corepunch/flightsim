# Static inputs trigger compilation. Missions and district data are read on every run.
game := Games/HarborDistrict
build := build/HarborChecks
rules := $(game)/Tests/Checks.mk
bridge := $(game)/Swift/FlightBridge.h
sources := $(addprefix $(game)/Swift/,Flight.swift HarborRoads.swift Coast.swift Fleet.swift Interiors.swift World.swift MotionLibrary.swift Mission.swift DistrictDefinition.swift CitySectors.swift)
checks := $(addprefix $(game)/Tests/,Checks.swift InteriorTests.swift FleetTests.swift Playthrough.swift FlightTests.swift DistrictTests.swift SectorTests.swift PlacementTests.swift PedestrianTests.swift)

swift_inputs := $(sources) $(checks)
swift_objects := $(addprefix $(build)/,$(notdir $(swift_inputs:.swift=.o)))

.DELETE_ON_ERROR:
.PHONY: check district playthrough FORCE
check: district playthrough
district playthrough: $(build)/checks
	@$< $@

$(build)/toolchain: FORCE
	@mkdir -p $(@D)
	@{ swiftc --version 2>&1 && xcrun --show-sdk-path; } > $@.tmp
	@if cmp -s $@.tmp $@; then rm $@.tmp; else mv $@.tmp $@; fi

$(build)/ship.o: Sources/Shared/ShipMove.c $(build)/toolchain $(rules)
	@clang -std=c17 -O2 -MMD -MP -c $< -o $@

-include $(build)/ship.d

# Compile six batches in parallel and keep the link inputs beside the test binary.
$(build)/checks: $(swift_inputs) $(bridge) $(build)/ship.o $(rules)
	@cd $(build) && swiftc -j6 -enable-batch-mode -driver-batch-count 6 -Onone \
		-import-objc-header $(abspath $(bridge)) -module-name HarborChecks -c $(abspath $(swift_inputs))
	@swiftc $(swift_objects) $(build)/ship.o -o $@

# A manual map refresh reads the current data every time, independently of checks.
.PHONY: map
map: $(build)/harbor-map
	@$< $(build)/harbor.json
	@python3 -B $(game)/Tools/draw_waterfront.py $(build)/harbor.json $(build)/harbor.svg $(if $(reference),--reference "$(reference)")

$(build)/harbor-map: $(sources) $(game)/Tools/HarborMap.swift $(bridge) $(build)/ship.o $(rules)
	@swiftc -j4 -Onone -import-objc-header $(bridge) $(sources) $(game)/Tools/HarborMap.swift $(build)/ship.o -o $@
