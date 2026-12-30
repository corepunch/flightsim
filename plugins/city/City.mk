city := plugins/city
city_src := $(wildcard $(city)/src/*.m) $(city)/native/CityNative.m
city_metal := $(wildcard $(city)/metal/*.m)
city_render := plugins/mesh/MeshPickableAttributes.m plugins/mesh/MeshSurface.m $(wildcard $(city)/render/*.m) $(city)/native/CityPresentation.m $(city)/native/CityChartTriangles.m $(city_metal) plugins/mesh/MeshShadow.m
city_headers := $(city)/src/City.h $(city)/src/CitySolid.h $(city)/render/CityRender.h $(city)/native/CityNative.h
# The SceneKit authoring adapter is linked by the cooker and reference
# executables only. Game binaries keep the shared clock and view settings.
city_authoring := $(filter-out $(city)/render/CityTime.m $(city)/render/CityView.m,$(wildcard $(city)/render/*.m))
city_engine := $(city_src) $(city)/native/CityPresentation.m $(city)/native/CityChartTriangles.m $(city_metal)

# Offline image cookers. These never ship in the game.
build/tools/cook-palm: $(city)/tools/props/cook-palm.m
build/tools/cook-trail: $(city)/tools/textures/cook-trail.m
build/tools/cook-palm build/tools/cook-trail:
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -O2 $< -framework AppKit -framework ImageIO -framework CoreGraphics -o $@

# Checks the immutable image registry without a world, renderer or data cook.
.PHONY: check-city-texture-registry
check-city-texture-registry: build/PluginChecks/CityTextureRegistryTests
	@$<
build/PluginChecks/CityTextureRegistryTests: $(city)/tests/TextureRegistryTests.m $(city)/render/CityRender.m $(city)/render/CityView.m $(city_headers) $(city)/City.mk
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra $(filter %.m,$^) -framework Cocoa -framework SceneKit -framework ImageIO -o $@

.PHONY: check-city-road-material-recipes
check-city-road-material-recipes: build/PluginChecks/RoadMaterialRecipes
	@$< games/harbor-district/data
build/PluginChecks/RoadMaterialRecipes: $(city)/tests/RoadMaterialRecipes.m $(city)/render/StreetBlockRenderer.m $(city)/render/CityRender.m $(city)/render/CityView.m $(city_headers) $(city)/City.mk
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra $(filter %.m,$^) -framework Cocoa -framework SceneKit -framework ImageIO -o $@
