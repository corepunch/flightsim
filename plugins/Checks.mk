# Headless plugin checks. The application and its resources are not required.
out := build/PluginChecks
.PHONY: check mesh vehicle tracks
check: mesh vehicle tracks

mesh: $(out)/MeshTests
	@$<
$(out)/MeshTests: plugins/mesh/tests/MeshTests.m plugins/mesh/MeshBuilder.m plugins/mesh/Mesh.h

vehicle: $(out)/VehicleTests
	@$<
$(out)/VehicleTests: plugins/vehicle/tests/VehicleTests.m plugins/vehicle/Vehicle.m plugins/vehicle/Vehicle.h

tracks: $(out)/TracksTests
	@$<
$(out)/TracksTests: plugins/tracks/tests/TracksTests.m $(wildcard plugins/tracks/*.m) plugins/tracks/Tracks.h

$(out)/%Tests:
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra $(filter %.m,$^) -framework Foundation -framework SceneKit -o $@
