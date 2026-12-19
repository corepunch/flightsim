# The simulation and quest tools read surveys without loading the scene.
city := plugins/city
city_swift_dirs := $(city)/src $(city)/render
city_swift := $(wildcard $(city)/src/*.swift)
city_render := $(wildcard $(city)/render/*.swift)
city_swift_headers := sources/render/SkyPanorama.h
city_headers := $(wildcard $(city)/render/*.h) $(city_swift_headers)
