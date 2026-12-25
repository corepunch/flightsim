.DEFAULT_GOAL := prop-owner
include plugins/city/tests/StreamingWindowReview.mk
owner_objects := $(filter-out %/StreamingWindowReview.o,$(objects)) $(out)/owner-qa.o
$(out)/owner-qa.o: qa/prop-owner/OwnerReview.m
	@mkdir -p $(@D); $(compiler) $(flags) -DSCOPED=$(scoped) -Wno-deprecated-declarations -MMD -MP -c $< -o $@
$(out)/prop-owner: $(owner_objects) $(out)/libLibertyBuildings.a
	@$(compiler) $(frameworks) $^ -o $@
.PHONY: prop-owner
prop-owner: $(out)/prop-owner
-include $(out)/owner-qa.d
