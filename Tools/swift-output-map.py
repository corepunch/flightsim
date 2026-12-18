#!/usr/bin/env python3
"""Give swiftc stable per-file outputs so it can schedule incremental builds."""

import json
from pathlib import Path
import sys

directory = Path(sys.argv[1])
directory.mkdir(parents=True, exist_ok=True)
outputs = {"": {"swift-dependencies": str(directory / "master.swiftdeps")}}
for source in sys.argv[2:]:
    base = directory / Path(source).stem
    outputs[source] = {
        "object": str(base) + ".o",
        "swift-dependencies": str(base) + ".swiftdeps",
        "dependencies": str(base) + ".d",
    }

path = directory / "outputs.json"
data = json.dumps(outputs, indent=2) + "\n"
if not path.exists() or path.read_text() != data:
    path.write_text(data)
