#!/usr/bin/env python3
"""Build id's Quake II brush compilers for a modern Mac from a local source checkout."""
import argparse
import re
import shutil
import subprocess
import tempfile
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="id-Software/Quake-2-Tools checkout")
    parser.add_argument("output", type=Path, help="directory for qbsp3, qvis3 and qrad3")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as work:
        root = Path(work) / "source"
        for directory in ("bsp", "common"):
            shutil.copytree(args.source / directory, root / directory)
        # The lighting lump uses 32-bit offsets. Raise the original tools'
        # 2 MiB buffer without changing the IBSP disk format.
        limits = root / "common/qfiles.h"
        header, changed = re.subn(r"(#define\s+MAX_MAP_LIGHTING\s+)0x200000\b", r"\g<1>0x1000000", limits.read_text())
        if changed != 1:
            raise ValueError("The BSP tool build requires revision 707e849")
        limits.write_text(header)
        for tool in ("qbsp3", "qvis3", "qrad3"):
            src = root / "bsp" / tool
            objects = next(line for line in (src/"makefile").read_text().splitlines() if line.startswith("FILES = "))
            sources = []
            for name in re.findall(r"\$\(ODIR\)/(\w+)\.o", objects):
                path = src / (name + ".c")
                if not path.exists():
                    path = root / "common" / (name + ".c")
                if tool == "qbsp3" and name == "map":
                    # Preserve sub-unit planes on painted trim and sheet metal.
                    text = path.read_text().replace("int *p0, int *p1, int *p2", "vec3_t p0, vec3_t p1, vec3_t p2")
                    text = re.sub(r"int(\s+)planepts", r"vec_t\1planepts", text)
                    text = text.replace("planepts[i][j] = atoi(token)", "planepts[i][j] = atof(token)")
                    path = Path(work) / "map.c"
                    path.write_text(text)
                if tool == "qrad3" and name == "trace":
                    # The 1997 alignment expression narrows a heap address to 32 bits.
                    text = path.read_text().replace("((int)tnodes + 31)&~31", "((uintptr_t)tnodes + 31)&~(uintptr_t)31")
                    path = Path(work) / "trace.c"
                    path.write_text(text)
                if tool == "qrad3" and name == "lightmap":
                    text = path.read_text()
                    gather = "void GatherSampleLight ("
                    read_lights = 'qprintf ("%i direct lights\\n", numdlights);'
                    pvs = "for (i = 0 ; i<dvis->numclusters ; i++)"
                    if text.count(gather) != 1 or text.count(read_lights) != 1 or text.count(pvs) != 1:
                        raise ValueError("The qrad3 sun extension requires revision 707e849")
                    src_text = (Path(__file__).parent / "BSP/qrad_sun.inc").read_text()
                    text = text.replace("void CreateDirectLights (void)", src_text + "\nvoid CreateDirectLights (void)")
                    text = text.replace(read_lights, "ReadSun();\n\t" + read_lights)
                    text = text.replace(pvs, "AddSunSample(pos, normal, lightscale, styletable[0]+offset);\n\t" + pvs)
                    path = Path(work) / "lightmap.c"
                    path.write_text(text)
                sources.append(path)
            flags = ["-O2", "-fcommon", "-std=gnu89", "-include", "stdint.h", "-include", "unistd.h",
                     "-Wno-implicit-function-declaration", "-I", root/"common", "-I", src]
            if tool == "qbsp3":
                flags.append("-DDOUBLEVEC_T")
            subprocess.run(["clang", *flags, *sources, "-o", args.output/tool], check=True)


if __name__ == "__main__":
    main()
