import Foundation
import SceneKit
import CoreGraphics
import simd

/// Share each tree and palm across all streamed cells.
enum BlockPlantRenderer {
    private static let streetTrees: [SCNGeometry] = {
        let folder = "Games/HarborDistrict/Data/Foliage/"
        let bark = material(ArchitecturePhotos.require(folder+"street-bark.jpg"))
        bark.diffuse.wrapT = .repeat
        let leaves = cutout(ArchitecturePhotos.require(folder+"street-foliage.png"))
        let fronds = cutout(ArchitecturePhotos.require(folder+"palm-frond.png"))
        let models = Kit(.tree,bark,leaves).models + Kit(.palm,bark,fronds).models
        return models.map { model in
            model.near.levelsOfDetail = [SCNLevelOfDetail(geometry:model.far,worldSpaceDistance:28)]
            return model.near
        }
    }()

    static func streetTree(_ seed: Int) -> SCNGeometry { streetTrees[seed % streetTrees.count] }

    // Let smaller street trees mature without enlarging tall surveyed specimens.
    static func treeScale(_ scale: Float) -> Float {
        max(scale, min(1.4, scale * 1.4))
    }

    private struct Kit {
        struct Model {
            let near, far: SCNGeometry
        }
        let models: [Model]
        enum Species: String { case tree, palm }

        init(_ species: Species, _ bark: SCNMaterial, _ leaves: SCNMaterial) {
            models = (0..<3).map { variant in
                let path = "Games/HarborDistrict/Data/Foliage/"+species.rawValue+String(variant)
                let mesh = StreetPropRenderer.Mesh(path:path,finishes:[0:bark,1:leaves])
                return Model(near:mesh.near,far:mesh.far!)
            }
        }

    }

    private static func cutout(_ image: CGImage) -> SCNMaterial {
        let leaf = material(image)
        leaf.isDoubleSided = true
        leaf.blendMode = .replace
        leaf.writesToDepthBuffer = true
        leaf.shaderModifiers = FoliageLighting.modifiers
        return leaf
    }

    private static func material(_ image: CGImage) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = image
        m.diffuse.mipFilter = .linear
        m.diffuse.minificationFilter = .linear
        m.diffuse.magnificationFilter = .linear
        m.diffuse.maxAnisotropy = 4
        return m
    }

}

private enum FoliageLighting {
    static let modifiers: [SCNShaderModifierEntryPoint:String] = [
        .geometry: """
        #pragma varyings
        float3 foliageNormal;
        #pragma body
        out.foliageNormal = normalize((scn_node.normalTransform * float4(_geometry.normal, 0.0)).xyz);
        """,
        .surface: """
        #pragma body
        _surface.normal = normalize(in.foliageNormal);
        """,
        // SceneKit also runs the fragment modifier when writing shadow
        // depth. A discard in the surface modifier only clips the colour pass.
        .fragment: """
        #pragma opaque
        #pragma body
        if (_output.color.a < 0.435) { discard_fragment(); }
        _output.color.a = 1.0;
        """,
        // Diffuse light wraps around a porous canopy. Backlit leaves
        // transmit a smaller share of the same shadowed light.
        .lightingModel: """
        #pragma body
        float incidence = dot(_surface.normal, _light.direction);
        float wrapped = saturate((incidence + 0.45) / 1.45);
        float transmitted = 0.24 * saturate(-incidence);
        _lightingContribution.diffuse += (wrapped + transmitted) * _light.intensity.rgb;
        """
    ]
}
