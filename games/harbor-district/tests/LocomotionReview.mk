# The offline test floor uses Harbor's actual cast and no city presentation.
include games/harbor-district/tests/Checks.mk
stage := plugins/locomotion/review
stage_objects := $(call objects,$(stage)/Stage.m $(tests)/LocomotionReview.m tools/review/NativeSceneMovie.m $(people) $(game)/cgame/HCharacterVisual.m) $(build)/$(stage)/Course.o
-include $(stage_objects:.o=.d)

.PHONY: locomotion-review
locomotion-review: $(build)/locomotion-review
$(build)/locomotion-review: $(stage_objects) $(libraries)
	@clang $(frameworks) -framework CoreVideo -framework CoreMedia $^ -o $@
$(build)/$(stage)/Course.o: $(stage)/Course.c
	@mkdir -p $(@D)
	@clang -std=c17 -Wall -MMD -MP -c $< -o $@
