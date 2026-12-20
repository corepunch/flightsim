# Headless plugin checks. The application and its resources are not required.
out := build/PluginChecks
.PHONY: check mesh
check: mesh

mesh: $(out)/MeshTests
	@$<
$(out)/MeshTests: plugins/mesh/tests/MeshTests.m plugins/mesh/MeshBuilder.m plugins/mesh/Mesh.h

$(out)/%Tests:
	@mkdir -p $(@D)
	@clang -fobjc-arc -Wall -Wextra $(filter %.m,$^) -framework Foundation -framework SceneKit -o $@
