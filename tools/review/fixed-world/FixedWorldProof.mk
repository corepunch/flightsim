override GAME := driftline
include Makefile
include games/driftline/tests/WitnessAssets.mk
ROOT := tools/review/fixed-world
APP := build/FixedWorldProof/Witness.app/Contents
EXE := $(APP)/MacOS/Witness
OBJECTS := $(filter-out $(NATIVE)/engine/sources/app/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS)
.PHONY: fixed-world-proof
fixed-world-proof: $(EXE) $(WITNESS_MODEL_BAKER)
	@python3 games/driftline/tests/stage_witness.py "$(APP)/Resources" --baker "$(WITNESS_MODEL_BAKER)" --cache "$(WITNESS_MODEL_CACHE)"
	@mkdir -p "$(APP)/Resources/industrial-surfaces" "$(APP)/Resources/games/driftline/textures" "$(OUT)"
	@cp resources/industrial-surfaces/* "$(APP)/Resources/industrial-surfaces/"
	@find games/driftline/textures -maxdepth 1 -type f \( -name '*.jpg' -o -name '*.png' \) -exec cp '{}' "$(APP)/Resources/games/driftline/textures/" \;
	@set -e; shader="$(ROOT)/WorldFixed.metal"; if xcrun -sdk macosx metal -c "$$shader" -o build/FixedWorldProof/WorldFixed.air && xcrun -sdk macosx metallib build/FixedWorldProof/WorldFixed.air -o build/FixedWorldProof/WorldFixed.metallib; then shader=build/FixedWorldProof/WorldFixed.metallib; fi; "$(EXE)" "$(OUT)" "$$shader"; "$(EXE)" "$(OUT)" "$$shader" --composite-native; "$(EXE)" "$(OUT)" "$$shader" --composite-direct
	@python3 $(ROOT)/compare-composite.py "$(OUT)"
$(EXE): $(ROOT)/FixedWorldReview.m $(ROOT)/WorldFixed.h $(ROOT)/WorldFixed.m $(ROOT)/FixedWorldComposite.h $(OBJECTS) $(ENGINE_PCH)
	@mkdir -p $(@D) $(APP)/Resources
	@printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Witness</string><key>CFBundleIdentifier</key><string>com.corepunch.fixed-world.witness</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > $(APP)/Info.plist
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) $(ROOT)/FixedWorldReview.m $(ROOT)/WorldFixed.m $(OBJECTS) $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"
