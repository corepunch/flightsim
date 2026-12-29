# Invoke from repository root with make -f plugins/city/tests/static/Makefile compare
src := plugins/city/tests/static
out := build/StaticCity
checks := games/harbor-district/tests/Checks.mk
root := build/HarborChecks/Optimized
exporter := $(root)/Reviews/StaticCityExport/review
common := $(src)/SCMain.m $(src)/SCMetal.m
flags := -fobjc-arc -Wall -O2 -framework Foundation -framework Metal
map ?= games/harbor-district/data/maps/smena

.PHONY: binaries snapshot compare
binaries: $(out)/metal $(out)/scenekit $(out)/StaticCity.metallib
$(out):
	@mkdir -p $@
$(out)/metal: $(common) $(src)/StaticCity.h $(src)/Makefile | $(out)
	@clang $(flags) $(common) -o $@
$(out)/scenekit: $(common) $(src)/SCSceneKit.m $(src)/StaticCity.h $(src)/Makefile | $(out)
	@clang $(flags) -DCITY_SCENEKIT -framework SceneKit -framework QuartzCore $(common) $(src)/SCSceneKit.m -o $@
$(out)/StaticCity.metallib: $(src)/StaticCity.metal $(src)/StaticCity.h $(src)/Makefile | $(out)
	@xcrun -sdk macosx metal -std=metal3.0 -c $< -o $(out)/StaticCity.air
	@xcrun -sdk macosx metallib $(out)/StaticCity.air -o $@
snapshot: | $(out)
	@$(MAKE) -f $(checks) root=$(root) startup_release=1 review=StaticCityExport $(exporter)
	@HARBOR_FIXED_HOUR=12 CITY_VIEW_METRES=525 $(exporter) "$(map)" $(out)
compare: binaries snapshot
	@python3 $(src)/compare.py $(out)
