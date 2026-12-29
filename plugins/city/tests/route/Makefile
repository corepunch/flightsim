# Use the optimized Harbor review archive and the same game fixture for both paths.
override root := build/HarborChecks/Optimized
startup_release := 1
review := CityGameReference
include games/harbor-district/tests/Checks.mk
rc := plugins/city/tests/route
rcout := build/CityRoute
rcobjs := $(call objects,$(wildcard $(rc)/*.m)) $(rcout)/native-main.o
-include $(rcobjs:.o=.d)
.PHONY: binaries views compare residency
binaries: $(rcout)/native $(rcout)/game
$(rcout)/game: $(review_dir)/review
	@mkdir -p $(@D)
	@cp $< $@
$(rcout)/native-main.o: plugins/city/tests/CityGameReference.m $(rc)/Makefile
	@mkdir -p $(@D)
	@clang -DRC_METAL -fobjc-arc -Wall -O2 -Isources/audio -Isources/skeletal -Iplugins/character-pack -Isources/common -Isources/shared -Isources/world -Isources/render -Isources/collision -Isources/refresh -Iplugins/sandbox -Iplugins/locomotion -MMD -MP -c $< -o $@
$(rcout)/native: $(rcobjs) $(support) $(libraries) $(rc)/City.metal $(rc)/Cutout.metal plugins/sky/shaders/HorizonTileSky.metal $(rc)/Makefile
	@clang $(frameworks) $(review_frameworks) $(rcobjs) $(support) $(libraries) -o $@
views: binaries
	@python3 $(rc)/compare.py --views-only
compare: binaries
	@python3 $(rc)/compare.py
residency: binaries
	@python3 $(rc)/compare.py --residency
