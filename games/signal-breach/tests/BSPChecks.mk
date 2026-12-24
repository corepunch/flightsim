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

