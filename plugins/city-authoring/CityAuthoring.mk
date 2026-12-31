# SceneKit city for the cooker and scene reviews. Include after City.mk.
# No game selects this package.
city_authoring := plugins/city-authoring
city_authoring_headers := $(wildcard $(city_authoring)/render/*.h)
# The whole city for reviews: live sources plus the SceneKit scenery.
city_render := plugins/mesh/MeshPickableAttributes.m plugins/mesh/MeshSurface.m $(wildcard $(city)/render/*.m $(city_authoring)/render/*.m) $(city)/native/CityPresentation.m $(city)/native/CityChartTriangles.m $(city_metal)

# Checks the immutable image registry without a world, renderer or data cook.
.PHONY: check-city-texture-registry
check-city-texture-registry: build/PluginChecks/CityTextureRegistryTests
	@$<
build/PluginChecks/CityTextureRegistryTests: $(city)/tests/TextureRegistryTests.m $(city_authoring)/render/CityRender.m $(city)/render/CityView.m $(city_headers) $(city_authoring_headers) $(city)/City.mk $(city_authoring)/CityAuthoring.mk
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra $(filter %.m,$^) -framework Cocoa -framework SceneKit -framework ImageIO -o $@

.PHONY: check-city-road-material-recipes
check-city-road-material-recipes: build/PluginChecks/RoadMaterialRecipes
	@$< games/harbor-district/data
build/PluginChecks/RoadMaterialRecipes: $(city)/tests/RoadMaterialRecipes.m $(city_authoring)/render/StreetBlockRenderer.m $(city_authoring)/render/CityRender.m $(city)/render/CityView.m $(city_headers) $(city_authoring_headers) $(city)/City.mk $(city_authoring)/CityAuthoring.mk
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra $(filter %.m,$^) -framework Cocoa -framework SceneKit -framework ImageIO -o $@
