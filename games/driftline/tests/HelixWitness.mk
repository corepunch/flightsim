# make -f games/driftline/tests/HelixWitness.mk witness
override GAME := driftline
include Makefile
include games/driftline/tests/WitnessAssets.mk
camdir := build/DriftlineHelixWitness/HelixWitness.app/Contents
witnesses := $(filter-out $(NATIVE)/engine/sources/app/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS)
.PHONY: witness
witness: $(camdir)/MacOS/HelixWitness $(WITNESS_MODEL_BAKER)
	@python3 games/driftline/tests/stage_witness.py "$(camdir)/Resources" --baker "$(WITNESS_MODEL_BAKER)" --cache "$(WITNESS_MODEL_CACHE)"
	@$<
$(camdir)/MacOS/HelixWitness: games/driftline/tests/HelixWitness.m $(witnesses) $(ENGINE_PCH)
	@mkdir -p $(@D) $(camdir)/Resources
	@printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>HelixWitness</string><key>CFBundleIdentifier</key><string>com.corepunch.driftline.helix-witness</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > $(camdir)/Info.plist
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) -c "$<" -o "$@.o"
	@clang $(COMMON_FLAGS) "$@.o" $(witnesses) $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"
