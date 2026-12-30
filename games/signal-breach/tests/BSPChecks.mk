# Native runs need a local macOS bundle. Linking the checks needs only source.
include Makefile
.PHONY: build-campaign-checks
build-campaign-checks: all $(addprefix $(NATIVE)/,BreachFootprintsNative BreachFootprintsPlay \
    BreachCombatNative BreachMarkerCheck CampaignCheck)

.PHONY: check-cold-return-bsp-native
check-cold-return-bsp-native: $(NATIVE)/ColdReturnCheck
	@set -e; dir="$(NATIVE)/ColdReturnCheck.app/Contents"; mkdir -p "$$dir/MacOS" "$(NATIVE)/bsp-review"; \
	  cp "$<" "$$dir/MacOS/ColdReturnCheck"; \
	  ln -sfn "$(abspath build/SignalBreach.app/Contents/Resources)" "$$dir/Resources"; \
	  cp build/SignalBreach.app/Contents/Info.plist "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable ColdReturnCheck' "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.corepunch.qa.signalbloom' "$$dir/Info.plist"; \
	  "$$dir/MacOS/ColdReturnCheck" "$(abspath $(NATIVE)/bsp-review)" $(if $(BASELINE),--baseline)
$(NATIVE)/ColdReturnCheck: $(NATIVE)/KestrelFrontier games/signal-breach/tests/ColdReturnCheck.m games/signal-breach/tests/ColdReturnMetalCheck.h
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) games/signal-breach/tests/ColdReturnCheck.m \
	  $(filter-out %/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) \
	  $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"


# New orbital mission independently checks the exact real cooked pair and
# production chooser. It does not replace the original Cold Return witness.
.PHONY: check-perihelion-bsp-native
check-perihelion-bsp-native: $(NATIVE)/PerihelionCheck
	@set -e; dir="$(NATIVE)/PerihelionCheck.app/Contents"; mkdir -p "$$dir/MacOS" "$(NATIVE)/perihelion-review"; \
	  cp "$<" "$$dir/MacOS/PerihelionCheck"; \
	  ln -sfn "$(abspath build/SignalBreach.app/Contents/Resources)" "$$dir/Resources"; \
	  cp build/SignalBreach.app/Contents/Info.plist "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable PerihelionCheck' "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.corepunch.qa.signalperihelion' "$$dir/Info.plist"; \
	  "$$dir/MacOS/PerihelionCheck" "$(abspath $(NATIVE)/perihelion-review)" --breach-level perihelion-relay
$(NATIVE)/PerihelionCheck: $(NATIVE)/KestrelFrontier games/signal-breach/tests/PerihelionCheck.m games/signal-breach/tests/PerihelionPlayPolicy.h
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) games/signal-breach/tests/PerihelionCheck.m \
	  $(filter-out %/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) \
	  $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"

.PHONY: check-world-events-native
check-world-events-native: $(NATIVE)/WorldEventsCheck
	@set -e; dir="$(NATIVE)/WorldEventsCheck.app/Contents"; mkdir -p "$$dir/MacOS" "$(NATIVE)/world-events-review"; \
	  cp "$<" "$$dir/MacOS/WorldEventsCheck"; \
	  ln -sfn "$(abspath build/SignalBreach.app/Contents/Resources)" "$$dir/Resources"; \
	  cp build/SignalBreach.app/Contents/Info.plist "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable WorldEventsCheck' "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.corepunch.qa.signalworldevents' "$$dir/Info.plist"; \
	  "$$dir/MacOS/WorldEventsCheck" "$(abspath $(NATIVE)/world-events-review)"
$(NATIVE)/WorldEventsCheck: $(NATIVE)/KestrelFrontier games/signal-breach/tests/WorldEventsCheck.m games/signal-breach/tests/PerihelionPlayPolicy.h
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) games/signal-breach/tests/WorldEventsCheck.m \
	  $(filter-out %/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) \
	  $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"
.PHONY: check-campaign-bsp-native
check-campaign-bsp-native: $(NATIVE)/CampaignCheck
	@set -e; dir="$(NATIVE)/CampaignCheck.app/Contents"; mkdir -p "$$dir/MacOS" "$(NATIVE)/campaign-review"; \
	  cp "$<" "$$dir/MacOS/CampaignCheck"; \
	  ln -sfn "$(abspath build/SignalBreach.app/Contents/Resources)" "$$dir/Resources"; \
	  cp build/SignalBreach.app/Contents/Info.plist "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable CampaignCheck' "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.corepunch.qa.signalcampaign' "$$dir/Info.plist"; \
	  for m in $(shell python3 -c 'import json;print(" ".join(v["id"] for v in json.load(open("games/signal-breach/environment/levels.json"))["levels"][2:]))'); do \
	    "$$dir/MacOS/CampaignCheck" "$(abspath $(NATIVE)/campaign-review)" --mission "$$m"; done; \
	  mkdir -p "$(NATIVE)/campaign-review/thermal-west"; \
	  "$$dir/MacOS/CampaignCheck" "$(abspath $(NATIVE)/campaign-review/thermal-west)" --mission thermal-plant --optional-west; \
	  mkdir -p "$(NATIVE)/campaign-review/archive-cold"; \
	  "$$dir/MacOS/CampaignCheck" "$(abspath $(NATIVE)/campaign-review/archive-cold)" --mission memory-archive --archive-cold
