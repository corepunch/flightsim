"""Install differential controls in the QA build only."""
from pathlib import Path
def edit(path, old, new):
    p=Path(path)
    s=p.read_text()
    assert s.count(old)==1, (path, old)
    p.write_text(s.replace(old, new))
edit("plugins/mesh/MeshPickableAttributes.m", "*vertexSources=MeshPoolVertexSources(",
     '*vertexSources=getenv("QA_CPU_SOURCE") ? nil : MeshPoolVertexSources(')
edit("plugins/city/render/CityMaterials.m",'if (original) {\n                id<MTLTexture> blocks=',
     'if (original && !getenv("QA_RAW_ELEVATIONS")) {\n                id<MTLTexture> blocks=')
edit("plugins/buildings/src/LCPhotoElevation.m",'if(!crop)return NULL;', 'if(!crop || getenv("QA_RAW_ELEVATIONS"))return crop;')
