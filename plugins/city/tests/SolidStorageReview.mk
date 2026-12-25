# CPU-only shared survey collision record contract.
out ?= build/CitySolidStorageReview
sources := plugins/city/src/CitySolid.m plugins/city/tests/SolidStorageReview.m
headers := plugins/city/src/CitySolid.h plugins/city/src/City.h plugins/city/native/CityNative.h plugins/buildings/src/LCBuilding.h
.PHONY: check
check: $(out)
	@$<
$(out): $(sources) $(headers) plugins/city/tests/SolidStorageReview.mk
	@mkdir -p $(@D)
	@clang -fobjc-arc -O2 -Wall -Isources/world -Isources/render -Isources/shared -Isources/common -Iplugins/sandbox -Iplugins/locomotion $(sources) -framework Foundation -o "$@"
