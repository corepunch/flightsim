"""Only publish aggregate class totals and a filtered allocation call tree."""
import os
import re
import subprocess
import sys

def observe(tool, *args):
    try:
        p = subprocess.run(["/usr/bin/" + tool, *args], capture_output=True,
                           text=True, errors="replace", timeout=85)
        if p.returncode == 0:
            return p.stdout
        print(tool, "exit", p.returncode)
    except subprocess.TimeoutExpired:
        print(tool, "timed out")
    return ""

child = subprocess.Popen(sys.argv[1:], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         text=True, env=dict(os.environ, HARBOR_HEAP="1", MallocStackLogging="1"))
pid = str(child.pid)
stages = []
for line in child.stdout:
    if line.startswith("SOURCES "):
        print(line.strip())
    if not line.startswith("HEAP "):
        continue
    stage = line.split()[1]
    stages.append(stage)
    print("HEAP", stage, flush=True)
    classes = observe("heap", "-sortBySize", "-objc", "-noContent", pid)
    if "CFString (Storage)" not in classes:
        classes = observe("heap", "-s", "-objc", "-noContent", pid)
    for row in classes.splitlines():
        if re.match(r"^\s*[\d,]+\s+[\d,]+\s+[\d,.]+\s+", row) and re.search(r"CFString \(Storage\)|SCNMTLRenderPipeline|C3DFXMetalProgram|MTLLibrary|MTLFunction|SCNMaterial\s|^\s*Class Name", row) and "0x" not in row:
            print(row.strip())
    vm = observe("footprint", "-p", pid)
    for row in vm.splitlines():
        if re.fullmatch(r"[ a-zA-Z0-9_():%.,+-]+", row) and re.search(
                r"Dirty|TOTAL|MALLOC|Malloc|IOKit|IOSurface|Metal|ImageIO|CoreGraphics|VM_ALLOCATE|Physical footprint|mapped file", row):
            print("VM", row.strip())
    if stage == "first":
        tree = observe("malloc_history", pid, "-callTree", "-invert")
        if not tree:
            tree = observe("malloc_history", pid, "-callTree")
        # No addresses, VM mappings, paths or string contents in the report.
        select = re.compile(r"SCNCommonProfileProgramGeneratorMetal|C3DFXMetalProgram|CFStringCreateMutable|__CFStringChangeSize|SCNMTLRenderPipeline|newLibraryWithSource")
        matches = [r for r in tree.splitlines() if select.search(r)]
        print("CALLTREE_ROWS", len(tree.splitlines()), "matched", len(matches))
        for row in matches[:60]:
            print(re.sub(r"0x[0-9a-fA-F]+", "", row.split(" /")[0])[:240])
    child.stdin.write("\n")
    child.stdin.flush()
assert child.wait() == 0 and stages == ["ready","first","twelve","unloaded"]
