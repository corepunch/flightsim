# Standalone macOS grid ABI and compiled-map regression. No rendering, private
# assets, generated game bundle or external tools beyond the SDK are needed.
MAPS ?= games/driftline/maps
CHECK := build/PluginChecks/BSPGridLightTests
.PHONY: check-grid-light
check-grid-light:
	@mkdir -p $(@D) $(dir $(CHECK))
	@clang -fobjc-arc -O2 -Wall -Isources/world -Iplugins/bsp/render -framework Foundation -framework SceneKit plugins/bsp/render/BSPGridLight.m plugins/bsp/tests/GridLightTests.m -o $(CHECK)
	@$(CHECK) $(MAPS)
