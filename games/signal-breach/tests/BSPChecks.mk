# From repository root after make macos GAME=signal-breach
include Makefile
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
