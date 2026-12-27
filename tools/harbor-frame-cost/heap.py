"""Report only aggregate macOS class, VM and stack statistics."""
import os
import re
import subprocess
import sys


def observe(tool, *args):
    try:
        p = subprocess.run(["/usr/bin/" + tool, *args], stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True, errors="replace", timeout=90)
        if p.returncode == 0:
            return p.stdout
        print(tool, "exit", p.returncode)
    except subprocess.TimeoutExpired:
        print(tool, "timed out")
    return ""


def heap(pid):
    classes = observe("heap", "-sortBySize", pid)
    if "CFString (Storage)" not in classes:
        classes = observe("heap", pid)
    names = (r"CFString \(Storage\)|SCNMTLRenderPipeline|C3DFXMetalProgram|\w*MTLLibrary\w*|"
             r"\w*MTLFunction\w*|SCNMaterial|SCNMaterialProperty|SCNGeometry|NSConcreteValue|"
             r"SCNNode|C3DNode|C3DMesh|C3DSkinner|C3DSkin|SCNSkinner|C3DGeometry|SCNGeometrySource|SCNGeometryElement|SKShapeNode|SKNode|SKLabelNode|SKSpriteNode|SKCropNode|SkeletalPlayer|SkeletalTrack|SkeletalStockClipData|HSkinnedPerson|HPersonView|HPerson|HCar|NSNumber|C3DKeyframedAnimation|C3DAnimationNode|NSConcreteData|NSConcreteMutableData")
    pattern = re.compile(r"\s*([\d,]+)\s+([\d,]+)\s+[\d,.]+\s+(" + names + r")(?:\s|$)")
    found = False
    for row in classes.splitlines():
        high=re.match(r"\s*([\d,]+)\s+([\d,]+)\s+[\d,.]+\s+([A-Za-z_][A-Za-z_0-9:. ()+-]{0,80})",row)
        if high and int(high[2].replace(",",""))>=75000:
            print("TOPCLASS",high[1],high[2],high[3].strip())
        m = pattern.match(row)
        if m:
            print("CLASS", *m.groups())
            found |= m[3] == "CFString (Storage)"
    return found


def vmmap(pid):
    vm = observe("vmmap", "-summary", pid)
    names = r"CG image|CG raster data|Foundation|IOAccelerator \(graphics\)|IOSurface|MALLOC\w*|VM_ALLOCATE|ImageIO|TOTAL"
    pattern = re.compile(r"\s*(" + names + r")\s+([\d.KMGT]+)\s+([\d.KMGT]+)\s+([\d.KMGT]+)")
    for row in vm.splitlines():
        m = pattern.match(row)
        if m:
            print("VM virtual resident dirty", *m.groups())


def history(pid):
    # Only emit counts, sizes and selected function names. The general
    # allocator call tree includes non-string allocations on these paths.
    symbols = re.compile(r"SCNCommonProfileProgramGeneratorMetal|C3DFXMetalProgram|CFStringCreateMutable|__CFStringChangeSize|SCNMTLRenderPipeline|newLibraryWithSource")
    for option in ("-callTree", "-allBySize"):
        tree = observe("malloc_history", pid, option)
        count = 0
        for row in tree.splitlines():
            match = symbols.search(row)
            if not match:
                continue
            count += 1
            if count <= 30:
                numbers = re.findall(r"(?<![\w.])[\d,]+(?:\.\d+)?(?:\s*(?:bytes|B|KB|MB))?(?!\w)", row[:match.start()])
                print("STACK", option, *numbers[:3], match[0])
        print("STACK_ROWS", option, len(tree.splitlines()), count)
        if count:
            break


env = dict(os.environ, HARBOR_HEAP="1")
stacks = env.get("HARBOR_STACKS") == "1"
if stacks:
    env["MallocStackLogging"] = "1"
child = subprocess.Popen(sys.argv[1:], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         text=True, env=env)
pid = str(child.pid)
stages = []
seen = []
for line in child.stdout:
    if line.startswith(("SOURCES ", "MEM ", "VARIANT ")):
        print(line.strip())
    if not line.startswith("HEAP "):
        continue
    stage = line.split()[1]
    stages.append(stage)
    print("HEAP", stage, flush=True)
    if env.get("QA_PANORAMA") and stage != "panorama":
        pass
    elif not stacks:
        seen.append(heap(pid))
        vmmap(pid)
    elif stage == "first":
        history(pid)
    child.stdin.write("\n")
    child.stdin.flush()
assert child.wait() == 0 and stages in (["ready", "first", "twelve", "unloaded"], ["ready", "first", "twelve", "panorama", "unloaded"])
assert all(seen), "Missing aggregate CFString storage row"
