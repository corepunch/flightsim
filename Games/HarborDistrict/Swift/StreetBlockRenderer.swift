import Foundation
import SceneKit
import CoreGraphics
import simd

/// Static scenery has baked vertex colors. Props use the same stream layout.
enum HarborVertexAO {
    static func source(_ visibility: [Float]) -> SCNGeometrySource {
        let colors = visibility.map { SIMD4<Float>($0,$0,$0,1) }
        let bytes = colors.withUnsafeBufferPointer { Data(buffer:$0) }
        return SCNGeometrySource(data:bytes,semantic:.color,vectorCount:colors.count,
                                 usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,
                                 dataOffset:0,dataStride:MemoryLayout<SIMD4<Float>>.stride)
    }
}

/// Authored surface art for one district tile. This layer has no collision.
enum StreetBlockRenderer {
    private static func material(_ name: String, file: String, tilePixels: Int? = nil,
                                 transparent: Bool = false) -> SCNMaterial {
        let mat=SCNMaterial()
        mat.name="StreetBlock:" + name
        mat.lightingModel = .lambert
        mat.diffuse.contents = ArchitecturePhotos.require("Games/HarborDistrict/Data/StreetBlock/"+file,
                                                          tilePixels:tilePixels)
        mat.diffuse.minificationFilter = .linear
        mat.diffuse.magnificationFilter = .linear
        mat.diffuse.mipFilter = .linear
        mat.diffuse.maxAnisotropy = 8
        if tilePixels != nil { SurfaceTile.apply(to:mat) }
        if transparent {
            mat.blendMode = .alpha
            mat.transparencyMode = .aOne
            mat.readsFromDepthBuffer=true
            mat.writesToDepthBuffer=false
        }
        return mat
    }

    private static let aggregate = ArchitecturePhotos.require("Games/HarborDistrict/Data/Architecture/concrete_floor_02.jpg",
                                                             tilePixels:ArchitecturePhotos.tilePixels)

    // Both the city bed and authored road overlays sample the same weather
    // field. Grade the diffuse reflectance before the scene applies light.
    private enum Pattern { case circle, ribbon, lanes, marking, cycle }

