import SceneKit
import simd

/// The ocean follows the eye. Waves and the depth lookup stay fixed in world space.
final class CoastRenderer {
    static let sky = ArchitecturePhotos.require("Games/HarborDistrict/Data/Coast/sky.jpg")
    let root = SCNNode()
    private let ocean = SCNNode()
    private let water = material(0xFFFFFF,flat:true)

    init() {
        let surface = SCNPlane(width:3600,height:3600)
        water.setValue(SCNMaterialProperty(contents:Self.sky),forKey:"skyMap")
        water.setValue(SCNMaterialProperty(contents:Self.bathymetry()),forKey:"depthMap")
        water.shaderModifiers = [.surface:Self.waves]
        surface.firstMaterial = water
        ocean.geometry = surface
        ocean.simdEulerAngles.x = -.pi/2
        ocean.castsShadow = false
        root.addChildNode(ocean)
        root.addChildNode(Self.sand())
        let canvas = Self.photo("canvas")
        canvas.isDoubleSided = true
        let marine = canvas.copy() as! SCNMaterial
        marine.shaderModifiers = [.surface:"""
        #pragma body
        _surface.diffuse.rgb = _surface.diffuse.bgr * float3(0.75,1.3,1.15);
        """]
        func model(_ near: SCNGeometry, _ far: SCNGeometry) -> SCNGeometry {
            near.levelsOfDetail = [SCNLevelOfDetail(geometry:far,worldSpaceDistance:22)]
            return near
        }
        let parasol = StreetPropRenderer.Mesh(path:"Games/HarborDistrict/Data/Coast/parasol",
                                            finishes:[ArchitecturePhotos.steel,canvas])
        // Recolour both tiers without duplicating buffers or modifying the red canvas.
        func blue(_ g: SCNGeometry) -> SCNGeometry {
            let copy = SCNGeometry(sources:g.sources,elements:g.elements)
            copy.materials = [ArchitecturePhotos.steel,marine]
            return copy
        }
        let shades = [model(parasol.near,parasol.far!),model(blue(parasol.near),blue(parasol.far!))]
        let models = Dictionary(uniqueKeysWithValues: Coast.Furnishing.Kind.allCases.map { kind in
            let mesh = StreetPropRenderer.Mesh(kind.rawValue)
            return (kind,model(mesh.near,mesh.far!))
        })
        for prop in Coast.furnishings {
            let node = SCNNode(geometry:models[prop.kind])
            node.name = "Beach:"+prop.kind.rawValue
            node.position = vec(prop.center,Coast.bed(prop.center)-0.012)
            let yaw = simd_quatf(angle:atan2(prop.front.x,prop.front.y),axis:[0,1,0])
            let up: SIMD3<Float> = prop.kind == .lifeRing ? [0,1,0] : Self.slope(at:prop.center)
            node.simdOrientation = simd_quatf(from:[0,1,0],to:up)*yaw
            root.addChildNode(node)
        }
        for (i,shade) in Coast.umbrellas.enumerated() {
            let p = shade.center
            let item = SCNNode(geometry:shades[(i+i/3)%2])
            item.name = "Beach parasol"
            item.position = vec(p,Coast.bed(p))
            item.simdEulerAngles.y = Float(i)*2.4
            root.addChildNode(item)
            guard shade.seats.isEmpty else { continue }
            let mat = SCNPlane(width:0.86,height:1.88)
            mat.firstMaterial = i.isMultiple(of:2) ? marine : canvas
            let towel = SCNNode(geometry:mat)
            let center = p + forward(Float(i)*2.4)*1.13
            towel.position = vec(center,Coast.bed(center)+0.018)
            let up = Self.slope(at:center)
            towel.simdOrientation = simd_quatf(angle:Float(i)*2.4,axis:up)*simd_quatf(from:[0,0,1],to:up)
            towel.castsShadow = false
            root.addChildNode(towel)
        }
    }

    private static func slope(at p: Vec) -> SIMD3<Float> {
        let dx = Coast.bed(p-[0.5,0])-Coast.bed(p+[0.5,0])
        let dz = Coast.bed(p-[0,0.5])-Coast.bed(p+[0,0.5])
        return simd_normalize(SIMD3<Float>(dx,1,dz))
    }

    func setSwimmer(_ p: Vec?) {
        water.setValue(NSValue(scnVector3:vec(p ?? .zero,p == nil ? 0 : 1)),forKey:"swimmer")
    }

    func update(eye: SIMD3<Float>, time: Float) {
        ocean.simdPosition = [eye.x,Coast.seaLevel,eye.z]
        water.setValue(NSNumber(value:time),forKey:"waveTime")
    }

