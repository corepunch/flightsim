city := plugins/city
city_src := $(wildcard $(city)/src/*.m) $(city)/native/CityNative.m
city_render := $(wildcard $(city)/render/*.m) $(city)/native/CityPresentation.m
city_headers := $(city)/src/City.h $(city)/render/CityRender.h $(city)/native/CityNative.h
# The package scanner already picks up render/*.m.
city_engine := $(city_src) $(city)/native/CityPresentation.m

# Offline image cookers. These never ship in the game.
build/tools/cook-palm: $(city)/tools/props/cook-palm.m
build/tools/cook-trail: $(city)/tools/textures/cook-trail.m
build/tools/pack-shop-signs: $(city)/tools/textures/pack-shop-signs.m
build/tools/cook-palm build/tools/cook-trail build/tools/pack-shop-signs:
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -O2 $< -framework AppKit -framework ImageIO -framework CoreGraphics -o $@
