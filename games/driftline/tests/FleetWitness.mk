DRIFT_WITNESS := Fleet
ifneq ($(WITNESS_ARGS),--fleet-only)
WITNESS_INDUSTRIAL := 1
endif
include games/driftline/tests/Witness.mk
.PHONY: fleet-review-resources
witness: fleet-review-resources
fleet-review-resources:
	@mkdir -p "$(camdir)/Resources/games/driftline/textures" "$(camdir)/Resources/strings" "$(camdir)/Resources/fonts"
	@cp -R games/driftline/textures/. "$(camdir)/Resources/games/driftline/textures/"
	@cp -R resources/strings/. "$(camdir)/Resources/strings/"
	@cp -R resources/fonts/. "$(camdir)/Resources/fonts/"
