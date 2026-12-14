import SceneKit
import simd

private typealias V3 = SIMD3<Float>

/// Continuous hull stations and batched fittings share the district's photo materials.
private struct Shipyard {
    private static let plate = ArchitecturePhotos.require("Games/HarborDistrict/Data/Waterfront/blue-metal.jpg")

    private static func enamel(_ tint: UInt32, hull: Bool = false) -> SCNMaterial {
        let surface = ArchitecturePhotos.steel.copy() as! SCNMaterial
        surface.lightingModel = .blinn
        surface.diffuse.contents = plate
        SurfaceTile.apply(to:surface)
        surface.multiply.contents = paint(tint)
        surface.specular.contents = paint(hull ? 0x7B898D : 0x4F5554)
        surface.shininess = hull ? 0.38 : 0.21
        surface.setValue(SCNMaterialProperty(contents:CoastRenderer.sky),forKey:"panorama")
        surface.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> panorama;
        #pragma body
        constexpr sampler sky(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float4x4 eye = scn_frame.inverseViewTransform;
        float3 v = normalize(_surface.view);
        float3 n = normalize(_surface.normal);
        float3 r = (eye*float4(reflect(-v,n),0.0)).xyz;
        float2 at = float2(atan2(-r.z,-r.x)*0.159155+0.5,acos(clamp(r.y,-1.0,1.0))*0.31831);
        float3 reflected = panorama.sample(sky,at,level(3.0)).rgb;
        float fresnel = pow(1.0-saturate(dot(n,v)),4.0);
        float stock = dot(_surface.diffuse.rgb,float3(0.25,0.55,0.20));
        float finish = clamp(0.50+stock*10.0,0.53,1.34);
        float wear = smoothstep(0.065,0.20,stock);
        float y = (eye*float4(_surface.position,1.0)).y - (\(Coast.seaLevel));
        float wet = 1.0-smoothstep(0.09,0.54,y+stock*2.7);
        _surface.diffuse.rgb = float3(finish*(1.0-0.35*wet));
        _surface.emission.rgb += reflected*(0.012+0.20*fresnel+0.055*wet)+wear*float3(0.20,0.17,0.13);
        """]
        return surface
    }

    private let white = enamel(0xFFF9E8), dark = enamel(0x173049), glass = enamel(0x316177)
    private let trim = enamel(0xF57532), teak = enamel(0xBC9367)
    private var mesh = CityScenery.PanelMesh(maxStep:.infinity) { _,n in 0.88+0.12*n.y }
    private mutating func block(_ p: V3,_ size: V3,_ m: SCNMaterial) {
        mesh.box(center:p,size:size,surfaces:Array(repeating:m,count:6))
    }

    // The seams follow the broad spans. Filter them out as the
    // courses approach pixel size, including at grazing angles.
    private static let deckJoints = """

    float course = (scn_node.inverseModelViewTransform * float4(_surface.position,1.0)).z * 4.0;
    float footprint = max(fwidth(course),0.0001);
    float edge = abs(fract(course+0.5)-0.5);
    float joint = saturate((0.018-edge)/footprint+0.5) * saturate(0.036/footprint);
    _surface.diffuse.rgb *= 1.0-0.60*joint;
    """

    func piers() -> SCNNode {
        let root = SCNNode()
        let deck = teak.copy() as! SCNMaterial
        deck.shaderModifiers?[.surface]?.append(Self.deckJoints)
        for (name,pier) in Marina.landings {
            let model = StreetPropRenderer.Mesh(path:"Games/HarborDistrict/Data/Waterfront/"+name,
                                                finishes:[deck,teak,white])
            model.near.levelsOfDetail = [SCNLevelOfDetail(geometry:model.far!,worldSpaceDistance:38)]
            let node = SCNNode(geometry:model.near)
            node.name = name
            node.position = vec(pier.center,Marina.level)
            root.addChildNode(node)
        }
        return root
    }

    private mutating func hull(_ half: Vec,_ height: Float,_ color: SCNMaterial) {
        // Bow flare, full midships section and a tapered transom.
        let stations: [(Float,Float)] = [(-1,0.012),(-0.95,0.32),(-0.84,0.68),(-0.66,0.93),
                                          (-0.46,1),(0.70,1),(0.92,0.94),(1,0.80)]
        let rings: [(Float,Float)] = [(-0.42,0.77),(0.075,0.88),(0.104,0.90),(0.78,1),
                                       (0.808,1),(0.935,1),(1,1)]
        func point(_ i: Int,_ j: Int,_ side: Float) -> V3 {
            let (z,width) = stations[i], (y,scale) = rings[j]
            return V3(half.x*width*scale*side,height*y,half.y*z*(0.89+0.11*scale))
        }
        let bands = [Self.enamel(0x9E3D30,hull:true),dark,color,Self.enamel(0xE2B358),color,white]
        for i in 1..<stations.count {
            for j in 1..<rings.count {
                for side: Float in [-1,1] {
                    mesh.facet(point(i-1,j-1,side),point(i,j-1,side),point(i,j,side),point(i-1,j,side),
                               outward:[side,0,0],material:bands[j-1])
                }
            }
            mesh.facet(point(i-1,6,-1),point(i,6,-1),point(i,6,1),point(i-1,6,1),outward:[0,1,0],material:teak)
        }
        for i in [0,stations.count-1] {
            for j in 1..<rings.count {
                mesh.facet(point(i,j-1,-1),point(i,j-1,1),point(i,j,1),point(i,j,-1),
                           outward:[0,0,i == 0 ? -1 : 1],material:bands[j-1])
            }
        }
    }

    mutating func launch(half: Vec, alternate: Bool) -> SCNNode {
        let stripe = Self.enamel(alternate ? 0x00766F : 0xD54E24,hull:true)
        hull(half,0.74,stripe)
        for side: Float in [-1,1] {
            block([side*1.52,0.93,0.72],[0.17,0.45,5.82],white)
            block([side*1.52,1.18,0.72],[0.19,0.07,5.86],stripe)
            block([side*1.29,1.12,-1.62],[0.07,0.64,1.4],glass)
            block([side*0.64,0.62,4.34],[0.66,1.22,0.54],dark)
            block([side*0.64,0.96,4.34],[0.69,0.12,0.56],stripe)
        }
        block([0,1.02,-1.85],[2.67,0.6,0.72],white)
        mesh.facet([-1.32,1.3,-2.16],[1.32,1.3,-2.16],[1.25,1.79,-1.84],[-1.25,1.79,-1.84],
                   outward:[0,0,-1],material:glass)
        block([0,1.79,-1.84],[2.54,0.06,0.07],dark)
        block([0,1.24,-1.46],[1.98,0.16,0.19],dark)
        block([0.42,1.58,-1.48],[0.61,0.58,0.23],glass)
        block([0,0.96,2.52],[2.88,0.48,0.74],white)
        block([0,1.32,2.86],[2.88,0.65,0.16],stripe)
        block([0,0.95,3.98],[2.72,0.45,0.17],white)
        return mesh.node()
    }

    mutating func liner(half: Vec, color: UInt32, name: String) -> SCNNode {
        let livery = Self.enamel(color,hull:true)
        hull(half,4.8,livery)
        for floor in 0..<3 {
            let y = 4.8+Float(floor)*3.25
            let width = 13-Float(floor), length = 61-Float(floor)*6
            block([0,y+1.6,2],[width,3.2,length],white)
            block([0,y+3.16,2],[width+2.7,0.24,length+4],white)
            for sign: Float in [-1,1] {
                block([sign*(width/2+0.04),y+1.79,2],[0.12,1.42,length-1],glass)
                block([0,y+1.79,2+sign*length/2],[width-0.42,1.42,0.13],glass)
                for i in -3...3 {
                    block([Float(i)*1.44,y+1.79,2+sign*length/2],[0.12,1.47,0.17],white)
                }
                for i in -10...10 {
                    let z = 2+Float(i)*length/21
                    block([sign*(width/2+0.1),y+1.79,z],[0.14,1.54,0.22],white)
                    if i.isMultiple(of:2) {
                        block([sign*(width/2+1.12),y+1.6,z],[0.16,3.2,0.16],white)
                    }
                }
                let x = sign*(width/2+1.18)
                for h: Float in [0.48,1] { block([x,y+h,2],[0.08,0.09,length+2],white) }
            }
        }
        for side: Float in [-1,1] {
            for j in -9...10 {
                block([8.49*side,3.26,Float(j)*2.1],[0.14,0.74,1.13],glass)
            }
            for z: Float in [-14,-4,6,16] {
                block([side*7.58,9.12,z],[1.7,1.1,6.6],trim)
                block([side*7.58,9.78,z],[1.48,0.36,5.71],white)
            }
            block([side*3.1,15.92,10],[3.3,4.4,6.3],trim)
            block([side*3.1,16.96,10],[3.38,0.38,6.36],white)
            block([side*3.1,16.47,10],[3.38,0.51,6.36],livery)
            block([side*3.1,18.3,10],[3.45,0.86,6.45],dark)
        }
        block([0,15.35,-16],[13.9,1.76,6.2],white)
        block([0,16.98,-16],[14.12,1.57,6.4],glass)
        block([0,17.92,-16],[14.7,0.41,6.85],white)
        for x in -4...4 { block([Float(x)*1.47,16.98,-19.24],[0.14,1.6,0.12],white) }
        block([0,20.56,-15],[0.34,5.5,0.36],white)
        block([0,22,-15],[4.4,0.26,0.56],dark)
        block([0,15.09,-22.4],[2.3,1.1,0.66],white)
        block([0,15.64,-22.18],[1.95,0.17,0.38],glass)
        for side: Float in [-1,1] {
            for z in stride(from:Float(-21),through:27,by:3) {
                block([side*6.5,15.12,z],[0.075,1.12,0.075],white)
            }
            for h: Float in [14.98,15.67] {
                block([side*6.5,h,3],[0.09,0.10,48],white)
            }
        }
        // Aft observation deck and the outside rail on each terrace.
        for level in 0..<4 {
            let y = 4.8+Float(level)*3.25
            let z: Float = level == 0 ? 43 : 37-Float(level)*3
            let width = 12.6-Float(level)*0.46
            for i in -4...4 { block([Float(i)*width/8,y+0.52,z],[0.1,1.07,0.1],white) }
            block([0,y+1.05,z],[width,0.13,0.13],white)
        }
        let body = mesh.node()
        CityScenery.lettering(body,name,center:[0,2.4,half.y+0.035],width:10.4,height:1.04)
        for side: Float in [-1,1] {
            let sign = SCNNode()
            sign.simdPosition = [side*(half.x*0.955+0.03),2.18,-10]
            sign.simdEulerAngles.y = side*Float.pi/2
            sign.simdEulerAngles.x = -0.245
            CityScenery.lettering(sign,name,center:.zero,width:8.6,height:0.76)
            body.addChildNode(sign)
        }
        return body
    }
}

private extension CityScenery.PanelMesh {
    mutating func facet(_ a: V3,_ b: V3,_ c: V3,_ d: V3,outward: V3,material: SCNMaterial) {
        let key = ObjectIdentifier(material)
        if slots[key] == nil {
            slots[key] = materials.count
            materials.append(material)
            triangles.append([])
        }
        var normal = simd_normalize(simd_cross(b-a,d-a))
        let reverse = simd_dot(normal,outward)<0
        if reverse { normal = -normal }
        let i = UInt32(points.count)
        for p in [a,b,c,d] {
            points.append(SCNVector3(p))
            normals.append(SCNVector3(normal))
            let u = outward.z != 0 ? p.x : p.z
            let v = outward.y != 0 ? p.x : -p.y
            uv.append(CGPoint(x:CGFloat(u),y:CGFloat(v)))
            colors.append(0.96)
        }
        triangles[slots[key]!] += reverse ? [i,i+2,i+1,i,i+3,i+2] : [i,i+1,i+2,i,i+2,i+3]
    }
}

/// Only nearby decks need independently animated people. Pool the cast as
/// boats pass the camera instead of loading a new skeleton at every crossing.
final class FleetRenderer {
    let root = SCNNode()
    private struct Model {
        let waterline, body, wake: SCNNode
    }
    private var models = [Model]()
    private var cast = [Appearance:[HarborPedestrian]]()
    private var used = [Appearance:Int]()

    init(_ fleet: Fleet) {
        let yard = Shipyard()
        root.addChildNode(yard.piers())
        let launches = [false,true].map { alt -> SCNNode in
            var yard = Shipyard()
            return yard.launch(half:Vessel.Kind.launch.half,alternate:alt)
        }
        let liveries: [(UInt32,String)] = [(0x193E61,"NORTH STAR"),(0x12675F,"SEA GLASS"),(0x822D32,"RED SAND")]
        let liners = liveries.map { color,name -> SCNNode in
            var ship = Shipyard()
            return ship.liner(half:Vessel.Kind.liner.half,color:color,name:name)
        }
        for (i,boat) in fleet.vessels.enumerated() {
            let mount = SCNNode()
            let body = (boat.large ? liners[(i+2)%liners.count] : launches[i%2]).clone()
            let wake = Self.foam(boat)
            mount.addChildNode(body)
            mount.addChildNode(wake)
            root.addChildNode(mount)
            models.append(Model(waterline:mount,body:body,wake:wake))
        }
    }

    private static func foam(_ boat: Vessel) -> SCNNode {
        let length: Float = boat.large ? 52 : 16
        var points = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint](), faces = [UInt16]()
        for side: Float in [-1,1] {
            for j in 0...24 {
                let t = Float(j)/24
                let center = boat.half.x*(0.66+t*1.6+0.04*sin(42*t))
                let width = boat.half.x*(0.23+0.15*sin(t*4)+0.045*cos(t*29))*(1-t)
                for edge: Float in [-1,1] {
                    points.append(SCNVector3(V3(side*(center+edge*width),0.035,boat.half.y*0.92+length*t)))
                    normals.append(SCNVector3(0,1,0))
                    uv.append(CGPoint(x:CGFloat((edge+1)/2),y:CGFloat(t)))
                }
                if j > 0 {
                    let n = UInt16(points.count)-1
                    faces += [n-3,n-1,n,n-3,n,n-2]
                }
            }
        }
        let foam = SCNGeometry(sources:[.init(vertices:points),.init(normals:normals),.init(textureCoordinates:uv)],
                               elements:[SCNGeometryElement(indices:faces,primitiveType:.triangles)])
        let m = material(0xFFFFFF,flat:true)
        m.diffuse.contents = CoastRenderer.sky
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        m.blendMode = .alpha
        m.transparencyMode = .aOne
        m.shaderModifiers = [.fragment:"""
        #pragma transparent
        #pragma body
        float2 uv = _surface.diffuseTexcoord;
        float crest = sin(95.0*uv.y+3.0*uv.x-5.0*scn_frame.time);
        float edge = 1.0-smoothstep(0.10,0.5,abs(uv.x-0.5+0.11*crest));
        float alpha = edge*(0.65+0.27*crest)*(1.0-uv.y);
        if (alpha < 0.055) { discard_fragment(); }
        _output.color = float4(mix(_output.color.rgb,float3(0.78,0.95,1.0),0.78)*alpha,alpha);
        """]
        foam.firstMaterial = m
        let node = SCNNode(geometry:foam)
        node.castsShadow = false
        return node
    }

    private func aboard(_ appearance: Appearance,_ deck: SCNNode,_ p: V3,_ yaw: Float,seated: Bool = false,helm: Float? = nil) {
        let index = used[appearance,default:0]
        if index == cast[appearance,default:[]].count {
            guard let actor = HarborPeople.bundled.make(appearance) else { return }
            cast[appearance,default:[]].append(actor)
        }
        let actor = cast[appearance]![index]
        used[appearance] = index+1
        if actor.node.parent !== deck {
            actor.node.removeFromParentNode()
            deck.addChildNode(actor.node)
        }
        actor.node.simdPosition = p
        actor.node.simdEulerAngles.y = .pi-yaw
        actor.setVisible(true)
        actor.apply(gait:.idle,speed:0,sitting:seated,helm:helm)
    }

    func update(_ world: World, eye: SIMD3<Float>) {
        used.removeAll(keepingCapacity:true)
        let guests: [Appearance] = [.woman,.street,.local,.woman,.local,.street]
        for (i,boat) in world.fleet.vessels.enumerated() {
            let model = models[i]
            let p = V3(boat.position.x,Coast.seaLevel,boat.position.y)
            model.waterline.simdPosition = p
            model.waterline.simdEulerAngles.y = -boat.yaw
            let phase = world.elapsed*(boat.large ? 0.7 : 1.7)+Float(i)
            let body = model.body
            body.simdPosition.y = sin(phase)*0.064
            body.simdEulerAngles.z = (boat.large ? 0.007 : 0.035)*cos(phase)-boat.helm*boat.speed*0.004
            body.simdEulerAngles.x = boat.large ? 0.002*sin(phase) : 0.016*sin(phase)+boat.speed*0.002
            model.wake.isHidden = boat.speed < 0.7
            model.wake.opacity = CGFloat(min(1,abs(boat.speed)/6))
            let steering = world.captain == i
            guard steering || simd_distance(p,eye) < (boat.large ? 145 : 103) else { continue }
            if steering || !boat.anchored {
                aboard(steering ? .player : .local,body,boat.large ? [0,14.58,-21.45] : [0.42,0.74,-0.87],0,helm:boat.helm)
            }
            if boat.large {
                for j in 0..<12 {
                    let side: Float = j.isMultiple(of:2) ? 1 : -1
                    let z = Float(j/2)*4.65-10.4
                    aboard(guests[(j+i)%6],body,[side*7.04,4.8,z],side*1.35)
                    aboard(guests[(j+i+2)%6],body,[side*5.16,14.58,z+1.5],side*1.7)
                }
            } else {
                aboard(guests[i%6],body,[-0.74,0.74,-0.54],-0.31)
                for j in 0..<3 {
                    aboard(guests[(i+j+1)%6],body,[Float(j-1)*0.82,0.35,2.44],0,seated:true)
                }
            }
        }
        for (appearance,actors) in cast {
            for actor in actors.dropFirst(used[appearance,default:0]) where actor.node.parent != nil {
                actor.setVisible(false)
                actor.node.removeFromParentNode()
            }
        }
    }
}
