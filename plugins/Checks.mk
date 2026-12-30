# Headless plugin checks. The application and its resources are not required.
out := build/PluginChecks
.PHONY: check mesh vehicle tracks grid vehicle-damage locomotion sandbox procedural capture capture-video bsp-geometry bsp-visibility bsp-metal
check: mesh vehicle tracks grid vehicle-damage locomotion sandbox procedural capture bsp-geometry bsp-visibility

mesh: $(out)/MeshTests
	@$<
$(out)/MeshTests: plugins/mesh/tests/MeshTests.m plugins/mesh/MeshBuilder.m plugins/mesh/MeshVolume.m plugins/mesh/Mesh.h

bsp-geometry: $(out)/BSPDrawBatchTests
	@$<
$(out)/BSPDrawBatchTests: plugins/bsp/tests/BSPDrawBatchTests.m plugins/bsp/render/BSPGeometry.m plugins/bsp/render/BSPGeometry.h plugins/bsp/render/BSPFormat.h plugins/mesh/Mesh.h
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra -Isources/world $(filter %.m,$^) -framework Foundation -framework SceneKit -framework CoreGraphics -o $@

bsp-visibility: $(out)/BSPVisibilityTests
	@$<
$(out)/BSPVisibilityTests: plugins/bsp/tests/BSPVisibilityTests.m plugins/bsp/render/BSPVisibility.m plugins/bsp/render/BSPQuake3Visibility.m plugins/bsp/render/BSPVisibilityBatches.m plugins/bsp/render/BSPFormat.h plugins/bsp/render/BSPGeometry.h
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra -Isources/world $(filter %.m,$^) -framework Foundation -framework SceneKit -o $@

# Opt-in headless native-depth test for the real BSP Metal world draw.
bsp-metal: $(out)/BSPMetalTests
	@$<
$(out)/BSPMetalTests: plugins/bsp/tests/BSPMetalTests.m plugins/bsp/render/BSPMetal.m plugins/bsp/render/BSPQuake3.m plugins/bsp/render/BSPQuake3Visibility.m plugins/bsp/render/BSPVisibility.m plugins/bsp/render/BSPVisibilityBatches.m plugins/bsp/render/BSPGeometry.m plugins/bsp/render/BSPPatchGrid.m sources/world/World.m plugins/mesh/Mesh.h plugins/bsp/render/BSPWorld.h plugins/bsp/render/BSPGeometry.h plugins/bsp/render/BSPFormat.h plugins/bsp/render/BSPPatchGrid.h sources/world/World.h | $(out)/shaders/BSP.metallib
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra -Isources/world -Iplugins/mesh -Iplugins/bsp/render $(filter %.m,$^) -framework Foundation -framework AppKit -framework SceneKit -framework Metal -framework MetalKit -framework CoreGraphics -framework ImageIO -o $@
$(out)/shaders/BSP.metallib: plugins/bsp/shaders/BSP.metal tools/build-bsp-shader.sh
	@tools/build-bsp-shader.sh macosx "$@"

vehicle: $(out)/VehicleTests
	@$<
$(out)/VehicleTests: plugins/vehicle/tests/VehicleTests.m plugins/vehicle/Vehicle.m plugins/vehicle/Vehicle.h

tracks: $(out)/TracksTests
	@$<
$(out)/TracksTests: plugins/tracks/tests/TracksTests.m $(wildcard plugins/tracks/*.m) plugins/tracks/Tracks.h plugins/procedural/Noise.m plugins/procedural/Procedural.h

grid: $(out)/GridTests
	@$<
$(out)/GridTests: plugins/grid/tests/GridTests.c plugins/grid/game/Grid.m plugins/grid/Grid.h

locomotion: $(out)/LocomotionTests $(out)/CourseTests
	@$(out)/LocomotionTests
	@$(out)/CourseTests
$(out)/CourseTests: plugins/locomotion/tests/CourseTests.c plugins/locomotion/review/Course.c plugins/locomotion/review/LocomotionReview.h plugins/locomotion/Locomotion.h
$(out)/LocomotionTests: plugins/locomotion/tests/LocomotionTests.c plugins/locomotion/review/Course.c plugins/locomotion/review/LocomotionReview.h $(wildcard plugins/locomotion/client/*.m) plugins/locomotion/Locomotion.h

sandbox: $(out)/SandboxTests
	@$<
$(out)/SandboxTests: plugins/sandbox/tests/SandboxTests.m $(wildcard plugins/sandbox/*.m) plugins/sandbox/Sandbox.h plugins/locomotion/client/Locomotion.m plugins/locomotion/Locomotion.h
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra -Iplugins/sandbox -Iplugins/locomotion -Isources/world $(filter %.m,$^) -framework Foundation -framework SceneKit -o $@

$(out)/GridTests $(out)/LocomotionTests $(out)/CourseTests:
	@mkdir -p $(@D)
	@clang -x c -std=c17 -Wall -Wextra -Werror $(filter %.c %.m,$^) -o $@

vehicle-damage: $(out)/VehicleDamageTests
	@$<
$(out)/VehicleDamageTests: frameworks := -framework CoreGraphics
$(out)/VehicleDamageTests: plugins/vehicle-damage/tests/VehicleDamageTests.m plugins/vehicle-damage/VehicleDamage.m plugins/vehicle-damage/VehicleDamage.h

procedural: $(out)/ProceduralTests
	@$<
$(out)/ProceduralTests: frameworks := -framework AppKit -framework CoreGraphics
$(out)/ProceduralTests: plugins/procedural/tests/ProceduralTests.m plugins/procedural/Noise.m plugins/procedural/ProceduralTextures.m plugins/procedural/Procedural.h

capture: $(out)/CaptureTests
	@$<
capture-video: $(out)/CaptureTests
	@$< --video
$(out)/CaptureTests: frameworks := -framework AVFoundation -framework CoreVideo -framework CoreMedia -framework CoreGraphics
$(out)/CaptureTests: plugins/capture/tests/CaptureTests.m plugins/capture/Capture.m plugins/capture/Capture.h

# Shared, actual SceneKit material/uniform binding used in Driftline and Harbor interiors.
.PHONY: world-probe
world-probe: $(out)/WorldProbeMaterialTests
	@$<
$(out)/WorldProbeMaterialTests: plugins/bsp/tests/WorldProbeMaterialTests.m sources/world/WorldProbeMaterial.m sources/world/WorldProbeMaterial.h

$(out)/%Tests:
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra $(filter %.m,$^) -framework Foundation -framework SceneKit $(frameworks) -o $@
