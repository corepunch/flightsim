#import "WorldProbeMaterial.h"
#import "../render/presentation/Presentation.h"

// Local matte response for moving models and unbaked prop meshes only. Keep
// BSP lightmaps, real emissive texture output and external ship lighting intact.
void WorldConfigureProbeMaterial(SCNMaterial *m) {
    m.lightingModelName=SCNLightingModelConstant;
    m.shaderModifiers=@{SCNShaderModifierEntryPointSurface:
        @"#pragma arguments\n"
         "float3 driftProbeAmbient;\n"
         "float3 driftProbeDirected;\n"
         "float3 driftProbeDirection;\n"
         "float driftProbeWrap;\n"
         "#pragma body\n"
         "float3 toLight = normalize((scn_frame.viewTransform * float4(driftProbeDirection,0.0)).xyz);\n"
         "float nDotL = dot(normalize(_surface.normal),toLight);\n"
         "float incidence = saturate((nDotL + driftProbeWrap) / (1.0 + driftProbeWrap));\n"
         "float3 reflected = min(float3(0.90), driftProbeAmbient + driftProbeDirected * incidence);\n"
         "_surface.diffuse.rgb *= reflected;\n"};
}

NSArray<SCNMaterial *> *WorldProbeMaterials(SCNNode *root) {
    NSMutableArray *out=[NSMutableArray array];
    [root enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
        SCNSkinner *skin=node.skinner;SCNGeometry *source=node.geometry;
        if (!source) return;
        // Every actor has its own skinner and bone hierarchy. Keep the same
        // geometry sources/weights; give this instance a separate material set.
        SCNGeometry *geometry=[source copy];NSMutableArray *mats=[NSMutableArray array];
        for (SCNMaterial *original in source.materials) {
            SCNMaterial *m=[original copy];
            WorldConfigureProbeMaterial(m);
            [mats addObject:m];[out addObject:m];
        }
        geometry.materials=mats;
        if (skin) {
            // Rebind the identical rig to its independent draw geometry. The
            // imported skinners share bind geometry across identical appearances;
            // changing those materials in place would light all people alike.
            SCNSkinner *instance=[SCNSkinner skinnerWithBaseGeometry:geometry bones:skin.bones
                         boneInverseBindTransforms:skin.boneInverseBindTransforms boneWeights:skin.boneWeights boneIndices:skin.boneIndices];
            instance.baseGeometryBindTransform=skin.baseGeometryBindTransform;instance.skeleton=skin.skeleton;
            node.geometry=geometry;node.skinner=instance;
            node.geometry.materials=mats;
        }else node.geometry=geometry;
    }];
    return out;
}

void WorldPaintProbeMaterials(NSArray<SCNMaterial *> *materials, WorldLightSample sample, float submitted[10], bool *submittedValid) {
    // The lightgrid contains the map's low authored background and individual
    // practical emitters. Give a restrained diffuse floor (legibility), compress
    // the directional range, and soften the terminator instead of adding a lamp
    // locked to the player's head. No alteration to albedo, shadows or emission.
    float a=simd_reduce_max(sample.ambient),d=simd_reduce_max(sample.directed);
    simd_float3 ambient=(simd_float3){.28f,.28f,.28f}+.23f*sample.ambient/(a+.10f);
    simd_float3 direct=.34f*sample.directed/(d+.22f);
    float wrap=.65f;
    simd_float3 n=sample.direction;
    const float values[]={ambient.x,ambient.y,ambient.z,direct.x,direct.y,direct.z,n.x,n.y,n.z,wrap};
    if (!RenderUniformBlockNeedsSubmission(submitted,submittedValid,values,sizeof(values))) return;

    NSValue *av=[NSValue valueWithSCNVector3:SCNVector3Make(ambient.x,ambient.y,ambient.z)];
    NSValue *dv=[NSValue valueWithSCNVector3:SCNVector3Make(direct.x,direct.y,direct.z)];
    NSValue *nv=[NSValue valueWithSCNVector3:SCNVector3Make(n.x,n.y,n.z)];
    for (SCNMaterial *m in materials) {
        [m setValue:av forKey:@"driftProbeAmbient"];[m setValue:dv forKey:@"driftProbeDirected"];
        [m setValue:nv forKey:@"driftProbeDirection"];[m setValue:@(wrap) forKey:@"driftProbeWrap"];
    }
}

