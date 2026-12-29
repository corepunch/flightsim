#import "../../../sources/world/WorldProbeMaterial.h"
#import <math.h>
#include <assert.h>

int main(void) {@autoreleasepool {
    // Fixed source oracle: the exact previous native Driftline matte mapping.
    SCNMaterial *a=[SCNMaterial material];SCNMaterial *b=[SCNMaterial material];
    WorldConfigureProbeMaterial(a);WorldConfigureProbeMaterial(b);
    assert([a.lightingModelName isEqual:SCNLightingModelConstant]);
    assert([a.shaderModifiers isEqual:b.shaderModifiers]);
    assert([a.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"_surface.diffuse.rgb *= reflected;"]);
    float previous[10]={0};bool valid=false;
    for (unsigned i=0;i<257;i++) {
        WorldLightSample s={{(i%41)/40.f,(i%31)/30.f,(i%21)/20.f},
                           {(i%13)/12.f,(i%19)/18.f,(i%27)/26.f},
                           simd_normalize((simd_float3){1,(i%17)/16.f,-1})};
        WorldPaintProbeMaterials(@[a,b],s,previous,&valid);assert(valid);
        float am=simd_reduce_max(s.ambient),di=simd_reduce_max(s.directed);
        simd_float3 ambient=(simd_float3){.28f,.28f,.28f}+.23f*s.ambient/(am+.10f);
        simd_float3 direct=.34f*s.directed/(di+.22f);
        float exact[]={ambient.x,ambient.y,ambient.z,direct.x,direct.y,direct.z,s.direction.x,s.direction.y,s.direction.z,.65f};
        assert(memcmp(previous,exact,sizeof(exact))==0);
        id submitted=[a valueForKey:@"driftProbeAmbient"];
        WorldPaintProbeMaterials(@[a,b],s,previous,&valid);
        assert([[a valueForKey:@"driftProbeAmbient"] isEqual:submitted]);
        assert([[a valueForKey:@"driftProbeAmbient"] isEqual:[b valueForKey:@"driftProbeAmbient"]]);
    }
    SCNGeometry *originalGeometry=[SCNBox boxWithWidth:1 height:2 length:1 chamferRadius:0];
    SCNMaterial *original=[SCNMaterial material];originalGeometry.materials=@[original];
    SCNNode *root=[SCNNode nodeWithGeometry:originalGeometry];
    NSArray *bound=WorldProbeMaterials(root);assert(bound.count==1&&bound[0]!=original);
    assert(root.geometry!=originalGeometry&&root.geometry.firstMaterial==bound[0]&&originalGeometry.firstMaterial==original);
    assert(!original.shaderModifiers.count&&[root.geometry.firstMaterial.shaderModifiers isEqual:a.shaderModifiers]);
    puts("PASS 257 exact shared matte samples, idempotent native uniform submissions, isolated material/geometry ownership");return 0;
}}
