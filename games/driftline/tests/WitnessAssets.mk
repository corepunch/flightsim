# Real production native model baker for disposable witness bundles. Reuse
# the same compiled source and scene cache across independent gameplay gates.
WITNESS_MODEL_BAKER ?= build/DriftlineWitnessModelCache/BakeModels
WITNESS_MODEL_CACHE ?= build/DriftlineWitnessModelCache
$(WITNESS_MODEL_BAKER): tools/BakeModels.m tools/ObjLoader.m tools/ObjLoader.h tools/PackModel.m tools/PackModel.h sources/collision/PackedModel.m sources/collision/Collision.h
	@mkdir -p $(@D)
	@xcrun --sdk macosx clang -isysroot "$$(xcrun --sdk macosx --show-sdk-path)" -fobjc-arc -O2 -Wall -mmacosx-version-min=13.0 -Itools -Isources/collision -Isources/shared tools/BakeModels.m tools/ObjLoader.m tools/PackModel.m sources/collision/PackedModel.m -framework Cocoa -framework SceneKit -o "$@"
