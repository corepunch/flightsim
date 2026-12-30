# The offline test floor uses Harbor's actual cast and no city presentation.
include games/harbor-district/tests/Checks.mk
stage := plugins/locomotion/review
shared_stage := $(call objects,$(stage)/Stage.m $(people) $(game)/cgame/HCharacterVisual.m) $(build)/$(stage)/Course.o
stage_objects := $(shared_stage) $(call objects,$(tests)/LocomotionReview.m tools/review/NativeSceneMovie.m)
play_objects := $(shared_stage) $(call objects,$(tests)/LocomotionPlay.m)
-include $(stage_objects:.o=.d) $(play_objects:.o=.d)

.PHONY: locomotion-play
locomotion-play: $(build)/locomotion-play
$(build)/locomotion-play: $(play_objects) $(libraries)
	@clang $(frameworks) $^ -o $@

.PHONY: locomotion-review
locomotion-review: $(build)/locomotion-review
$(build)/locomotion-review: $(stage_objects) $(libraries)
	@clang $(frameworks) -framework CoreVideo -framework CoreMedia $^ -o $@
$(build)/$(stage)/Course.o: $(stage)/Course.c
	@mkdir -p $(@D)
	@clang -std=c17 -Wall -MMD -MP -c $< -o $@
