override GAME := signal-breach
include Makefile
ROOT := tools/review/fixed-world
APP := build/FixedWorldProof/SignalWitness.app/Contents
EXE := $(APP)/MacOS/Witness
OBJECTS := $(filter-out $(NATIVE)/engine/sources/app/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS)
.PHONY: fixed-world-signal
fixed-world-signal: $(EXE)
	@mkdir -p "$(APP)/Resources/industrial-surfaces" "$(APP)/Resources/games/signal-breach" "$(OUT)"
	@cp resources/industrial-surfaces/* "$(APP)/Resources/industrial-surfaces/"
	@cp -R games/signal-breach/environment games/signal-breach/game.json games/signal-breach/strings games/signal-breach/models "$(APP)/Resources/games/signal-breach/"
	@set -e; xcrun -sdk macosx metal -c $(ROOT)/WorldFixed.metal -o build/FixedWorldProof/WorldFixed.air; xcrun -sdk macosx metallib build/FixedWorldProof/WorldFixed.air -o build/FixedWorldProof/WorldFixed.metallib; "$(EXE)" "$(OUT)" build/FixedWorldProof/WorldFixed.metallib
$(EXE): $(ROOT)/FixedWorldReview.m $(ROOT)/WorldFixed.h $(ROOT)/WorldFixed.m $(ROOT)/FixedWorldSignal.h $(OBJECTS) $(ENGINE_PCH)
	@mkdir -p $(@D) $(APP)/Resources
	@printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Witness</string><key>CFBundleIdentifier</key><string>com.corepunch.fixed-world.signal-witness</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > $(APP)/Info.plist
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -DFIXED_SIGNAL=1 -include-pch $(ENGINE_PCH) $(ROOT)/FixedWorldReview.m $(ROOT)/WorldFixed.m $(OBJECTS) $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"
