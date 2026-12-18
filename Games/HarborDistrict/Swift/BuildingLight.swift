import Metal
import SceneKit
import simd

/// One static volume for all building detail levels. A wide façade can be a
/// single quad, so its corners alone cannot capture the shade between trees.
struct BuildingLight {
    private static let side = 512, layers = 16
    private static let step: Float = 2
    private let low, high, pitch: Vec
    private var ground = [UInt8](repeating:0,count:side*side)
    private var shade = [UInt8](repeating:0,count:side*side*layers)

    init(city: CityMap) {
        low = city.low
        high = city.high
        pitch = (high-low)/Float(Self.side)
        for (i,p) in city.fixtures.enumerated() where p.kind == .tree {
            let model = BlockPlantRenderer.streetTree(i%3)
            addTree(at:p.position,height:Float(model.boundingBox.max.y)*BlockPlantRenderer.treeScale(p.scale))
        }
    }

    private mutating func addTree(at foot: SIMD3<Float>, height: Float) {
        let center = foot + SIMD3<Float>(0,0.72*height,0)
        let radius = min(height*1.12,12)
        // Project the crown onto the street. The lowest volume slice alone
        // loses the shade of tall trees whose leaves are well above the road.
        let reach = 0.72*radius
        let side = Self.side
        let limit = Vec(repeating:Float(side))
        let first = SIMD2<Int>(simd_clamp(floor((center.xz-radius-low)/pitch),.zero,limit))
        let end = SIMD2<Int>(simd_clamp(ceil((center.xz+radius-low)/pitch),.zero,limit))
        for z in first.y..<end.y {
            for x in first.x..<end.x {
                let point = low+(Vec(Float(x),Float(z))+0.5)*pitch
                let d2 = simd_distance_squared(point,center.xz)
                let weight = max(0,1-d2/(reach*reach))
                let pixel = z*side+x
                ground[pixel] = max(ground[pixel],UInt8(255*weight*weight))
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

    func bindGround(to surfaces: [SCNMaterial]) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.r8Unorm,width:Self.side,height:Self.side,mipmapped:false)
        d.usage = .shaderRead
        guard let texture = MTLCreateSystemDefaultDevice()?.makeTexture(descriptor:d) else { return }
        ground.withUnsafeBytes { bytes in
            texture.replace(region:MTLRegionMake2D(0,0,d.width,d.height),mipmapLevel:0,
                            withBytes:bytes.baseAddress!,bytesPerRow:d.width)
        }
        let map = SCNMaterialProperty(contents:texture)
        let lighting = """

        float2 groundUV = (roadPoint.xz-float2(\(low.x),\(low.y))) / float2(\(high.x-low.x),\(high.y-low.y));
        constexpr sampler treeSampler(filter::linear,address::clamp_to_zero);
        float crown = canopyMap.sample(treeSampler,groundUV).r * (1.0-smoothstep(0.25,1.5,roadPoint.y));
        _output.color.rgb *= 1.0-crown*float3(0.72,0.50,0.78);
        """
        for surface in surfaces {
            let fragment = surface.shaderModifiers![.fragment]!
            surface.shaderModifiers?[.fragment] = fragment.replacingOccurrences(of:"#pragma arguments",
                with:"#pragma arguments\ntexture2d<float> canopyMap;") + lighting
            surface.setValue(map,forKey:"canopyMap")
        }
    }

    func palette(_ materials: [SCNMaterial]) -> [SCNMaterial] {
        guard let volume = volume() else { return materials }
        // Both surveys use street level Y = 0. Keep the gradient independent
        // of the height of the roof or the number of storeys in a wall.
        let lighting = """

        float3 facadePoint = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xyz;
        float streetLight = mix(0.52,1.0,smoothstep(0.0,24.0,facadePoint.y));
        float2 footprint = (facadePoint.xz-float2(\(low.x),\(low.y))) / float2(\(high.x-low.x),\(high.y-low.y));
        float levelY = (facadePoint.y/\(Self.step)+0.5)/\(Float(Self.layers));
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
