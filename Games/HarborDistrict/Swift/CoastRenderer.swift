import SceneKit
import simd

/// The sky and ground materials use the same local survey frame.
final class CoastRenderer {
    static let sky: CGImage = {
        let upper = ArchitecturePhotos.require("Games/HarborDistrict/Data/Coast/sky.jpg")
        guard let panorama = SkyPanoramaCreate(upper) else { fatalError("Expected a 4:1 upper sky") }
        return panorama
    }()
    let root = SCNNode()
    let region = CityMapRenderer(earth:CoastRenderer.inlandEarth)
    var buildingsReady: Bool { region.buildingsReady }
    init() {
        root.addChildNode(region.root)
    }

    private static let mapOrigin = "float2(\(CityMap.shared.low.x),\(CityMap.shared.low.y))"
    private static func photo(_ name: String) -> SCNMaterial {
        let m = material(0xFFFFFF)
        m.diffuse.contents = ArchitecturePhotos.require("Games/HarborDistrict/Data/Coast/\(name).jpg")
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        return m
    }

    // The curbside grass and paving share a strip. Only the outside edge
    // uses the world projection and survey masks of the adjoining lawn.
    static let sidewalk: SCNMaterial = {
        let m = SCNMaterial()
        m.name = "StreetBlock:sidewalk"
        m.lightingModel = .lambert
        let slab = ArchitecturePhotos.require("Games/HarborDistrict/Data/StreetBlock/pavement.jpg",
                                              tilePixels:ArchitecturePhotos.tilePixels)
        let image = SCNMaterialProperty(contents:slab)
        image.mipFilter = .linear
        m.setValue(image,forKey:"pavers")
        bindGrass(m)
        StreetWeather.bind(m)
        m.shaderModifiers = [.geometry:SurfaceTile.walkGeometry,.surface:"""
        #pragma arguments
        texture2d<float> pavers;
        \(StreetWeather.arguments)
        \(grassArguments)
        #pragma body
        \(grassBody)
        \(StreetWeather.concrete)
        constexpr sampler pavingTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));
        \(SurfaceTile.stripSampler)
        float2 uv = _surface.diffuseTexcoord;
        float inset = min(uv.y,in.vergeDepth);
        float3 paving = pavers.sample(stripTile,float2(in.course,inset)*0.5).rgb;
        float3 field = pavers.sample(pavingTile,p*0.5).rgb;
        float band = smoothstep(-0.15,0.08,inset)*(1.0-smoothstep(1.84,2.1,inset));
        float3 grain = mix(field,paving,band);
        // Vary the concrete pour, keeping the aggregate continuous across it.
        // Fade the block pattern before a whole slab fits inside a pixel.
        float2 course = float2(in.course,abs(inset)-0.68)/1.65;
        float2 slabIndex = floor(course);
        float pour = fract(52.982*fract(dot(slabIndex,float2(0.06711,0.00584))));
        float footprint = max(fwidth(course.x),fwidth(course.y));
        float contrast = 1.0-smoothstep(0.08,0.45,footprint);
        float curbside = 1.0-smoothstep(0.61,0.72,abs(inset));
        float3 slab = grain*float3(1.72,1.42,1.23)+float3(0.11,0.094,0.086);
        slab *= (1.0+0.34*(pour-0.5)*contrast)*(0.80+0.38*wear+0.11*chalk);
        float residue = 1.0-smoothstep(0.0,0.35+0.48*silt,min(abs(inset),in.lawnDepth));
        float grime = saturate(0.35*curbside+residue*(0.16+0.23*silt+0.16*pits)+0.15*fatigue);
        slab *= mix(float3(1.0),weather,0.72+0.28*residue)*(1.0-float3(0.46,0.55,0.65)*grime);
        slab *= 1.0-0.68*crack-0.25*chip;
        float lawn = 1.0-smoothstep(0.18,0.76,cover.r+cover.g);
        float edge = in.lawnDepth+clamp(0.14*(blade.g-0.20)+0.06*(broad.g-0.20),-0.023,0.023);
        float overlap = lawn*(1.0-smoothstep(0.015,0.075,edge));
        float contact = lawn*(1.0-smoothstep(0.01,0.12,edge));
        slab = mix(slab,grass*shade,overlap)*(1.0-0.19*contact);

        // A taper reveals less of the same course. Keep the fine blades
        // and the broad patches aligned to the curb through the blend.
        float3 turf = grassMap.sample(stripTile,float2(in.course*0.25,0.20+uv.y*0.25)).rgb;
        float3 patches = grassMap.sample(stripTile,float2(in.course/13.0,0.68+uv.y/13.0)).rgb;
        float3 vergeGrass = mix(turf,patches,0.22)*float3(0.52,0.83,0.47)*shade;
        float fringe = clamp(0.18*(turf.g-0.20)+0.08*(patches.g-0.20),-0.034,0.034);
        float seam = in.vergeDepth+fringe;
        float curbShade = 1.0-smoothstep(0.15,0.28,uv.y+fringe);
        float seamShade = 1.0-smoothstep(0.01,0.12,abs(seam));
        // Between opposing carriageways a signed inset can fall inside
        // both road profiles. A clamped strip there repeats one row of
        // texels across the island. Carry the lawn projection through it.
        float median = smoothstep(0.0,0.5,-uv.y);
        vergeGrass = mix(vergeGrass*(1.0-0.31*curbShade),grass*shade,median);
        _surface.diffuse.rgb = mix(vergeGrass,slab,smoothstep(-0.015,0.075,seam))*(1.0-0.19*seamShade);
        """]
        return m
    }()

