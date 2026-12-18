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

/// Neighbouring road, curb and footway triangles sample the same deposits.
/// Rotate the broad stains against the fine pitting so their repeats separate.
enum StreetWeather {
    private static let fractures: SCNMaterialProperty = {
        let photo = ArchitecturePhotos.require("Games/HarborDistrict/Data/StreetBlock/fractures.png")
        let masks = SCNMaterialProperty(contents:photo)
        masks.mipFilter = .linear
        return masks
    }()

    static func bind(_ material: SCNMaterial) {
        material.setValue(ArchitecturePhotos.deck.diffuse,forKey:"aggregate")
        material.setValue(fractures,forKey:"fractures")
    }

    static let arguments = """
    texture2d<float> aggregate;
    texture2d<float> fractures;
    """

    private static let field = """
    float2 washUV = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);
    float wash = aggregate.sample(tiled,washUV/17.3).g;
    float flecks = aggregate.sample(tiled,p.yx/5.73).g;
    float pores = aggregate.sample(tiled,float2(washUV.y,-washUV.x)/1.37).g;
    float wear = smoothstep(0.065,0.29,0.65*wash+0.35*flecks);
    float silt = 1.0-smoothstep(0.105,0.149,0.52*wash+0.31*flecks+0.17*pores);
    float pits = 1.0-smoothstep(0.073,0.112,0.7*pores+0.3*flecks);
    float chalk = smoothstep(0.194,0.258,0.40*wash+0.60*flecks);
    float3 weather = 1.0+0.06*chalk-float3(0.06,0.08,0.10)*silt-0.09*pits;
    // Keep fractures in map space through junctions and painted triangles.
    // Separate the two scans in scale and direction. Larger stains control
    // where sections break up instead of repeating an entire broken tile.
    constexpr sampler crackTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));
    float fatigue = 0.35*(1.0-smoothstep(0.095,0.145,0.72*wash+0.28*flecks));
    """

    static let asphalt = field + """
    float3 broken = fractures.sample(crackTile,p/3.67).rgb;
    float split = fractures.sample(crackTile,washUV.yx/float2(5.31,7.23)).g;
    float breakage = fatigue*smoothstep(0.015,0.37,broken.r);
    float crack = max(breakage,0.35*smoothstep(0.1,0.65,split)*smoothstep(0.13,0.22,flecks));
    float chip = fatigue*broken.b*(1.0-crack);
    """

    // A poured slab cracks independently of the adjacent carriageway.
    static let concrete = field + """
    float3 broken = fractures.sample(crackTile,washUV/2.81).rgb;
    float crack = fatigue*smoothstep(0.015,0.37,broken.r);
    float chip = fatigue*broken.b*(1.0-crack);
    """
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

    // Both the city bed and authored road overlays sample the same weather
    // field. Grade the diffuse reflectance before the scene applies light.
    private enum Pattern { case lanes, bikeLane, marking, yellow, lot, asphaltLot }

