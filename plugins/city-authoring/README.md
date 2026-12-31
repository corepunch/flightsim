# City authoring

The SceneKit city and the cooker that packs it for the Metal renderer. It
depends on [City](../city/README.md); City never includes it, and no game
lists it in `packages`.

| Folder | Contents |
|---|---|
| [render](render/CityRender.h) | SceneKit scenery, materials, props, rail, garages and signals |
| [tools/metal](tools/metal/stage.py) | Native cooker, plus the script that cooks and stages packs |

[CityAuthoring](render/CityAuthoring.m) registers itself with
`HCityPresentationSetSceneFactory` when it is linked. It then serves any
world without a native pass, which is how the scene reviews get their city.

[stage.py](tools/metal/stage.py) builds the cooker on macOS, cooks each map
and compiles the Metal library for the target SDK. The
[bundler](../../tools/bundle-resources.sh) runs it for games that use City.

[CityAuthoring.mk](CityAuthoring.mk) lists the sources and checks. Include
it after [City.mk](../city/City.mk). The reviews are still in
[city/tests](../city/tests).

```sh
make check-city-texture-registry
make check-city-road-material-recipes
```
