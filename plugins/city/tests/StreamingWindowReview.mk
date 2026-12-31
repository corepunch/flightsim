# CPU SceneKit-native review of the production city demand window. No GPU
# presentation, no game-specific actor, camera or resource substitution.
.DEFAULT_GOAL := check
include plugins/buildings/Buildings.mk
include plugins/city/City.mk
include plugins/city-authoring/CityAuthoring.mk
map ?= games/harbor-district/data/maps/smena
data ?= games/harbor-district/data
out ?= build/CityStreamingWindowReview
compiler := clang
flags := -arch arm64 -fobjc-arc -O2 -Wall -mmacosx-version-min=13.0 -Isources/audio -Iplugins/skeletal -Isources/common -Isources/shared -Isources/world -Isources/render -Iplugins/character-pack -Iplugins/sandbox -Iplugins/locomotion
sources := $(city_src) $(filter-out $(city)/native/CityPresentation.m $(city_authoring)/render/CityAuthoring.m,$(city_render)) sources/shared/FileSystem.m $(city)/tests/StreamingWindowReview.m
objects := $(patsubst %.m,$(out)/%.o,$(sources))
frameworks := -framework Cocoa -framework SceneKit -framework SpriteKit -framework Metal -framework ImageIO -framework QuartzCore -framework Accelerate -framework AVFoundation
.PHONY: check
check: $(out)/review
	@HARBOR_FIXED_HOUR=12 $(out)/review "$(map)" "$(data)" teleport
	@HARBOR_FIXED_HOUR=12 $(out)/review "$(map)" "$(data)" drive
$(out)/stamp:
	@mkdir -p $(@D); touch $@
$(out)/%.o: %.m $(city)/tests/StreamingWindowReview.mk
	@mkdir -p $(@D); $(compiler) $(flags) -MMD -MP -c $< -o $@
-include $(objects:.o=.d)
$(eval $(call buildings_library,$(out),$(compiler),$(flags),$(out)/stamp))
$(out)/review: $(objects) $(out)/libLibertyBuildings.a
	@$(compiler) $(frameworks) $^ -o $@