    private static func roadMaterial(_ pattern: Pattern) -> SCNMaterial {
        let mat = material("asphalt",file:"asphalt.jpg",
                           tilePixels:ArchitecturePhotos.tilePixels)
        StreetWeather.bind(mat)
        let trafficPattern: String
        var arguments = "", finish = ""
        switch pattern {
        case .lanes, .bikeLane, .marking, .yellow, .lot, .asphaltLot:
            // Mirror alternate lanes so both sides of each boundary sample
            // the same edge. Crossings fade back to the shared mineral bed.
            let tar = SCNMaterialProperty(contents:mat.diffuse.contents!)
            tar.mipFilter = .linear
            mat.setValue(tar,forKey:"tar")
            mat.diffuse.contentsTransform = SCNMatrix4Identity
            arguments = "texture2d<float> tar;"
            trafficPattern = """
        \(SurfaceTile.stripSampler)
        float2 street = _surface.diffuseTexcoord;
        float2 lanes = float2(street.y,in.profile);
        float edge = 0.5*lanes.y-abs(lanes.x);
        float grit = step(0.5,lanes.y)*smoothstep(-0.15,0.02,edge)*(1.0-smoothstep(0.02,0.24+0.12*wear,edge));
        float across = abs(fract((lanes.x+0.5*lanes.y)*0.5)*2.0-1.0);
        float laneCenter = abs(across-0.5);
        float traffic = (1.0-smoothstep(0.18,0.42,laneCenter))*smoothstep(0.02,0.2,edge);
        traffic = mix(0.55,traffic,in.laneWeight);
        grit *= in.laneWeight;
        constexpr sampler roadTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));
        float3 bed = tar.sample(roadTile,p*0.5).rgb;
        float2 ribbon = float2(street.x*0.5,across);
        float3 paving = tar.sample(stripTile,ribbon).rgb;
        float3 rock = mix(bed,paving,0.72*in.laneWeight*step(0.5,lanes.y));
        _surface.diffuse.rgb = rock*(0.91+0.12*wear);
        """
            if pattern == .marking || pattern == .yellow {
                mat.setValue(whitePaint.diffuse,forKey:"marking")
                arguments += "\ntexture2d<float> marking;"
                finish = """
        // The paint photo has transparent margins. Mirror its interior so a
        // divider centred on the lane boundary stays a single solid stroke.
        float along = abs(fract(0.5*ribbon.x)*2.0-1.0);
        float4 chips = marking.sample(stripTile,0.08+0.84*float2(along,across)).rgba;
        // Worn paint exposes the exact bed underneath, even where an
        // old crosswalk crosses wheel paths or a split in the asphalt.
        float scuff = saturate(0.52*silt+0.80*pits+0.36*traffic+0.28*fatigue+0.19*wheels);
        float flake = smoothstep(0.42,0.78,scuff+1.6*(0.15-pores));
        float coverage = chips.a*(0.78+0.19*wear)*(1.0-0.24*flake)*(1.0-0.95*crack);
        float3 ivory = chips.rgb/max(0.1,chips.a) * \(pattern == .yellow ? "float3(1.0,0.62,0.035)" : "float3(1.0)");
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,ivory,coverage);
        """
            } else if pattern == .bikeLane {
                finish = """
                _surface.diffuse.rgb *= mix(float3(0.31,0.72,0.46),float3(0.62,0.76,0.64),silt);
                """
            } else if pattern == .lot || pattern == .asphaltLot {
                // Both finishes follow only the clipped aisle axes. The
                // generic paved class mixes the two shared mineral photos.
                finish = """
                float3 coarse = aggregate.sample(tiled,washUV/4.0).rgb;
                float neutral = dot(coarse,float3(0.2126,0.7152,0.0722))*0.40+0.155;
                _surface.diffuse.rgb = mix(_surface.diffuse.rgb,float3(neutral)*grade,\(pattern == .lot ? "0.72" : "0.12"));
                """
            }
        }
        mat.shaderModifiers = [.geometry:SurfaceTile.stripGeometry,.surface:"""
        #pragma arguments
        \(StreetWeather.arguments)
        \(arguments)
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        \(StreetWeather.asphalt)
        \(trafficPattern)
        float grain = smoothstep(0.08,0.32,flecks);
        float grade = (0.89+0.24*wear+0.12*grain)*(1.0-traffic*0.18);
        float3 tint = mix(float3(4.59,4.03,3.83),float3(3.10,2.44,2.07),grit*(0.96-0.32*grain));
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,float3(0.056),0.15)*grade*tint;
        // A cleaner pair of wheel tracks borders a less travelled centre.
        float wheels = (1.0-smoothstep(0.035,0.145,abs(laneCenter-0.23)))*in.laneWeight*step(0.5,lanes.y);
        float deposit = saturate(grit*(0.08+0.16*silt+0.12*pits)+0.08*fatigue);
        _surface.diffuse.rgb *= (1.0-0.20*wheels)*(1.0-float3(0.37,0.49,0.60)*deposit);
        \(finish)
        _surface.diffuse.rgb *= mix(float3(1.0),weather,0.63+0.37*grit)*(1.0-0.80*crack-0.29*chip);
        """]
        return mat
    }

    static let asphaltWalk = walkMaterial("asphalt",weather:StreetWeather.asphalt)
    static let paverWalk = walkMaterial("paving-stones",weather:StreetWeather.concrete)

