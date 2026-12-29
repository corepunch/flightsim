override GAME := driftline
include Makefile
include games/driftline/tests/WitnessAssets.mk
ifeq ($(filter $(DRIFT_WITNESS),Camera Portal Outpost Foot Lighting Career Prop Fleet CrewPopulation CrewContact CrewTalk Tour CrewWorld CrewDuty InteriorMotion PreviewSave Bounty Traffic ContractTour DirectFixture Facing Sky Texture DepartureEnvironment ExchangeEnvironment FreightEnvironment),)
$(error Unknown Driftline witness)
endif
camdir := build/Driftline$(DRIFT_WITNESS)Witness/$(DRIFT_WITNESS)Witness.app/Contents
witnesses := $(filter-out $(NATIVE)/engine/sources/app/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS)
witness_source := games/driftline/tests/$(DRIFT_WITNESS)Witness.m
ifneq ($(filter $(DRIFT_WITNESS),DepartureEnvironment ExchangeEnvironment FreightEnvironment CrewWorld),)
witness_headers := games/driftline/tests/EnvironmentFrame.h games/driftline/tests/StationWalkWitness.h
endif
ifeq ($(DRIFT_WITNESS),CrewWorld)
witnesses += $(NATIVE)/engine/tools/review/NativeSceneMovie.m.o
endif
ifeq ($(DRIFT_WITNESS),CrewDuty)
witness_source := games/driftline/tests/CrewDutyReview.m
endif
.PHONY: witness
witness: $(camdir)/MacOS/$(DRIFT_WITNESS)Witness $(WITNESS_MODEL_BAKER)
	@python3 games/driftline/tests/stage_witness.py "$(camdir)/Resources" --baker "$(WITNESS_MODEL_BAKER)" --cache "$(WITNESS_MODEL_CACHE)"
ifdef WITNESS_INDUSTRIAL
	@python3 -B tools/art/industrial_profile.py --dest "$(camdir)/Resources/industrial-surfaces"
	@python3 -B tools/art/industrial_profile.py --dest "$(camdir)/Resources/games/driftline" --game driftline
endif
	@$< $(WITNESS_ARGS)
$(camdir)/MacOS/$(DRIFT_WITNESS)Witness: $(witness_source) $(witness_headers) $(witnesses) $(ENGINE_PCH)
	@mkdir -p $(@D) $(camdir)/Resources
	@printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>$(DRIFT_WITNESS)Witness</string><key>CFBundleIdentifier</key><string>com.corepunch.driftline.native-witness</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > $(camdir)/Info.plist
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) -c "$<" -o "$@.o"
	@clang $(COMMON_FLAGS) "$@.o" $(witnesses) $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"
