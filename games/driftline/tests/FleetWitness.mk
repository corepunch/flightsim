DRIFT_WITNESS := Fleet
include games/driftline/tests/Witness.mk
.PHONY: fleet-review-palette
witness: fleet-review-palette
fleet-review-palette:
	@mkdir -p "$(camdir)/Resources/industrial-surfaces" "$(camdir)/Resources/games/driftline/textures" "$(camdir)/Resources/strings" "$(camdir)/Resources/fonts"
	@cp -R resources/industrial-surfaces/. "$(camdir)/Resources/industrial-surfaces/"
	@cp -R games/driftline/textures/. "$(camdir)/Resources/games/driftline/textures/"
	@cp -R resources/strings/. "$(camdir)/Resources/strings/"
	@cp -R resources/fonts/. "$(camdir)/Resources/fonts/"