    // One metre per sample, linear values for the first two metres of water.
    private static func bathymetry() -> CGImage {
        var samples = [UInt8]()
        samples.reserveCapacity(512*512)
        for z in -256..<256 {
            for x in -256..<256 {
                let p = Vec(Float(x),Float(z))+0.5
                samples.append(UInt8(min(1,Coast.depth(p)/2)*255))
            }
        }
        let source = CGDataProvider(data:Data(samples) as CFData)!
        return CGImage(width:512,height:512,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:512,
                       space:CGColorSpace(name:CGColorSpace.linearGray)!,bitmapInfo:[],provider:source,
                       decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
    }

    private static let waves = """
    #pragma arguments
    texture2d<float> skyMap;
    texture2d<float> depthMap;
    float waveTime;
    float3 swimmer;
    #pragma body
    constexpr sampler env(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
    constexpr sampler coast(filter::linear, address::clamp_to_edge);
    float4x4 eye = scn_frame.inverseViewTransform;
    float3 pos = (eye * float4(_surface.position,1.0)).xyz;
    float2 p = pos.xz;
    float3 v = normalize(eye[3].xyz-pos);
    float d = depthMap.sample(coast, p/512.0+0.5).r;
    float t = waveTime;
    float dist = length(pos-eye[3].xyz);
    float detail = 1.0-smoothstep(8.0,45.0,dist);
    float swell = sin(dot(p,float2(0.27,0.71))+t*0.8)+cos(dot(p,float2(0.66,-0.41))-t*0.6);
    float a = sin(dot(p,float2(1.7,3.8))+t*1.9+swell*1.45);
    float b = cos(dot(p,float2(-3.1,2.4))-t*1.6+a*0.77-swell);
    float2 ripple = sin(p*float2(12.5,17.4)+p.yx*6.8+float2(a,b)*2.1-t*3.1);
    float2 slope = float2(a*0.065-b*0.047,b*0.08+a*0.054)+ripple*0.055*detail;
    slope *= 1.0-smoothstep(26.0,104.0,dist);
    slope += float2(0.014,0.023)*swell*(1.0-smoothstep(66.0,175.0,dist));
    float2 offset = p-swimmer.xz;
    float radius = length(offset);
    float ring = sin(17.0*radius-8.8*t+0.65*a);
    float wake = swimmer.y*(1.0-smoothstep(0.25,1.52,radius));
    slope += offset/max(radius,0.01)*ring*wake*0.19;
    float3 r = reflect(-v,normalize(float3(slope.x,1.0,slope.y)));
    float2 uv = float2(atan2(-r.z,-r.x)*0.159155+0.5, acos(saturate(r.y))*0.31831);
    float3 sky = skyMap.sample(env,uv).rgb;
    float3 sea = mix(float3(0.13,0.65,0.57),float3(0.013,0.22,0.30),smoothstep(0.0,1.0,d));
    sea *= 1.0 + (0.09*a + 0.05*b)*detail;
    float3 reflected = mix(sea,sky,0.11+0.40*pow(1.0-saturate(r.y),4.0));
    float foam = 1.0-smoothstep(0.012,0.066,abs(d-0.052-0.03*sin(t*1.6+a)-0.02*b));
    foam = max(foam,wake*smoothstep(0.79,1.0,ring)*0.34);
    float shine = pow(saturate(dot(r,float3(-0.56,0.74,-0.37))),360.0);
    _surface.diffuse.rgb = mix(reflected,float3(0.93,0.98,1.0),foam*(0.6+0.3*ripple.x))+shine;
    """

    private static func photo(_ name: String) -> SCNMaterial {
        let m = material(0xFFFFFF)
        m.diffuse.contents = ArchitecturePhotos.require("Games/HarborDistrict/Data/Coast/\(name).jpg")
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        return m
    }

    private static func sand() -> SCNNode {
        var vertices = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint]()
        var indices = [UInt32]()
        // Separate strips share the same samples at the city corners.
        func strip(_ x: Int,_ z: Int,_ width: Int,_ height: Int) {
            let row = UInt32(width/2+1)
            for j in stride(from:z,through:z+height,by:2) {
                for i in stride(from:x,through:x+width,by:2) {
                    let p = Vec(Float(i),Float(j))
                    vertices.append(vec(p,Coast.bed(p)))
                    let dx = Coast.bed(p-[1,0])-Coast.bed(p+[1,0])
                    let dz = Coast.bed(p-[0,1])-Coast.bed(p+[0,1])
                    normals.append(SCNVector3(simd_normalize(SIMD3<Float>(dx,2,dz))))
                    uv.append(CGPoint(x:i,y:j))
                    if j == z || i == x { continue }
                    let n = UInt32(vertices.count)-1
                    indices += [n-row-1,n-1,n,n-row-1,n,n-row]
                }
            }
        }
        let edge = Int(CityLayout.limit)
        for offset in [-edge-36,edge] {
            strip(-edge-36,offset,2*edge+72,36)
            strip(offset,-edge,36,2*edge)
        }
        let mesh = SCNGeometry(sources:[.init(vertices:vertices),.init(normals:normals),.init(textureCoordinates:uv)],
                               elements:[SCNGeometryElement(indices:indices,primitiveType:.triangles)])
        let sand = photo("sand")
        SurfaceTile.apply(to:sand)
        sand.shaderModifiers = [.surface:"""
        #pragma body
        float elevation = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).y;
        _surface.diffuse.rgb *= float3(1.22,1.10,0.93)*(0.57+0.43*smoothstep(\(Coast.seaLevel),-0.92,elevation));
        """]
        mesh.firstMaterial = sand
        return SCNNode(geometry:mesh)
    }
}
