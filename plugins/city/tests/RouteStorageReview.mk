# CPU-only native route memory/fidelity review against a cooked city.
map ?= games/harbor-district/data/maps/smena
out ?= build/CityRouteStorageReview
sources := plugins/city/src/CityPointPath.m plugins/city/src/CityRoutes.m plugins/city/src/CityNavigation.m plugins/city/tests/RouteStorageReview.m
headers := $(wildcard plugins/city/src/*.h) plugins/city/native/CityNative.h plugins/buildings/src/LCBuilding.h
.PHONY: check
check: $(out)
	@$(out) "$(map)"
$(out): $(sources) $(headers) plugins/city/tests/RouteStorageReview.mk
	@mkdir -p $(@D)
	@clang -fobjc-arc -O2 -Wall -Isources/world -Isources/render -Isources/shared -Isources/common -Iplugins/sandbox -Iplugins/locomotion $(sources) -framework Foundation -o "$@"
