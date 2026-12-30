# Static inputs trigger compilation. Missions and district data are read on every run.
include plugins/buildings/Buildings.mk
include plugins/city/City.mk
game := games/harbor-district
root := build/HarborChecks
build := $(root)
tests := $(game)/tests
rules := $(tests)/Checks.mk $(buildings)/Buildings.mk $(city)/City.mk
native := plugins/vehicle/Vehicle.m plugins/locomotion/client/Locomotion.m $(wildcard plugins/sandbox/*.m) sources/shared/FileSystem.m sources/shared/LocalPreviewStorage.m sources/skeletal/SkeletalCharacterMotion.m $(city_src) $(addprefix $(game)/cgame/,HTypes.m HAudioPolicy.m HData.m HMission.m HCheckpoint.m HCamera.m HInputControls.m HNavigationGuide.m HWorld.m HCityResponse.m HResponseRoster.m HServiceDock.m HDelivery.m HDeliveryRun.m \
    HMotion.m HAction.m HCharacterAnimation.m HPerson.m HPedestrians.m HPhysics.m HDamage.m HTraffic.m HTransit.m HTransition.m)
objects = $(addprefix $(build)/,$(1:.m=.o))
native_objects := $(call objects,$(native))
checks := $(tests)/Checks.m $(tests)/Fixtures.m $(tests)/Playthrough.m $(wildcard $(tests)/*Tests.m)
people := sources/skeletal/Skeletal.m sources/skeletal/SkeletalSceneMotion.m plugins/character-pack/SkeletalLocalCharacterPack.m
test_objects := $(call objects,$(checks) $(people) $(game)/cgame/HCharacterVisual.m)

.DELETE_ON_ERROR:
groups := playthrough district buildings simulation
.PHONY: check assets storefronts architecture facades geometry survey urban metal $(groups) FORCE
check: audio-policy checkpoint character-actions character-animation review-worker-budget $(groups) survey assets urban

.PHONY: review-worker-budget
review-worker-budget:
	@python3 -B $(tests)/test-review-workers.py

# Real enter/leave lifecycle and rendered BSP rooms, using the ordinary display session.
# Both addresses use the same source, ordinary city/session entry and renderer.
.PHONY: prepare-public-interior-review grand-meridian-review st-elian-review
prepare-public-interior-review:
	@$(MAKE) -f $(tests)/Checks.mk root=$(root) review=GrandMeridianReview $(root)/Reviews/GrandMeridianReview/review
	@mkdir -p $(root)/Reviews/GrandMeridianReview/games/harbor-district/strings
	@cp $(game)/game.json $(root)/Reviews/GrandMeridianReview/games/harbor-district/game.json
	@cp $(game)/strings/en.json $(root)/Reviews/GrandMeridianReview/games/harbor-district/strings/en.json

.PHONY: first-frame-memory
# Keep shipping optimization flags in their own object tree, including
# the Buildings archive. Review objects otherwise use the diagnostic build.
first-frame-memory:
	@$(MAKE) -f $(tests)/Checks.mk root=$(root)/Optimized startup_release=1 prepare-public-interior-review
	@HARBOR_FIXED_HOUR=12 $(root)/Optimized/Reviews/GrandMeridianReview/review "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" $(root)/Startup --startup

# Keep the historical scene-overlay measurement independently reproducible.
display_resources ?= $(abspath build/HarborDistrict.app/Contents/Resources)
.PHONY: first-display-memory first-compact-display-memory display-cycle-memory actor-memory actor-comparison actor-frames display-interior-memory
display_map = $(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)
display_hud = $(display_resources)/shaders/TriangleHUD.metallib
display_review = $(display_root)/Reviews/GrandMeridianReview
# Link the game pack once. Frame readback is opt-in and never shares a
# process with a cost sample. The reference keeps its original depth target.
define prepare_display
	@test -s "$(display_hud)" && test -s "$(display_resources)/city/$(notdir $(display_map))/City.metallib" || { echo "Build GAME=harbor-district ./build.sh first"; exit 1; }
	@$(MAKE) -f $(tests)/Checks.mk root=$(display_root) startup_release=1 empty_models=$(empty_models) prepare-public-interior-review
	@ln -shfn "$(display_resources)/city" "$(display_review)/city"
endef
actor-memory actor-comparison actor-frames: display_root = $(root)/ActorStudy/Optimized
actor-memory actor-comparison actor-frames: empty_models = 1
actor-memory actor-comparison:
	$(prepare_display)
	@python3 -B $(tests)/actor_memory.py --review $(display_review)/review \
	    --map "$(display_map)" --hud "$(display_hud)" --output $(root)/ActorStudy/results/game \
	    --rounds $(or $(actor_rounds),4) $(if $(filter actor-comparison,$@),--compare)
actor-frames:
	$(prepare_display)
	@for arm in scene metal; do \
	    HARBOR_FIXED_HOUR=$(or $(hour),12) HARBOR_FIXED_WEATHER=$(or $(weather),clear) \
	    HARBOR_DISPLAY_REFERENCE=$$([ "$$arm" = scene ] && echo 1 || echo 0) HARBOR_DISPLAY_LIBRARY="$(display_hud)" \
	    $(display_review)/review "$(display_map)" $(root)/ActorStudy/frames/$$arm --actor-frames || exit 1; \
	done
	@python3 -B $(tests)/actor_frames.py $(root)/ActorStudy/frames/scene $(root)/ActorStudy/frames/metal \
	    $(root)/ActorStudy/frames/comparison.json

first-compact-display-memory:
	@CITY_VIEW_METRES=100 $(MAKE) -f $(tests)/Checks.mk root=$(root) first-display-memory
first-display-memory: display_run = $(root)/DisplayStartup --startup-display
display-cycle-memory: display_run = $(root)/DisplayCycle --display-cycle
display-interior-memory: display_run = $(root)/DisplayInterior --resident-display
first-display-memory display-cycle-memory display-interior-memory: display_root = $(root)/Optimized
first-display-memory display-cycle-memory display-interior-memory:
	$(prepare_display)
	@HARBOR_FIXED_HOUR=12 HARBOR_DISPLAY_LIBRARY="$(display_hud)" \
	    $(display_review)/review "$(display_map)" $(display_run)

grand-meridian-review: prepare-public-interior-review
	@HARBOR_FIXED_HOUR=12 HARBOR_REVIEW_INTERIOR=grand-meridian $(root)/Reviews/GrandMeridianReview/review "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" $(root)/GrandMeridian

st-elian-review: prepare-public-interior-review
	@HARBOR_FIXED_HOUR=12 HARBOR_REVIEW_INTERIOR=st-elian $(root)/Reviews/GrandMeridianReview/review "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" $(root)/StElian

# Opt-in actual city startup parity, with a byte-equivalent state trace.
.PHONY: review-session-startup
review-session-startup:
	@$(MAKE) -f $(tests)/Checks.mk root=$(root) review=SessionStartupReview $(root)/Reviews/SessionStartupReview/review
	@mkdir -p $(root)/SessionStartup
	@python3 -B $(tests)/test-review-workers.py $(root)/Reviews/SessionStartupReview/review
	@HARBOR_FIXED_HOUR=12 $(root)/Reviews/SessionStartupReview/review "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" display $(root)/SessionStartup/display.bin
	@HARBOR_FIXED_HOUR=12 $(root)/Reviews/SessionStartupReview/review "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" simulation $(root)/SessionStartup/simulation.bin
	@cmp $(root)/SessionStartup/display.bin $(root)/SessionStartup/simulation.bin

.PHONY: checkpoint checkpoint-world
checkpoint: $(build)/checks
	@$< checkpoint
checkpoint-world: $(build)/checks | metal
	@$< checkpoint-world

# These checks only read the source library and shipped textures.
assets: storefronts architecture facades sky
.PHONY: sky
sky:
	@python3 -B $(city)/tests/check-sky-packer.py
storefronts:
	@python3 -B $(city)/tests/check-storefronts.py
	@python3 -B $(city)/tests/check-storefront-relief.py
architecture:
	@python3 -B $(city)/tests/check-architecture.py
	@python3 -B $(city)/tests/check-night-marquees.py
facades:
	@python3 -B $(city)/tests/check-facade-catalog.py --assets-only

# Render the real city's lamp with and without that caster on the identical frame.
.PHONY: shadow-stability
shadow-stability:
	@$(MAKE) -f $(tests)/Checks.mk root=$(root) review=ShadowStabilityReview $(root)/Reviews/ShadowStabilityReview/review
	@for hour in 10 12 14; do HARBOR_FIXED_HOUR=$$hour HARBOR_FIXED_WEATHER=clear $(root)/Reviews/ShadowStabilityReview/review "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" $(shadow_review_args) || exit $$?; done

# Additional independently testable oblique physical receiver at 15:00.
# The historical follow-camera route was not a valid illuminated witness
# at this angle in both original and reduced map tests; never lower its
# contrast gate. This diagnostic keeps the other real site and tests the
# original full-size reference and current production size independently.
.PHONY: shadow-stability-afternoon
shadow-stability-afternoon:
	@$(MAKE) -f $(tests)/Checks.mk root=$(root) review=ShadowStabilityReview $(root)/Reviews/ShadowStabilityReview/review
	@HARBOR_FIXED_HOUR=15 HARBOR_FIXED_WEATHER=clear $(root)/Reviews/ShadowStabilityReview/review "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" $(shadow_review_args) --oblique-only --baseline-2560
	@HARBOR_FIXED_HOUR=15 HARBOR_FIXED_WEATHER=clear $(root)/Reviews/ShadowStabilityReview/review "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" $(shadow_review_args) --oblique-only

# Explicit private service test; the real cooked map must have yardService.
.PHONY: delivery-kernel delivery-world
$(root)/delivery-kernel: $(game)/cgame/HDeliveryRun.m $(game)/cgame/HDeliveryRun.h $(tests)/DeliveryRunTest.c
	@mkdir -p $(@D)
	@clang -x c -std=c11 -O2 -Wall -Wextra -Werror -I$(game)/cgame $(game)/cgame/HDeliveryRun.m $(tests)/DeliveryRunTest.c -lm -o $@
delivery-kernel: $(root)/delivery-kernel
	@$<
delivery-world: | metal
	@$(MAKE) -f $(tests)/Checks.mk root=$(root) review=DeliveryWorldReview $(root)/Reviews/DeliveryWorldReview/review
	@mkdir -p $(root)/DeliveryWorld
	@python3 $(tests)/delivery-fixture.py "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" $(root)/DeliveryWorld/fixture.json
	@$(root)/Reviews/DeliveryWorldReview/review "$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena)" $(root)/DeliveryWorld/fixture.json $(root)/DeliveryWorld/poses.csv $(root)/DeliveryWorld/parser

.PHONY: character-actions character-animation-core character-animation
character-actions character-animation-core character-animation: $(build)/checks
	@$< $@

.PHONY: character-pack-check
character-pack-check:
	@$(MAKE) -f $(tests)/Checks.mk root=$(root) review=CharacterPackReview $(root)/Reviews/CharacterPackReview/review
	@$(MAKE) -f $(tests)/Checks.mk root=$(root) review=CharacterSkinningGPUReview $(root)/Reviews/CharacterSkinningGPUReview/review
	@$(root)/Reviews/CharacterPackReview/review --lifetime-only
	@$(root)/Reviews/CharacterSkinningGPUReview/review

.PHONY: player player-grade pedestrian-traffic pedestrian-traffic-world civilian-vehicles
civilian-vehicles: $(build)/checks | metal
	@$< civilian-vehicles
pedestrian-traffic-world: $(build)/checks | metal
	@$< pedestrian-traffic-world
pedestrian-traffic: $(build)/checks walk-access
	@$< pedestrian-traffic
player: $(build)/checks | metal
	@$< player
player-grade: $(build)/checks | metal
	@$< player-grade

geometry: $(build)/checks
	@$< geometry
buildings: geometry
$(build)/ground-cell-record: $(city)/tests/GroundCellStorageTest.c $(city)/src/CityGroundStorage.h
	@mkdir -p $(@D)
	@$(CC) -std=c11 -O2 -Wall -Wextra -Werror $< -lm -o $@

$(build)/ground-word-index: $(city)/tests/GroundWordIndexTest.c sources/shared/WordIndex.h
	@mkdir -p $(@D)
	@$(CC) -std=c11 -O2 -Wall -Wextra -Werror $< -o $@

survey: $(build)/ground-cell-record $(build)/ground-word-index
	@$(build)/ground-cell-record
	@$(build)/ground-word-index
	@python3 -B $(city)/tests/check-survey.py
urban:
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-survey-square.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-urban-design.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-through-left-yields.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-neighborhoods.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-park-landscape.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-pedestrian-network.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-industrial-yards.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-yard-finishes.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-industrial-work.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-carports.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-home-parking.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-curb-balance.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-service-facades.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-exposed-side-windows.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-industrial-landmarks.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-private-gardens.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-private-hedges.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-court-greens.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-public-spaces.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-shore-scenes.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-district-wear.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-signal-groups.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-transport.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-outer-lanes.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-traffic-regulations.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-bus-services.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-road-hardware.py
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-road-markings.py
.PHONY: navigation
navigation:
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-navigation.py $(if $(map),--map $(map))
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-cooked-pedestrian-network.py $(if $(map),--map $(map))
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-landmarks.py $(if $(map),--map $(map))
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-headland-goals.py $(if $(map),--map $(map))
	@uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements $(city)/tools/city/requirements.txt -- python -B $(city)/tests/check-working-courts.py $(if $(map),--map $(map))
metal: $(build)/checks
	@$< --check-metal
$(groups): $(build)/checks | metal
	@$(build)/checks $@
simulation: walk-access

.PHONY: walk-access
walk-access: $(build)/walk-access
	@$<
$(build)/walk-access: $(tests)/WalkAccessTest.c $(game)/cgame/HWalkEdge.h
	@mkdir -p $(@D)
	@$(CC) -std=c11 -O2 -Wall -Wextra -Werror $< -lm -o $@

$(build)/toolchain: FORCE
	@mkdir -p $(@D)
	@{ echo "empty_models=$(empty_models)" && clang --version 2>&1 && xcrun --show-sdk-path; } > $@.tmp
	@if cmp -s $@.tmp $@; then rm $@.tmp; else mv $@.tmp $@; fi

$(build)/%.o: %.m $(build)/toolchain $(rules)
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall $(if $(filter 1,$(empty_models)),-DHARBOR_EMPTY_MODELS=1) $(if $(filter plugins/sky/render/HorizonTileSky.m plugins/city/native/CityPresentation.m,$<),-DHARBOR_NATIVE_REVIEW=1) -Isources/audio -Isources/skeletal -Iplugins/character-pack -Isources/common -Isources/shared -Isources/world -Isources/render -Isources/collision -Isources/refresh -Iplugins/sandbox -Iplugins/locomotion $(if $(startup_release),-O2 -g,$(if $(filter %/CityProfile.m,$<),-O2)) -MMD -MP -c $< -o $@
-include $(native_objects:.o=.d) $(test_objects:.o=.d)

$(eval $(call buildings_library,$(build),clang,-fobjc-arc $(if $(filter 1,$(empty_models)),-DHARBOR_EMPTY_MODELS=1) $(if $(startup_release),-O2 -g,-O1),$(build)/toolchain))
libraries := $(native_objects) $(build)/libLibertyBuildings.a
frameworks := -framework CoreText -framework Cocoa -framework SceneKit -framework SpriteKit -framework Metal -framework ImageIO -framework QuartzCore -framework Accelerate -framework AVFoundation

$(build)/checks: $(test_objects) $(libraries)
	@clang $(frameworks) $^ -o $@

# Fitted window repairs are checked against the actual cooked city's measured openings.
.PHONY: window-repairs
window-repairs: $(build)/window-repairs
	@$< $(if $(map),$(map),$(game)/data/maps/smena)/buildings.plan $(report)

$(build)/window-repairs: $(build)/$(buildings)/tests/WindowRepairReview.o $(build)/libLibertyBuildings.a
	@clang $(frameworks) $^ -o $@

# Actual Buildings data residency, native projections and all mesh LODs, with no renderer.
.PHONY: plan-residency
plan-residency: $(build)/plan-residency
	@$< $(if $(map),$(map),$(game)/data/maps/smena)/buildings.plan resident

$(build)/plan-residency: $(build)/$(buildings)/tests/PlanResidencyReview.o $(build)/libLibertyBuildings.a
	@clang $(frameworks) $^ -o $@

.PHONY: triangle-hud
triangle-hud: $(build)/triangle-hud
	@$< "$(or $(hud_library),$(display_resources)/shaders/TriangleHUD.metallib)"
$(build)/triangle-hud: $(call objects,$(tests)/TriangleHUDReview.m sources/common/HUDCanvas.m sources/common/HUDGlyphs.m sources/app/TriangleHUD.m)
	@clang $(frameworks) -framework MetalKit $^ -o $@
-include $(build)/$(tests)/TriangleHUDReview.d

.PHONY: chart-triangles
chart-triangles: $(build)/chart-triangles
	@$<
$(build)/chart-triangles: $(call objects,$(city)/tests/ChartTrianglesReview.m $(city)/native/CityChartTriangles.m)
	@clang $(frameworks) $^ -o $@
-include $(build)/$(city)/tests/ChartTrianglesReview.d

.PHONY: metal-motion metal-signals
metal-motion: $(build)/metal-motion
	@$<
metal-signals: $(build)/metal-signals
	@$<

metal_motion_review := $(call objects,$(addprefix $(city)/,tests/MetalMotionReview.m metal/LCMotion.m metal/LCTransit.m tools/metal/LCCookMotion.m src/RailWalkway.m \
    render/CityMaterials.m render/CityRender.m render/CityView.m render/ElevatedRailRenderer.m render/GarageRenderer.m render/NightWindowMasks.m \
    render/RailFinish.m render/RailInstances.m render/RailStationArt.m render/RailSteelwork.m \
    render/StreetBlockRenderer.m) plugins/mesh/MeshPickableAttributes.m)
metal_signal_review := $(call objects,$(addprefix $(city)/,tests/MetalSignalReview.m metal/LCSignals.m src/CityRoutes.m src/CityPointPath.m src/CityNavigation.m))
-include $(metal_motion_review:.o=.d) $(metal_signal_review:.o=.d)

$(build)/metal-motion: $(metal_motion_review) $(build)/libLibertyBuildings.a
	@clang $(frameworks) $^ -o $@

$(build)/metal-signals: $(metal_signal_review)
	@clang -framework Foundation $^ -o $@

# City survey ownership is checked with independent real native clients and
# temporary alternate package roots, without a presenting renderer.
.PHONY: survey-ownership
city-review-data ?= $(game)/data
survey-ownership: $(build)/survey-ownership
	@env -u HARBOR_FIXED_HOUR -u HARBOR_START_HOUR $< "$(if $(map),$(map),$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena))" "$(city-review-data)" live
	@env -u HARBOR_FIXED_HOUR -u HARBOR_START_HOUR $< "$(if $(map),$(map),$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena))" "$(city-review-data)" variants

$(build)/survey-ownership: $(build)/$(city)/tests/SurveyOwnershipReview.o $(call objects,$(city_src) sources/shared/FileSystem.m) $(build)/libLibertyBuildings.a
	@clang $(frameworks) $^ -o $@
-include $(build)/$(city)/tests/SurveyOwnershipReview.d

# Shared neutral Mesh/SceneKit adapter, exact cooked source index semantics.
.PHONY: compact-mesh building-vertex
building-vertex: $(build)/building-vertex
	@$<
$(build)/building-vertex: plugins/mesh/tests/BuildingVertexTests.c plugins/mesh/MeshBuildingVertex.h
	@mkdir -p $(@D)
	@$(CC) -std=c11 -O2 -Wall -Wextra -Werror $< -lm -o $@

compact-mesh: $(build)/compact-mesh building-vertex
	@$< "$(if $(map),$(map),$(or $(HARBOR_TEST_MAP),$(game)/data/maps/smena))" "$(city-review-data)" 137

$(build)/compact-mesh: $(build)/$(city)/tests/CompactMeshReview.o $(call objects,$(city_src) sources/shared/FileSystem.m) $(build)/libLibertyBuildings.a
	@clang $(frameworks) $^ -o $@
-include $(build)/$(city)/tests/CompactMeshReview.d

# The fitted regional roof equipment uses the actual cooked building plan.
.PHONY: roof-equipment
roof-equipment: $(build)/roof-equipment
	@$< $(if $(map),$(map),$(game)/data/maps/smena)/buildings.plan

$(build)/roof-equipment: $(build)/$(buildings)/tests/RoofEquipmentReview.o $(build)/libLibertyBuildings.a
	@clang $(frameworks) $^ -o $@

# Actual cooked warehouse materials and physically opaque service-bay geometry.
.PHONY: industrial-facades
industrial-facades: $(build)/industrial-facades
	@$< $(if $(map),$(map),$(game)/data/maps/smena)/buildings.plan

$(build)/industrial-facades: $(build)/$(buildings)/tests/IndustrialFacadeReview.o $(build)/libLibertyBuildings.a
	@clang $(frameworks) $^ -o $@

# The quest validator uses the production survey and world directly.
quests := $(build)/$(game)/tools/quests/CookQuests.o
logos := $(build)/$(game)/tools/vehicles/cook-vehicle-logos.o
-include $(quests:.o=.d) $(logos:.o=.d)
$(build)/cook-quests: $(quests) $(libraries)
	@clang -framework JavaScriptCore $(frameworks) $^ -o $@

$(build)/cook-vehicle-logos: $(logos)
	@clang -framework Foundation -framework CoreGraphics -framework ImageIO $^ -o $@

ifneq ($(review),)
review_dir := $(root)/Reviews/$(review)
ifneq ($(filter GrandMeridianReview StaticIndexReview SignalSurfaceReview,$(review)),)
review_mesh_library := $(review_dir)/shaders/MeshSurface.metallib
$(review_mesh_library): plugins/mesh/shaders/MeshSurface.metal tools/build-mesh-shader.sh
	@tools/build-mesh-shader.sh macosx "$@"
endif
ifeq ($(review),GrandMeridianReview)
review_bsp_library := $(review_dir)/shaders/BSP.metallib
$(review_bsp_library): plugins/bsp/shaders/BSP.metal tools/build-bsp-shader.sh
	@tools/build-bsp-shader.sh macosx "$@"
endif
ifeq ($(review),MarketRailAccessReview)
review_rail_library := $(review_dir)/shaders/RailInstances.metallib
$(review_rail_library): plugins/city/render/RailInstances.metal plugins/city/render/RailCover.h plugins/city/render/RailInstances.h tools/build-rail-instances-shader.sh
	@tools/build-rail-instances-shader.sh macosx "$@"
endif
review_frameworks += -framework MetalKit
render_native := plugins/sky/render/HorizonTileSky.m plugins/vehicle-damage/VehicleDamage.m $(city_render) $(people) $(addprefix $(game)/cgame/,HGuidance.m HRenderer.m HCharacterVisual.m HVehicleArt.m HVehicleDamage.m)
ifneq ($(filter NavigationReview CheckpointSessionReview ServiceResponseReview ClothWorldReview ClothReloadReview ScheduledRideReview OrdinaryTransitJourneyReview SessionStartupReview VehicleLampReview CharacterWorldReview PlayerActionsReview FittedParkingReview GrandMeridianReview LandmarkStreetReview,$(review)),)
render_native += $(addprefix $(game)/cgame/,HMap.m HHUD.m HPolygonMap.m HPolygonHUD.m HPolygonChart.m HSession.m HInterior.m HAudio.m) sources/audio/AudioSession.m sources/common/HUDLayout.m sources/common/HUDCanvas.m sources/common/HUDGlyphs.m sources/app/TriangleHUD.m sources/shared/EngineRegistry.m sources/render/TextureImages.m sources/world/WorldProbeMaterial.m plugins/bsp/BSP.m $(wildcard plugins/bsp/render/*.m) plugins/mesh/MeshBuilder.m
endif
support := $(call objects,$(render_native) sources/world/World.m sources/common/Localization.m)
ifneq ($(wildcard $(city)/tests/$(review).m),)
review_sources := $(city)/tests/$(review).m
else
review_sources := $(tests)/$(review).m $(tests)/Fixtures.m $(tests)/Review.m
ifeq ($(review),GrandMeridianReview)
review_sources += sources/app/FinalHUD.m
endif
ifeq ($(review),CharacterWorldReview)
review_sources += tools/review/NativeSceneMovie.m
review_frameworks += -framework CoreMedia -framework CoreVideo
endif
ifeq ($(review),CrowdReview)
review_sources += $(tests)/FacadeIdentityAudit.m
endif
ifneq ($(filter VehicleLineup CheckPanelPaint,$(review)),)
review_sources += $(tests)/VehicleBudget.m
endif
endif
review_objects := $(call objects,$(review_sources))
-include $(review_objects:.o=.d) $(support:.o=.d)
$(review_dir)/review: $(review_objects) $(support) $(libraries) | $(review_mesh_library) $(review_bsp_library) $(review_rail_library)
	@mkdir -p $(@D)
	@clang $(frameworks) $(review_frameworks) $^ -o $@
endif


# Numerical audio policy is portable; the live scene has its own audio pool.
.PHONY: audio-policy
audio-policy: $(build)/audio-policy
	@$<
$(build)/audio-policy: $(game)/cgame/HAudioPolicy.m $(tests)/AudioPolicyTest.c
	@mkdir -p $(@D)
	@clang -std=c11 -O2 -Wall -Wextra -x c $^ -lm -o $@

# Opt-in review binary uses the exact same voice graph with its offline
# test entry compiled only for this check, not for shipping game binaries.
.PHONY: audio-graph-review
audio-graph-review: $(build)/audio-graph-review
	@mkdir -p $(@D) $(build)/AudioReview
	@$< $(build)/AudioReview/harbor-game-mix.caf
$(build)/audio-graph-review: $(build)/$(tests)/AudioGraphReview.o $(build)/AudioGraphReview-HAudio.o $(build)/sources/audio/AudioSession.o $(build)/$(game)/cgame/HCharacterVisual.o $(call objects,$(people)) $(libraries)
	@clang $(frameworks) $^ -o $@
$(build)/AudioGraphReview-HAudio.o: $(game)/cgame/HAudio.m $(build)/toolchain $(rules)
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -DHARBOR_AUDIO_REVIEW=1 -Isources/audio -Isources/skeletal -Iplugins/character-pack -Isources/common -Isources/shared -Isources/world -Isources/render -Isources/collision -Isources/refresh -Iplugins/sandbox -Iplugins/locomotion -MMD -MP -c $< -o $@
