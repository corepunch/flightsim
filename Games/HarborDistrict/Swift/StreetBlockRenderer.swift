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
    private enum Pattern { case lanes, marking, yellow, cycle, lot, asphaltLot }

    private static func roadMaterial(_ pattern: Pattern) -> SCNMaterial {
        let mat = material("asphalt",file:"asphalt.jpg",
                           tilePixels:ArchitecturePhotos.tilePixels)
        let detail = SCNMaterialProperty(contents:aggregate)
        detail.mipFilter = .linear
        mat.setValue(detail,forKey:"aggregate")
        let trafficPattern: String
        var arguments = "", finish = ""
        switch pattern {
        case .lanes, .marking, .yellow, .cycle, .lot, .asphaltLot:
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
        float grit = step(0.5,lanes.y)*smoothstep(-0.15,0.02,edge)*(1.0-smoothstep(0.02,0.24+0.12*wear,edge));
        float tyre = abs(abs(fract(lanes.x+0.5*lanes.y)-0.5)-0.245);
        float traffic = (1.0-smoothstep(0.02,0.155,tyre))*smoothstep(0.02,0.2,edge);
        constexpr sampler roadTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));
        // The lateral lane coordinate is affine on each road triangle. Its
        // world-space gradient recovers the road's crosswise direction.
        float2 px = dfdx(p), py = dfdy(p);
        float lx = dfdx(lanes.x), ly = dfdy(lanes.x);
        float determinant = px.x*py.y-px.y*py.x;
        float2 gradient = float2(lx*py.y-ly*px.y,ly*px.x-lx*py.x);
        gradient *= determinant < 0.0 ? -1.0 : 1.0;
        float magnitude = length(gradient);
        float2 across = magnitude > 1e-8 ? gradient/magnitude : float2(1.0,0.0);
        if (across.x < 0.0 || (abs(across.x) < 0.0001 && across.y < 0.0)) across = -across;
        float2 roadUV = float2(dot(p,across),dot(p,float2(-across.y,across.x)));
        float3 rock = tar.sample(roadTile,roadUV*0.5).rgb;
        float longitudinal = aggregate.sample(roadTile,roadUV*float2(0.43,0.035)).g;
        _surface.diffuse.rgb = rock*(0.78+0.26*wear);
        """
            if pattern == .marking || pattern == .yellow {
                mat.setValue(whitePaint.diffuse,forKey:"marking")
                arguments += "\ntexture2d<float> marking;"
                finish = """
        float4 chips = marking.sample(roadTile,uv/1.82).rgba;
        float coverage = saturate(chips.a*(1.15-0.32*traffic)*(0.76+0.32*wear));
        float3 ivory = chips.rgb/max(0.1,chips.a) * \(pattern == .yellow ? "float3(1.0,0.62,0.035)" : "float3(1.0)");
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,ivory,coverage);
        """
            } else if pattern == .lot || pattern == .asphaltLot {
                // Both finishes follow only the clipped aisle axes. The
                // generic paved class mixes the two shared mineral photos.
                finish = """
                float3 coarse = aggregate.sample(tiled,uv/4.0).rgb;
                float neutral = dot(coarse,float3(0.2126,0.7152,0.0722))*0.40+0.155;
                _surface.diffuse.rgb = mix(_surface.diffuse.rgb,float3(neutral)*grade,\(pattern == .lot ? "0.72" : "0.12"));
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
        grade *= mix(0.90,1.08,smoothstep(0.06,0.30,longitudinal));
        float3 tint = mix(float3(3.90,4.35,4.55),float3(2.84,2.67,2.32),grit*(1.0-0.6*grain));
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,float3(0.056),0.23)*grade*tint;
        \(finish)
        """]
        return mat
    }

    static let asphalt = material("asphalt",file:"asphalt.jpg",tilePixels:ArchitecturePhotos.tilePixels)
    static let pavedLot = roadMaterial(.lot)
    static let asphaltLot = roadMaterial(.asphaltLot)
    static let cityLanes = roadMaterial(.lanes)
    static let yellowPaint = roadMaterial(.yellow)
    static let cityPaint = roadMaterial(.marking)
    static let cycleLane = roadMaterial(.cycle)
    static let concrete=material("paving",file:"pavement.jpg",tilePixels:ArchitecturePhotos.tilePixels)
    static let curb=material("curb",file:"curb.jpg",tilePixels:128)
    static let whitePaint=material("ivory-worn-marking",file:"white.png",transparent:true)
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

}
