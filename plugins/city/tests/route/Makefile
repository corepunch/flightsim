# Optimize the game control and the authoring tool with the Harbor review archive.
override root := build/HarborChecks/Optimized
startup_release := 1
review := CityGameReference
include games/harbor-district/tests/Checks.mk
rc := plugins/city/tests/route
rcout := build/CityRoute
citycook := plugins/city/tools/metal
geometry_cook := $(call objects,$(addprefix $(citycook)/,RCCookWorld.m RCPackGeometry.m RCWeld.m RCCookMaterials.m RCTextures.m))
author := $(call objects,$(addprefix $(rc)/,RCCook.m RCParked.m RCPrograms.m RCShader.m)) $(geometry_cook)
author += $(rcout)/cook-city.o $(call objects,$(rc)/RCWalkCook.m)
hybrid := $(call objects,$(addprefix $(rc)/,RCRenderer.m RCStream.m RCPrograms.m RCShader.m)) $(call objects,$(citycook)/RCTextures.m) $(rcout)/hybrid-main.o
reviewflags := -fobjc-arc -Wall -O2 -Isources/audio -Isources/skeletal -Iplugins/character-pack -Isources/common -Isources/shared -Isources/world -Isources/render -Isources/collision -Isources/refresh -Iplugins/sandbox -Iplugins/locomotion -MMD -MP
direct := $(addprefix $(rcout)/direct/,RCDirectMain.o RCDirect.o RCShadow.o RCCarVolume.o RCWalker.o RCWalkerProxy.o RCPlanGeometry.o RCVertex.o RCMetalMaterials.o RCShader.o)
direct += $(call objects,sources/skeletal/SkeletalCharacterMotion.m)
plans := $(call objects,$(addprefix plugins/city/src/,TerrainPlan.m FootwayEdges.m RoadDetails.m)) $(build)/libLibertyBuildings.a
shaders := $(addprefix $(rc)/,City.metal Cutout.metal Packed.metal) plugins/sky/shaders/HorizonTileSky.metal
-include $(author:.o=.d) $(direct:.o=.d) $(hybrid:.o=.d)
.PHONY: binaries views compare residency inventory pack inspect hybrid textures memory vertex-tests shadow-tests
binaries: $(rcout)/native $(rcout)/game
$(rcout)/game: $(review_dir)/review
	@mkdir -p $(@D)
	@cp $< $@
$(rcout)/cook-city.o: plugins/city/render/CityMapRenderer.m $(rc)/Makefile
	@mkdir -p $(@D)
	@clang -DRC_COOK $(reviewflags) -c $< -o $@
$(rcout)/hybrid-main.o: plugins/city/tests/CityGameReference.m $(rc)/Makefile
	@mkdir -p $(@D)
	@clang -DRC_METAL $(reviewflags) -c $< -o $@
hybrid: $(rcout)/hybrid
$(rcout)/hybrid: $(hybrid) $(support) $(libraries) $(shaders)
	@clang $(frameworks) $(review_frameworks) $(hybrid) $(support) $(libraries) -o $@
$(rcout)/cook: $(author) $(filter-out %/CityMapRenderer.o,$(support) $(libraries))
	@mkdir -p $(@D)
	@clang $(frameworks) $(review_frameworks) $^ -o $@
$(rcout)/direct/RCVertex.o: plugins/city/metal/RCVertex.m plugins/city/metal/CityMetal.h
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -O2 -MMD -MP -c $< -o $@
$(rcout)/direct/%.o: $(rc)/%.m $(rc)/Makefile
	@mkdir -p $(@D)
	@clang -DRC_DIRECT -fobjc-arc -Wall -O2 -MMD -MP -c $< -o $@
$(rcout)/native: $(direct) $(plans) $(shaders)
	@clang -framework Foundation -framework Metal $(direct) $(plans) -o $@
	@if otool -L $@ | grep -q 'SceneKit'; then echo 'Unexpected SceneKit dependency'; exit 1; fi
