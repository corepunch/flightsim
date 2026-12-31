# Native authoring reuses the same survey, level and material recipes as the
# scene reviews. Only the resulting packed tables and metallib go in a game.
root ?= build/HarborChecks/Optimized
startup_release := 1
review := CityAuthoring
include games/harbor-district/tests/Checks.mk

metal_tools := $(city_authoring)/tools/metal
out := build/CityMetal
cook_sources := $(wildcard $(metal_tools)/*.m) $(city_authoring)/render/CityMapRenderer.m $(city_authoring)/render/SignalRenderer.m
cook_objects := $(patsubst %.m,$(out)/%.o,$(cook_sources))
cook_flags := -fobjc-arc -Wall -O2 -Isources/audio -Iplugins/skeletal -Iplugins/character-pack -Isources/common -Isources/shared -Isources/world -Isources/render -Isources/collision -Isources/refresh -Iplugins/sandbox -Iplugins/locomotion
-include $(cook_objects:.o=.d)

$(out)/%.o: %.m $(metal_tools)/Makefile $(build)/toolchain
	@mkdir -p $(@D)
	@clang -DLC_METAL_COOK $(cook_flags) -MMD -MP -c $< -o $@

$(out)/cook: $(cook_objects) $(filter-out %/CityMapRenderer.o %/SignalRenderer.o,$(support) $(libraries))
	@mkdir -p $(@D)
	@clang $(frameworks) $(review_frameworks) $^ -o $@
