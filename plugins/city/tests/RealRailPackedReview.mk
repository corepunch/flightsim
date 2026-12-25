# Isolated actual-elevated-rail diagnostic; no production renderer change.
.DEFAULT_GOAL := check-rail
out ?= build/RealRailPackedReview
include plugins/city/tests/StreamingWindowReview.mk
rail_objects := $(filter-out %/StreamingWindowReview.o,$(objects)) $(out)/rail.o $(out)/packed.o
$(out)/rail.o: plugins/city/tests/RealRailPackedReview.m plugins/mesh/packed/Packed.h
	@mkdir -p $(@D); $(compiler) $(flags) -MMD -MP -c $< -o $@
$(out)/packed.o: plugins/mesh/packed/Packed.c plugins/mesh/packed/Packed.h
	@mkdir -p $(@D); $(compiler) -arch arm64 -std=c11 -O2 -Wall -Wextra -Werror -c $< -o $@
$(out)/rail-review: $(rail_objects) $(out)/libLibertyBuildings.a
	@$(compiler) $(frameworks) -framework MetalKit $^ -o $@
.PHONY: check-rail
check-rail: $(out)/rail-review
	@$< "$(map)" "$(data)" plugins/city/tests/RealRailPackedReview.metal "$$RUNNER_TEMP"
-include $(out)/rail.d
