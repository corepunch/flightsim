# Isolated comparison. Build one executable, retain actual material art and
# original survey; no new city, archive, or material generator is required.
.DEFAULT_GOAL := rail-world
out ?= build/RailWorldReview
include plugins/city/tests/StreamingWindowReview.mk
rw_objects := $(filter-out %/StreamingWindowReview.o,$(objects)) $(out)/world-rail.o $(out)/world-packet.o
$(out)/world-rail.o: plugins/city/tests/RealRailWorldReview.m plugins/mesh/packed/WorldSurface.h
	@mkdir -p $(@D); $(compiler) $(flags) -MMD -MP -c $< -o $@
$(out)/world-packet.o: plugins/mesh/packed/WorldSurface.c plugins/mesh/packed/WorldSurface.h
	@mkdir -p $(@D); $(compiler) -arch arm64 -std=c11 -O2 -Wall -Wextra -Werror -c $< -o $@
$(out)/rail-world: $(rw_objects) $(out)/libLibertyBuildings.a
	@$(compiler) $(frameworks) -framework MetalKit $^ -o $@
.PHONY: rail-world
rail-world: $(out)/rail-world
-include $(out)/world-rail.d
