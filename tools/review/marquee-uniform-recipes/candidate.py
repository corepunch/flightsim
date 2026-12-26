#!/usr/bin/env python3
"""Generate the temporary candidate from the exact authored materials, not a second renderer."""
from pathlib import Path
import sys
root = Path(sys.argv[1])
out = Path(sys.argv[2])
src = (root / 'plugins/buildings/src/LCPalette.m').read_text()
old = '''    NSString *surface = [NSString stringWithFormat:
        @"#pragma body\\n"
        @"float grain = dot(_surface.multiply.rgb, float3(0.2126,0.7152,0.0722));\\n"
        @"_surface.multiply.rgb = float3(clamp(%f + %f * grain, 0.25, 1.45));\\n", base, contrast];
    m.shaderModifiers = @{SCNShaderModifierEntryPointSurface:surface};
    LCUseVertexVisibility(m,YES);'''
new = '''    static NSString *const surface =
        @"#pragma arguments\\n"
        @"float lcGrainBase;\\n"
        @"float lcGrainContrast;\\n"
        @"#pragma body\\n"
        @"float grain = dot(_surface.multiply.rgb, float3(0.2126,0.7152,0.0722));\\n"
        @"_surface.multiply.rgb = float3(clamp(lcGrainBase + lcGrainContrast * grain, 0.25, 1.45));\\n";
    m.shaderModifiers = @{SCNShaderModifierEntryPointSurface:surface};
    LCUseVertexVisibility(m,YES);
    [m setValue:@(base) forKey:@"lcGrainBase"];
    [m setValue:@(contrast) forKey:@"lcGrainContrast"];'''
assert src.count(old) == 1, 'Expected exactly one current authored material function'
(out / 'BaselinePalette.m').write_text(src)
(out / 'UniformPalette.m').write_text(src.replace(old,new))
canopy = (root / 'plugins/city/render/BuildingLight.m').read_text()
start = canopy.index('static NSString *const TreeLighting =')
end = canopy.index(';\n\n',start)+1
(out / 'TreeLighting.inc').write_text(canopy[start:end]+'\n')
assert '@"texture3d<float> treeShade;\\nfloat4 treeShadeBounds;"' in canopy
city = (root / 'plugins/city/render/CityRender.m').read_text()
start = city.index('static CGImageRef DecodeCityImage(')
end = city.index('\nSCNGeometrySource *LCVertexAO',start)
(out / 'CityTexture.inc').write_text(city[start:end]+'\n')