    private static func walkMaterial(_ name: String,weather: String) -> SCNMaterial {
        let m = material(name,file:name+".jpg",tilePixels:ArchitecturePhotos.tilePixels)
        StreetWeather.bind(m)
        m.shaderModifiers = [.surface:"""
        #pragma arguments
        \(StreetWeather.arguments)
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        \(weather)
        _surface.diffuse.rgb *= weather*(1.0-0.70*crack-0.24*chip);
        """]
        return m
    }

    static let pavedLot = roadMaterial(.lot)
    static let asphaltLot = roadMaterial(.asphaltLot)
    static let bikeLane = roadMaterial(.bikeLane)
    static let cityLanes = roadMaterial(.lanes)
    static let yellowPaint = roadMaterial(.yellow)
    static let cityPaint = roadMaterial(.marking)
    static let curb: SCNMaterial = {
        let m = material("curb",file:"curb.jpg",tilePixels:128)
        m.diffuse.wrapT = .clamp
        StreetWeather.bind(m)
        m.shaderModifiers = [.surface:"""
        #pragma arguments
        \(StreetWeather.arguments)
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        \(StreetWeather.concrete)
        float2 uv = _surface.diffuseTexcoord;
        \(SurfaceTile.slabJoint)
        float lip = 1.0-smoothstep(0.006,0.025,abs(uv.y-0.148));
        float shade = smoothstep(0.0,0.09,uv.y)*(1.0-smoothstep(0.267,0.308,uv.y));
        float wick = 1.0-smoothstep(0.0,0.045+0.12*silt,uv.y);
        float dirt = max(wick,1.0-shade)*saturate(0.30+0.6*silt+0.4*pits);
        _surface.diffuse.rgb *= weather*(0.50+0.95*shade+0.32*lip)*(1.0-0.64*cut);
        _surface.diffuse.rgb *= (1.0-0.18*dirt)*(1.0-0.48*crack-0.22*chip);
        """]
        return m
    }()
    static let whitePaint=material("ivory-worn-marking",file:"white.png",transparent:true)
    static let dustStamp: SCNMaterial = {
        let dust = material("gutter-grit",file:"dust.png",transparent:true)
        dust.transparency = 0.25
        return dust
    }()
    // The local mask supplies broken edges. Sample the infill in metres so
    // narrow trench repairs and wide resurfaced panels keep the same grain.
    static let repairStamp: SCNMaterial = {
        let m = material("asphalt-repair",file:"repair.png",transparent:true)
        m.setValue(ArchitecturePhotos.deck.diffuse,forKey:"stone")
        m.shaderModifiers = [.geometry:"""
        #pragma varyings
        float2 repairSize;
        #pragma body
        out.repairSize = _geometry.color.gb;
        _geometry.color = float4(_geometry.color.rrr,1.0);
        """,.surface:"""
        #pragma arguments
        texture2d<float> stone;
        #pragma transparent
        #pragma body
        constexpr sampler tile(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        float grain = stone.sample(tile,p.yx/2.0).g;
        float blotch = stone.sample(tile,p/8.31).g;
        float aged = 1.0-smoothstep(0.11,0.21,blotch);
        // Long utility cuts have sawn corners. Squarer fills can follow
        // a ragged pothole. Distances are in metres, including the seal.
        float2 size = in.repairSize;
        float shortSide = min(size.x,size.y);
        float roundness = smoothstep(0.34,0.90,shortSide/max(size.x,size.y));
        float radius = 0.025+0.36*shortSide*roundness;
        float2 q = (abs(_surface.diffuseTexcoord-0.5)-0.5)*size+radius+0.085;
        float edge = length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;
        edge += clamp((0.13+0.30*roundness)*(grain-0.16)+0.20*(blotch-0.16),-0.045,0.095);
        float seal = (1.0-smoothstep(0.009,0.036,abs(edge)))*(1.0-0.55*roundness);
        float fill = (0.034+0.16*grain+0.036*aged)*(1.0-0.64*seal);
        _surface.diffuse.a = (1.0-smoothstep(0.01,0.039,edge))*
                             saturate(0.86-0.27*aged+0.32*_surface.diffuse.a+0.38*seal);
        _surface.diffuse.rgb = float3(0.90,0.95,1.0)*fill*_surface.diffuse.a;
        """]
        return m
    }()
    static let drains=material("iron-drain",file:"drain.png",transparent:true)

}
