# Apple-only, off by default. Uses the existing city review library; no production pack is installed.
.DEFAULT_GOAL := check-rail
out ?= build/CityStaticRailCookReview
include plugins/city/tests/StreamingWindowReview.mk
rail_survey ?= $(map)/elevated-rail.json
rail_coach ?= $(data)/vehicles/rail/loop-coach.json
rail_pack ?= $(out)/elevated-rail.fss
rail_sources := plugins/city/render/ElevatedRailRenderer.m plugins/city/render/RailSteelwork.m \
                plugins/city/render/RailStationArt.m plugins/city/render/CityRender.h plugins/city/src/RailWalkway.m plugins/city/src/City.h \
                plugins/buildings/src/LCMesh.m plugins/buildings/src/LCBuilding.h plugins/mesh/format/StaticSections.h \
                plugins/mesh/format/StaticSections.c plugins/city/tests/StaticRailCookReview.m
rail_id := $(shell shasum -a 256 $(rail_sources) | shasum -a 256 | cut -d' ' -f1)
rail_objects := $(filter-out %/StreamingWindowReview.o,$(objects)) $(out)/static-review.o $(out)/static-format.o
$(out)/static-review.o: $(rail_sources) plugins/city/tests/StaticRailCookReview.mk
	@mkdir -p $(@D); $(compiler) $(flags) -DRAIL_COOKER_ID='"$(rail_id)"' -MMD -MP -c plugins/city/tests/StaticRailCookReview.m -o $@
$(out)/static-format.o: plugins/mesh/format/StaticSections.c plugins/mesh/format/StaticSections.h
	@mkdir -p $(@D); $(compiler) -arch arm64 -std=c11 -O2 -Wall -Wextra -Werror -c $< -o $@
$(out)/rail-review: $(rail_objects) $(out)/libLibertyBuildings.a
	@$(compiler) $(frameworks) $^ -lz -o $@
.PHONY: check-rail
check-rail: $(out)/rail-review
	@$< cook "$(rail_survey)" "$(rail_coach)" "$(rail_pack)"
	@$< verify "$(rail_survey)" "$(rail_coach)" "$(rail_pack)"
-include $(out)/static-review.d
