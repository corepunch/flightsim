override GAME := driftline
include Makefile
include games/driftline/tests/WitnessAssets.mk
ROOT := tools/review/fixed-world-scene
APP := build/FixedWorldScene/Witness.app/Contents
EXE := $(APP)/MacOS/Witness
OBSERVER := build/FixedWorldScene/Observe.o
OBJECTS := $(filter-out $(NATIVE)/engine/sources/app/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS)
.PHONY: fixed-world-proof
fixed-world-proof: $(EXE) $(WITNESS_MODEL_BAKER)
	@python3 games/driftline/tests/stage_witness.py "$(APP)/Resources" --baker "$(WITNESS_MODEL_BAKER)" --cache "$(WITNESS_MODEL_CACHE)"
	@mkdir -p "$(APP)/Resources/industrial-surfaces" "$(APP)/Resources/games/driftline/textures" "$(OUT)"
	@cp resources/industrial-surfaces/* "$(APP)/Resources/industrial-surfaces/"
	@find games/driftline/textures -maxdepth 1 -type f \( -name '*.jpg' -o -name '*.png' \) -exec cp '{}' "$(APP)/Resources/games/driftline/textures/" \;
	@xcrun -sdk macosx metal -c "$(ROOT)/WorldFixedScene.metal" -o build/FixedWorldScene/WorldFixedScene.air
	@xcrun -sdk macosx metallib build/FixedWorldScene/WorldFixedScene.air -o build/FixedWorldScene/WorldFixedScene.metallib
	@"$(EXE)" "$(OUT)" build/FixedWorldScene/WorldFixedScene.metallib native-a
	@"$(EXE)" "$(OUT)" build/FixedWorldScene/WorldFixedScene.metallib native-b
	@"$(EXE)" "$(OUT)" build/FixedWorldScene/WorldFixedScene.metallib fixed
	@python3 $(ROOT)/compare.py "$(OUT)"
# Trace only after the actual uninstrumented full scene A/A/A/B pixel gate.
# Reuse the already compiled engine. Observer processes are not RAM/timing A/B.
	@"$(EXE)" "$(OUT)" build/FixedWorldScene/WorldFixedScene.metallib trace-native
	@"$(EXE)" "$(OUT)" build/FixedWorldScene/WorldFixedScene.metallib trace-fixed
$(OBSERVER): $(ROOT)/Observe.m $(ROOT)/Observe.h
	@mkdir -p $(@D)
	@xcrun -sdk macosx clang -O2 -fno-objc-arc -fblocks -c $(ROOT)/Observe.m -o "$@"
$(EXE): $(ROOT)/FixedSceneReview.m $(OBSERVER) $(OBJECTS) $(ENGINE_PCH)
	@mkdir -p $(@D) $(APP)/Resources
	@printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Witness</string><key>CFBundleIdentifier</key><string>com.corepunch.fixed-scene.witness</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > $(APP)/Info.plist
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) $(ROOT)/FixedSceneReview.m $(OBSERVER) $(OBJECTS) $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"
