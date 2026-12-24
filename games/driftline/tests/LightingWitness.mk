DRIFT_WITNESS := Lighting
include games/driftline/tests/Witness.mk

# Use the actual, public fixture registry; these are test bundle files, not shipping copies.
.PHONY: lighting-witness-palette
witness: lighting-witness-palette
lighting-witness-palette:
	@mkdir -p "$(camdir)/Resources/industrial-surfaces"
	@cp resources/industrial-surfaces/materials.json resources/industrial-surfaces/fixture* "$(camdir)/Resources/industrial-surfaces/"
