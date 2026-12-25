# Headless plugin checks. The application and its resources are not required.
out := build/PluginChecks
.PHONY: check mesh vehicle tracks grid vehicle-damage locomotion sandbox procedural capture capture-video bsp-geometry bsp-visibility bsp-render-loader
check: mesh vehicle tracks grid vehicle-damage locomotion sandbox procedural capture bsp-geometry bsp-visibility bsp-render-loader

mesh: $(out)/MeshTests
	@$<
$(out)/MeshTests: plugins/mesh/tests/MeshTests.m plugins/mesh/MeshBuilder.m plugins/mesh/Mesh.h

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

bsp-render-loader: $(out)/BSPRenderLoaderTests
	@$<
$(out)/BSPRenderLoaderTests: plugins/bsp/tests/BSPRenderLoaderTests.m plugins/bsp/BSP.m $(wildcard plugins/bsp/render/*.m) sources/shared/EngineRegistry.m sources/world/World.m $(wildcard plugins/bsp/render/*.h) sources/world/World.h sources/shared/Shared.h plugins/mesh/Mesh.h
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra -Isources/shared -Isources/world $(filter %.m,$^) -framework Cocoa -framework SceneKit -framework Metal -framework ImageIO -o $@

vehicle: $(out)/VehicleTests
	@$<
$(out)/VehicleTests: plugins/vehicle/tests/VehicleTests.m plugins/vehicle/Vehicle.m plugins/vehicle/Vehicle.h

tracks: $(out)/TracksTests
	@$<
$(out)/TracksTests: plugins/tracks/tests/TracksTests.m $(wildcard plugins/tracks/*.m) plugins/tracks/Tracks.h plugins/procedural/Noise.m plugins/procedural/Procedural.h

grid: $(out)/GridTests
	@$<
$(out)/GridTests: plugins/grid/tests/GridTests.c plugins/grid/game/Grid.m plugins/grid/Grid.h

locomotion: $(out)/LocomotionTests
	@$<
$(out)/LocomotionTests: plugins/locomotion/tests/LocomotionTests.c plugins/locomotion/client/Locomotion.m plugins/locomotion/Locomotion.h

sandbox: $(out)/SandboxTests
	@$<
$(out)/SandboxTests: plugins/sandbox/tests/SandboxTests.m $(wildcard plugins/sandbox/*.m) plugins/sandbox/Sandbox.h plugins/locomotion/client/Locomotion.m plugins/locomotion/Locomotion.h
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra -Iplugins/sandbox -Iplugins/locomotion -Isources/world $(filter %.m,$^) -framework Foundation -framework SceneKit -o $@

$(out)/GridTests $(out)/LocomotionTests:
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

$(out)/%Tests:
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra $(filter %.m,$^) -framework Foundation -framework SceneKit $(frameworks) -o $@
