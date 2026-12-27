"""These four switches exist only in the experimental binary."""
from pathlib import Path
def edit(path, old, new):
    p=Path("plugins/city/render") / path
    s=p.read_text()
    assert s.count(old)==1, old
    p.write_text(s.replace(old,new))
edit("RailSteelwork.m","if (device) MeshPoolStaticIndices","if (!getenv(\"NO_RAIL\") && device) MeshPoolStaticIndices")
edit("SignalRenderer.m","MeshPoolStaticIndices(parts,device);","if (!getenv(\"NO_LIGHT_HEAP\")) MeshPoolStaticIndices(parts,device);")
edit("SignalRenderer.m","city.signals.count ? MeshSurfaceLibrary","!getenv(\"NO_PROGRAM\") && city.signals.count ? MeshSurfaceLibrary")
edit("CityRender.m","if (needsThumbnail) {\n            NSDictionary *properties","if (needsThumbnail && !getenv(\"NO_DIRECT_IMAGE\")) {\n            NSDictionary *properties")
