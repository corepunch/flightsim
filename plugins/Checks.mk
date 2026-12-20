# Headless plugin checks. The application and its resources are not required.
out := build/PluginChecks
.PHONY: check mesh vehicle tracks grid vehicle-damage
check: mesh vehicle tracks grid vehicle-damage

mesh: $(out)/MeshTests
	@$<
$(out)/MeshTests: plugins/mesh/tests/MeshTests.m plugins/mesh/MeshBuilder.m plugins/mesh/Mesh.h

vehicle: $(out)/VehicleTests
	@$<
$(out)/VehicleTests: plugins/vehicle/tests/VehicleTests.m plugins/vehicle/Vehicle.m plugins/vehicle/Vehicle.h

tracks: $(out)/TracksTests
	@$<
$(out)/TracksTests: plugins/tracks/tests/TracksTests.m $(wildcard plugins/tracks/*.m) plugins/tracks/Tracks.h

grid: $(out)/GridTests
	@$<
$(out)/GridTests: plugins/grid/tests/GridTests.c plugins/grid/game/Grid.m plugins/grid/Grid.h
	@mkdir -p $(@D)
	@clang -x c -std=c17 -Wall -Wextra -Werror $(filter %.c %.m,$^) -o $@

vehicle-damage: $(out)/VehicleDamageTests
	@$<
$(out)/VehicleDamageTests: frameworks := -framework CoreGraphics
$(out)/VehicleDamageTests: plugins/vehicle-damage/tests/VehicleDamageTests.m plugins/vehicle-damage/VehicleDamage.m plugins/vehicle-damage/VehicleDamage.h

$(out)/%Tests:
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra $(filter %.m,$^) -framework Foundation -framework SceneKit $(frameworks) -o $@