$(NATIVE)/CampaignCheck: $(NATIVE)/KestrelFrontier games/signal-breach/tests/CampaignCheck.m games/signal-breach/tests/BreachPrismNativeWitness.h games/signal-breach/tests/BreachChargeNativeWitness.h games/signal-breach/cgame/BreachChargeMarker.h games/signal-breach/tests/PrismReview.h games/signal-breach/tests/BreachElevationNativeWitness.h games/signal-breach/tests/TacticsNativeWitness.h games/signal-breach/tests/PerihelionPlayPolicy.h games/signal-breach/game/BreachWorldEvents.h
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) games/signal-breach/tests/CampaignCheck.m \
	  $(filter-out %/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) \
	  $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"

# One mission is loaded independently of the visible render/Metal gate.
.PHONY: check-multicell-bsp-native
check-multicell-bsp-native: $(NATIVE)/BreachFootprintsNative
	@set -e; dir="$(NATIVE)/BreachFootprintsNative.app/Contents"; mkdir -p "$$dir/MacOS"; \
	  cp "$<" "$$dir/MacOS/BreachFootprintsNative"; \
	  ln -sfn "$(abspath build/SignalBreach.app/Contents/Resources)" "$$dir/Resources"; \
	  cp build/SignalBreach.app/Contents/Info.plist "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable BreachFootprintsNative' "$$dir/Info.plist"; \
	  "$$dir/MacOS/BreachFootprintsNative"
$(NATIVE)/BreachFootprintsNative: $(NATIVE)/KestrelFrontier games/signal-breach/tests/BreachFootprintsNative.m
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) games/signal-breach/tests/BreachFootprintsNative.m \
	  $(filter-out %/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) \
	  $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"

.PHONY: check-multicell-gameplay-native
check-multicell-gameplay-native: $(NATIVE)/BreachFootprintsPlay
	@python3 games/signal-breach/tests/test_footprint_native_play.py build/SignalBreach.app "$<" "$(NATIVE)/campaign-review/footprints"
$(NATIVE)/BreachFootprintsPlay: $(NATIVE)/KestrelFrontier games/signal-breach/tests/BreachFootprintsPlay.m games/signal-breach/tests/TacticsNativeWitness.h
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) games/signal-breach/tests/BreachFootprintsPlay.m \
	  $(filter-out %/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) \
	  $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"

.PHONY: check-combat-gameplay-native
check-combat-gameplay-native: $(NATIVE)/BreachCombatNative
	@python3 games/signal-breach/tests/test_footprint_native_play.py build/SignalBreach.app "$<" "$(NATIVE)/campaign-review/combat"
$(NATIVE)/BreachCombatNative: $(NATIVE)/KestrelFrontier games/signal-breach/tests/BreachCombatNative.m games/signal-breach/tests/BreachChargeNativeWitness.h games/signal-breach/cgame/BreachChargeMarker.h games/signal-breach/tests/TacticsNativeWitness.h
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) games/signal-breach/tests/BreachCombatNative.m \
	  $(filter-out %/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) \
	  $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"

# Same native campaign job performs a separate full marker lifetime witness.
.PHONY: check-marker-pool-native
check-campaign-bsp-native: check-marker-pool-native
check-marker-pool-native: $(NATIVE)/BreachMarkerCheck
	@set -e; dir="$(NATIVE)/BreachMarkerCheck.app/Contents"; mkdir -p "$$dir/MacOS" "$(NATIVE)/campaign-review/marker-pool"; \
	  cp "$<" "$$dir/MacOS/BreachMarkerCheck"; \
	  ln -sfn "$(abspath build/SignalBreach.app/Contents/Resources)" "$$dir/Resources"; \
	  cp build/SignalBreach.app/Contents/Info.plist "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable BreachMarkerCheck' "$$dir/Info.plist"; \
	  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.corepunch.qa.signalmarkers' "$$dir/Info.plist"; \
	  "$$dir/MacOS/BreachMarkerCheck" "$(abspath $(NATIVE)/campaign-review/marker-pool)" --breach-level thermal-plant
$(NATIVE)/BreachMarkerCheck: $(NATIVE)/KestrelFrontier games/signal-breach/tests/BreachMarkerCheck.m games/signal-breach/tests/TacticsNativeWitness.h games/signal-breach/tests/PerihelionPlayPolicy.h
	@clang $(COMMON_FLAGS) $(ENGINE_FLAGS) -include-pch $(ENGINE_PCH) games/signal-breach/tests/BreachMarkerCheck.m \
	  $(filter-out %/main.m.o,$(ENGINE_OBJECTS)) $(MODULE_OBJECTS) $(GAME_OBJECTS) $(MAC_BUILDINGS) \
	  $(addprefix -framework ,$(ENGINE_FRAMEWORKS)) -o "$@"
