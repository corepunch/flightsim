city := plugins/city
city_src := $(wildcard $(city)/src/*.m) $(city)/native/CityNative.m
city_metal := $(wildcard $(city)/metal/*.m)
city_headers := $(wildcard $(city)/src/*.h $(city)/render/*.h $(city)/native/*.h $(city)/metal/*.h)
city_engine := $(city_src) $(city)/native/CityPresentation.m $(city)/native/CityChartTriangles.m $(city_metal)

# Offline image cookers. These never ship in the game.
build/tools/cook-palm: $(city)/tools/props/cook-palm.m
build/tools/cook-trail: $(city)/tools/textures/cook-trail.m
build/tools/cook-palm build/tools/cook-trail:
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -O2 $< -framework AppKit -framework ImageIO -framework CoreGraphics -o $@
