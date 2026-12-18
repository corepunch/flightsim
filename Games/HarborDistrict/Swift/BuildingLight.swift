import Metal
import SceneKit
import simd

/// One static volume for all building detail levels. A wide façade can be a
/// single quad, so its corners alone cannot capture the shade between trees.
struct BuildingLight {
    private static let side = 512, layers = 16
    private static let step: Float = 2
    private let low, pitch: Vec
    private var shade = [UInt8](repeating:0,count:side*side*layers)

    private init(low: Vec, high: Vec) {
        self.low = low
        pitch = (high-low)/Float(Self.side)
    }

    private mutating func addTree(at foot: SIMD3<Float>, height: Float) {
        let center = foot + SIMD3<Float>(0,0.72*height,0)
        let radius = min(height*1.12,12)
        let side = Self.side
        let limit = Vec(repeating:Float(side))
        let first = SIMD2<Int>(simd_clamp(floor((center.xz-radius-low)/pitch),.zero,limit))
        let end = SIMD2<Int>(simd_clamp(ceil((center.xz+radius-low)/pitch),.zero,limit))
        for z in first.y..<end.y {
            for x in first.x..<end.x {
                let ground = low+(Vec(Float(x),Float(z))+0.5)*pitch
                let d2 = simd_distance_squared(ground,center.xz)
                for y in 0..<Self.layers {
                    let rise = Float(y)*Self.step-center.y
                    let weight = 1-(d2+rise*rise)/(radius*radius)
                    if weight <= 0 { continue }
                    // Let the strongest crown win so avenues stay translucent.
                    let i = (y*side+z)*side+x
                    shade[i] = max(shade[i],UInt8(255*weight*weight))
                }
            }
        }
    }

    private func volume() -> SCNMaterialProperty? {
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .r8Unorm
        d.width = Self.side
        d.height = Self.side
        d.depth = Self.layers
        d.usage = .shaderRead
        guard let texture = MTLCreateSystemDefaultDevice()?.makeTexture(descriptor:d) else { return nil }
        shade.withUnsafeBytes { bytes in
            texture.replace(region:MTLRegionMake3D(0,0,0,d.width,d.height,d.depth),mipmapLevel:0,slice:0,
                            withBytes:bytes.baseAddress!,bytesPerRow:d.width,bytesPerImage:d.width*d.height)
        }
        return SCNMaterialProperty(contents:texture)
    }

    static func palette(_ materials: [SCNMaterial], city: CityMap) -> [SCNMaterial] {
        let low = city.low, high = city.high
        var field = BuildingLight(low:low,high:high)
        for (i,p) in city.fixtures.enumerated() where p.kind == .tree {
            let model = BlockPlantRenderer.streetTree(i%3)
            field.addTree(at:p.position,height:Float(model.boundingBox.max.y)*BlockPlantRenderer.treeScale(p.scale))
        }
        guard let volume = field.volume() else { return materials }
        // Both surveys use street level Y = 0. Keep the gradient independent
        // of the height of the roof or the number of storeys in a wall.
        let lighting = """

        float3 facadePoint = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xyz;
        float streetLight = mix(0.74,1.0,smoothstep(0.0,24.0,facadePoint.y));
        float2 footprint = (facadePoint.xz-float2(\(low.x),\(low.y))) / float2(\(high.x-low.x),\(high.y-low.y));
        float levelY = (facadePoint.y/\(step)+0.5)/\(Float(layers));
        constexpr sampler treeSampler(filter::linear,address::clamp_to_zero);
        float crown = treeShade.sample(treeSampler,float3(footprint,levelY)).r;
        _output.color.rgb *= streetLight * (1.0-crown*float3(0.58,0.37,0.64));
        """
        return materials.enumerated().map { slot,source in
            if slot == 4 || slot == CityMesh.deckLight { return source }
            let material = source.copy() as! SCNMaterial
            var modifiers = material.shaderModifiers ?? [:]
            let fragment = modifiers[.fragment] ?? "#pragma arguments\n#pragma body"
            modifiers[.fragment] = fragment.replacingOccurrences(of:"#pragma arguments",
                with:"#pragma arguments\ntexture3d<float> treeShade;") + lighting
            material.shaderModifiers = modifiers
            material.setValue(volume,forKey:"treeShade")
            return material
        }
    }
}