    // Both grass edges are part of the photograph. Only the long axis repeats.
    static let trail: SCNMaterial = {
        let m = material(0xFFFFFF)
        m.name = "Coast:trail"
        m.diffuse.contents = ArchitecturePhotos.require("Games/HarborDistrict/Data/Coast/trail.png")
        m.diffuse.wrapS = .clamp
        m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        let weights = SCNMaterialProperty(contents:ArchitecturePhotos.map.landCover)
        weights.mipFilter = .linear
        m.setValue(weights,forKey:"landCover")
        m.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> landCover;
        #pragma body
        constexpr sampler atlas(filter::linear,mip_filter::linear,address::clamp_to_edge);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        float shadow = landCover.sample(atlas,(p-\(mapOrigin))/(-2.0*\(mapOrigin))).b;
        _surface.diffuse.rgb *= mix(float3(1.0),float3(0.47,0.60,0.42),shadow);
        """]
        return m
    }()

    private static let grassPhoto = ArchitecturePhotos.require("Games/HarborDistrict/Data/Coast/grass.jpg")
    private static func bindGrass(_ m: SCNMaterial) {
        let weights = SCNMaterialProperty(contents:ArchitecturePhotos.map.landCover)
        weights.mipFilter = .linear
        m.setValue(weights,forKey:"landCover")
        let blades = SCNMaterialProperty(contents:grassPhoto)
        blades.mipFilter = .linear
        m.setValue(blades,forKey:"grassMap")
    }

    private static let grassArguments = """
    texture2d<float> grassMap;
    texture2d<float> landCover;
    """
    private static let grassBody = """
    constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
    float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
    constexpr sampler atlas(filter::linear,mip_filter::linear,address::clamp_to_edge);
    float2 rotated = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);
    float3 broad = grassMap.sample(tiled,rotated/23.0).rgb;
    constexpr sampler lawnTile(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));
    float3 blade = grassMap.sample(lawnTile,p/4.0).rgb;
    float3 grass = mix(blade,broad,0.22)*float3(0.52,0.83,0.47);
    float3 cover = landCover.sample(atlas,(p-\(mapOrigin))/(-2.0*\(mapOrigin))).rgb;
    float3 shade = mix(float3(1.0),float3(0.47,0.60,0.42),cover.b);
    """

    private static let inlandEarth: SCNMaterial = {
        let m = material(0xFFFFFF)
        m.name = "Coast:land-cover"
        bindGrass(m)
        m.setValue(ArchitecturePhotos.cast.diffuse,forKey:"hardscape")
        m.setValue(photo("sand").diffuse,forKey:"soil")
        m.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> soil;
        texture2d<float> hardscape;
        \(grassArguments)
        #pragma body
        \(grassBody)
        float3 sand = soil.sample(tiled,p/8.0).rgb*float3(1.22,1.10,0.93);
        float3 stone = hardscape.sample(tiled,p/6.0).rgb;
        float3 concrete = stone*0.68+float3(0.13,0.14,0.15);
        float3 earth = mix(sand,stone,0.32)*float3(0.76,0.68,0.59);
        // Paving and bare earth are disjoint fractions of a filtered texel.
        // A boundary between them can have no grass at all.
        float3 land = grass*saturate(1.0-cover.r-cover.g)+earth*cover.g+concrete*cover.r;
        land *= shade;
        _surface.diffuse.rgb = land;
        """]
        return m
    }()
}