pack: $(rcout)/Pack/City.metallib
$(rcout)/Pack/City.metallib: $(rcout)/Pack/world.bin $(rc)/build-library.sh
	@zsh $(rc)/build-library.sh $(@D)/CityLibrary.metal $@
$(rcout)/Pack/world.bin: $(rcout)/cook $(shaders) $(addprefix games/harbor-district/data/maps/smena/,buildings.plan terrain.plan)
	@HARBOR_FIXED_HOUR=12 HARBOR_FIXED_WEATHER=clear CITY_VIEW_METRES=525 $< games/harbor-district/data/maps/smena $(@D)
# Optional second library uses tile-local sunlight selection, with no sun map.
.PHONY: building-shadows
building-shadows: $(rcout)/native pack $(rcout)/Pack/Volumes.metallib
$(rcout)/Pack/Volumes.metallib: $(rcout)/Pack/world.bin $(rc)/build-library.sh
	@zsh $(rc)/build-library.sh $(@D)/CityLibrary.metal $@ -DRC_VOLUMES=1
views: binaries pack
	@python3 $(rc)/compare.py --views-only
compare: binaries pack
	@python3 $(rc)/compare.py
residency: binaries pack
	@python3 $(rc)/compare.py --residency
inventory: binaries pack
	@python3 $(rc)/compare.py --inventory
inspect: pack
	@python3 $(rc)/inspect_pack.py

memory: $(rcout)/native pack
	@python3 $(rc)/memory.py

# Keep geometry thinning and command splitting out of the timed renderer.
queue_objects := $(filter-out $(rcout)/direct/RCDirect.o,$(direct)) $(rcout)/direct/queue.o
-include $(rcout)/direct/queue.d
$(rcout)/direct/queue.o: $(rc)/RCDirect.m $(rc)/Makefile
	@mkdir -p $(@D)
	@clang -DRC_DIRECT -DRC_QUEUE_STUDY -fobjc-arc -Wall -O2 -MMD -MP -c $< -o $@
$(rcout)/native-queue: $(queue_objects) $(plans) $(shaders)
	@clang -framework Foundation -framework Metal $(queue_objects) $(plans) -o $@
.PHONY: queue
queue: $(rcout)/native-queue pack
	@CITY_ROUTE_PACK=$(rcout)/Pack python3 -B $(rc)/queue_study.py --native $< --output $(rcout)/QueueRun

vertex-tests: $(rcout)/vertex-tests
	@$<

$(rcout)/vertex-tests: $(rc)/RCVertexTests.m $(rcout)/direct/RCVertex.o $(rc)/Route.h
	@clang -DRC_DIRECT -fobjc-arc -Wall -O2 -framework Foundation -framework Metal $< $(rcout)/direct/RCVertex.o -o $@

shadow-tests: $(rcout)/shadow-tests
	@$<

$(rcout)/shadow-tests: $(rc)/RCShadowTests.m $(rcout)/direct/RCShadow.o $(build)/libLibertyBuildings.a $(rc)/Route.h
	@clang -DRC_DIRECT -fobjc-arc -Wall -O2 -Iplugins/buildings/src -framework Foundation -framework Metal $(filter %.m %.o %.a,$^) -o $@

texture_run ?= $(rcout)/MemoryRun
textures: $(rcout)/native pack
	@if [ -n "$(baseline)" ] && [ "$(baseline)" -ef "$(texture_run)" ]; then echo "Use a separate baseline directory"; exit 1; fi
	@HARBOR_FIXED_HOUR=12 HARBOR_FIXED_WEATHER=clear CITY_VIEW_METRES=525 $(rcout)/native games/harbor-district/data/maps/smena "$(texture_run)" --textures
	@python3 $(rc)/texture_report.py --run "$(texture_run)" $(if $(baseline),--baseline "$(baseline)")
