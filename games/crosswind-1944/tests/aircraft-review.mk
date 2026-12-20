# Opt-in macOS tool. The executable loads baked game resources beside itself.
CW_AIRCRAFT_REVIEW := build/crosswind-review/Review
CW_AIRCRAFT_REVIEW_OBJS := $(filter-out %/sources/app/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS)

.PHONY: aircraft-review
aircraft-review: $(CW_AIRCRAFT_REVIEW)

$(CW_AIRCRAFT_REVIEW): games/crosswind-1944/tests/CwAircraftReview.m $(CW_AIRCRAFT_REVIEW_OBJS) games/crosswind-1944/tests/aircraft-review.mk
	@mkdir -p "$(@D)"
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include sources/Prefix.h "$<" $(CW_AIRCRAFT_REVIEW_OBJS) $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"

# Use the same host baker and source inputs as tools/bundle-resources.sh.
aircraft-review: build/tools/BakeModels
build/tools/BakeModels: tools/BakeModels.m tools/ObjLoader.m tools/PackModel.m sources/collision/PackedModel.m \
                        tools/ObjLoader.h tools/PackModel.h sources/collision/Collision.h
	@mkdir -p "$(@D)"
	@xcrun --sdk macosx clang -fobjc-arc -O2 -Wall -mmacosx-version-min=13.0 \
	    -Itools -Isources/collision -Isources/shared $(filter %.m,$^) -framework Cocoa -framework SceneKit -o "$@"