    private static func roadMaterial(_ pattern: Pattern) -> SCNMaterial {
        let mat = material("asphalt",file:"asphalt.jpg",
                           tilePixels:ArchitecturePhotos.tilePixels)
        let circle = HarborCircle.market
        let detail = SCNMaterialProperty(contents:aggregate)
        detail.mipFilter = .linear
        mat.setValue(detail,forKey:"aggregate")
        // The first UV axis of a ribbon measures signed metres from its
        // centre. Its tracks follow the bend, including on the bridge deck.
        let trafficPattern: String
        var arguments = "", finish = ""
        switch pattern {
        case .ribbon:
            trafficPattern = """
        float across = abs(_surface.diffuseTexcoord.x) * 2.0;
        float grit = smoothstep(3.55,4.35,across);
        float track = abs(abs(across-2.7)-0.78);
        float traffic = 1.0-smoothstep(0.04,0.52,track);
        """
        case .circle:
            trafficPattern = """
        float radial = distance(p,float2(\(circle.center.x),\(circle.center.y)));
        float grit = 1.0-smoothstep(0.0,0.47+wear*0.65,radial-\(circle.island));
        float traffic = 1.0-smoothstep(0.02,0.57,abs(abs(radial-7.9)-0.78));
        """
        case .lanes, .marking, .cycle:
            // City UVs measure signed lane widths from the centre and the
            // lane count. Keep the aggregate continuous through intersections.
            let tar = SCNMaterialProperty(contents:mat.diffuse.contents!)
            tar.mipFilter = .linear
            mat.setValue(tar,forKey:"tar")
            mat.diffuse.contentsTransform = SCNMatrix4Identity
            arguments = "texture2d<float> tar;"
            trafficPattern = """
        float2 lanes = _surface.diffuseTexcoord;
        float edge = 0.5*lanes.y-abs(lanes.x);
        float grit = smoothstep(-0.15,0.02,edge)*(1.0-smoothstep(0.02,0.24+0.12*wear,edge));
        float tyre = abs(abs(fract(lanes.x+0.5*lanes.y)-0.5)-0.245);
        float traffic = (1.0-smoothstep(0.02,0.155,tyre))*smoothstep(0.02,0.2,edge);
        constexpr sampler roadTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));
        float3 rock = tar.sample(roadTile,p*0.5).rgb;
        _surface.diffuse.rgb = rock*(0.78+0.26*wear);
        """
            if pattern == .marking {
                mat.setValue(whitePaint.diffuse,forKey:"marking")
                arguments += "\ntexture2d<float> marking;"
                finish = """
        float4 chips = marking.sample(roadTile,uv/1.82).rgba;
        float coverage = saturate(chips.a*(1.15-0.32*traffic)*(0.76+0.32*wear));
        float3 ivory = chips.rgb/max(0.1,chips.a);
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,ivory,coverage);
        """
            } else if pattern == .cycle {
                finish = "_surface.diffuse.rgb *= mix(float3(0.76,0.15,0.10),float3(0.9,0.42,0.29),wear);"
            }
        }
        mat.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> aggregate;
        \(arguments)
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        float2 uv = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);
        float broad = aggregate.sample(tiled,uv/17.3).g;
        float fine = aggregate.sample(tiled,p.yx/5.73).g;
        float wear = smoothstep(0.065,0.29,0.65*broad+0.35*fine);
        \(trafficPattern)
        float grain = smoothstep(0.08,0.32,fine);
        float grade = (0.88+0.32*wear+0.14*grain)*(1.0-traffic*(0.09+0.19*grain));
        float3 tint = mix(float3(3.90,4.35,4.55),float3(2.84,2.67,2.32),grit*(1.0-0.6*grain));
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,float3(0.056),0.23)*grade*tint;
        \(finish)
        """]
        return mat
    }

    static let ribbonAsphalt = roadMaterial(.ribbon)
    static let asphalt = roadMaterial(.circle)
    static let cityLanes = roadMaterial(.lanes)
    static let cityPaint = roadMaterial(.marking)
    static let cycleLane = roadMaterial(.cycle)
    static func cityAsphalt(extent: Float) -> SCNMaterial {
        // SCNPlane has 0...1 UVs, unlike street meshes authored in metres.
        return SurfaceTile.fitted(asphalt,metresPerUV:Vec(repeating:2*extent))
    }
    static let concrete=material("paving",file:"pavement.jpg",tilePixels:ArchitecturePhotos.tilePixels)
    static let curb=material("curb",file:"curb.jpg",tilePixels:128)
    static let whitePaint=material("ivory-worn-marking",file:"white.png",transparent:true)
    static let yellowPaint=material("yellow-worn-marking",file:"yellow.png",transparent:true)
    static let dustStamp=material("gutter-grit",file:"dust.png",transparent:true)
    // The local mask supplies broken edges. Sample the infill in metres so
    // narrow trench repairs and wide resurfaced panels keep the same grain.
    static let repairStamp: SCNMaterial = {
        let m = material("asphalt-repair",file:"repair.png",transparent:true)
        let stone = SCNMaterialProperty(contents:aggregate)
        stone.mipFilter = .linear
        m.setValue(stone,forKey:"stone")
        m.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> stone;
        #pragma transparent
        #pragma body
        constexpr sampler tile(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        float grain = stone.sample(tile,p.yx/2.0).g;
        float blotch = stone.sample(tile,p/8.31).g;
        float2 q = abs(_surface.diffuseTexcoord*2.0-1.0);
        float aged = 1.0-smoothstep(0.10,0.22,blotch);
        float edge = mix(max(q.x,q.y),length(q),0.38*aged)
                   + (0.18+0.20*aged)*(grain-0.18)+0.25*(blotch-0.18);
        float band = abs(edge-0.83);
        float seal = (1.0-smoothstep(0.012,0.052,band))*smoothstep(0.055,0.22,blotch);
        float fill = 0.093+0.29*grain+0.19*blotch;
        _surface.diffuse.a = (1.0-smoothstep(0.86,0.99,edge))*
                             saturate(0.32+0.68*_surface.diffuse.a+0.38*seal);
        _surface.diffuse.rgb = float3(0.95,1.0,1.03)*fill*(1.0-0.48*seal)*_surface.diffuse.a;
        """]
        return m
    }()
    static let drains=material("iron-drain",file:"drain.png",transparent:true)

    static let finishes = [repairStamp,dustStamp,drains,whitePaint,yellowPaint]
}
