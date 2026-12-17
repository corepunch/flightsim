import SceneKit

/// One continuous displacement field keeps trim, glass and panel seams
/// together. Evaluate it from the factory shape only when the word changes.
struct VehicleDent {
    let damage: CarDamage
    let model: CarModel
    let crown: Float

    func point(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let front = p.z < 0, left = p.x < 0
        let width = model.halfSize.x
        let side = min(1,abs(p.x)/width)
        let middle = damage[front ? .nose : .tail]
        let corner = front ? damage[left ? .leftFront : .rightFront] : damage[left ? .leftRear : .rightRear]
        let across = clamp(0.5 + 0.5*p.x/width,0,1)
        let a = damage[front ? .leftFront : .leftRear]
        let b = damage[front ? .rightFront : .rightRear]
        let wing = Float(a)*(1-across) + Float(b)*across
        let crush = max(Float(middle)*(1-0.25*side),wing)/7
        // Shorten the overhang and lift a crease behind the bumper.
        let depth = model.halfSize.y-abs(p.z)
        let t = clamp(1-depth/1.35,0,1)
        let deck = clamp((p.y-model.lift-0.43)*2.5,0,1)
        let fold = max(0,1-abs(depth-0.56)/0.55)
        let lift = crush*(0.29*fold*deck-0.13*t)
        let shorten = crush*t*t*(front ? 0.46 : -0.39)

        let pillar = CarDamage.pillar(model)
        let door = damage[left ? .frontLeftDoor : .frontRightDoor]
        let rear = damage[left ? .rearLeftDoor : .rearRightDoor]
        let leading = (model.hinge.y+pillar)*0.5
        func dent(_ z: Float, _ level: Int) -> Float {
            let d = (p.z-z)/0.98
            return Float(level)*max(0,1-d*d)/7
        }
        let belt = max(0,1-abs(p.y-model.lift-0.76)*1.15)
        let push = max(dent(leading,door),dent(pillar+0.54,rear))
        let inset = side*side*belt*(0.32*push+0.18*t*Float(corner)/7)
        let header = clamp(1-(crown-p.y)/0.42,0,1)
        let collapse = 0.075*Float(damage.roof)*header*(1-0.44*side)
        return p + SIMD3(left ? inset : -inset,lift-collapse,shorten)
    }

    struct Skin {
        let positions, normals: [Float]

        func bent(_ source: SCNGeometry, by dent: VehicleDent) -> SCNGeometry {
            var points = [SCNVector3](), directions = [SCNVector3]()
            points.reserveCapacity(positions.count/3)
            directions.reserveCapacity(positions.count/3)
            for i in stride(from:0,to:positions.count,by:3) {
                let p = SIMD3(positions[i],positions[i+1],positions[i+2])
                let n = SIMD3(normals[i],normals[i+1],normals[i+2])
                let q = dent.point(p)
                points.append(SCNVector3(q))
                // Transform the authored smooth normal by the cofactor
                // of the local deformation, including the hood fold.
                let x = dent.point(p+[0.005,0,0])-q
                let y = dent.point(p+[0,0.005,0])-q
                let z = dent.point(p+[0,0,0.005])-q
                let normal = cross(y,z)*n.x + cross(z,x)*n.y + cross(x,y)*n.z
                directions.append(SCNVector3(simd_length_squared(normal)>1e-16 ? simd_normalize(normal) : n))
            }
            var sources = source.sources.filter { $0.semantic != .vertex && $0.semantic != .normal }
            sources += [SCNGeometrySource(vertices:points),SCNGeometrySource(normals:directions)]
            let geometry = SCNGeometry(sources:sources,elements:source.elements)
            geometry.name = source.name
            return geometry
        }
    }
}

extension VehicleArt.Panel {
    func level(_ damage: CarDamage) -> Int {
        switch self {
        case .hood: return damage.hood
        case .frontLeft: return damage[.frontLeftDoor]
        case .frontRight: return damage[.frontRightDoor]
        case .rearLeft: return damage[.rearLeftDoor]
        case .rearRight: return damage[.rearRightDoor]
        }
    }
}

/// Detached bodywork is a short-lived visual effect in the road frame at
/// impact. Advance it on simulated time so pausing also freezes the debris.
final class PanelDebris {
    private struct Piece {
        let node: SCNNode
        let origin, velocity: SIMD3<Float>
        let road: simd_quatf
        let hood: Bool
        let side: Float
        let flight: Float
        var age: Float = 0

        mutating func advance(_ dt: Float) -> Bool {
            age += dt
            if age >= 4 {
                node.removeFromParentNode()
                return false
            }
            let t = min(age,flight)
            let slide = min(0.5,age-t)
            var shift = velocity*(t+slide*(1-slide))
            shift.y = velocity.y*t-4.905*t*t
            node.simdPosition = origin+road.act(shift)
            let angle = t/flight * (hood ? 2*Float.pi : side*Float.pi/2)
            node.simdOrientation = road * simd_quatf(angle:angle,axis:hood ? [1,0,0] : [0,0,1])
            node.opacity = CGFloat(min(1,(4-age)*2))
            return true
        }
    }

    private var pieces = [Piece]()

    func launch(_ panel: VehicleArt.Panel, node: SCNNode, car: Car, chassis: SCNNode, parent: SCNNode) {
        let hood = panel == .hood
        let side: Float = panel == .frontLeft || panel == .rearLeft ? -1 : 1
        let origin = chassis.simdConvertPosition(node.simdPosition,to:parent)
        let road = chassis.simdOrientation
        let height = max(0,road.inverse.act(origin-chassis.simdPosition).y-0.12)
        let up: Float = hood ? 4.6 : 2.8
        let flight = (up+sqrt(up*up+19.62*height))/9.81
        // A stopped car still needs enough lateral travel for the hood
        // to clear the roof on its way down.
        let drift: Float = car.damage[.leftFront] > car.damage[.rightFront] ? -2.4 : 2.4
        let velocity = SIMD3<Float>(hood ? drift : side*3.4,up,-car.speed*0.65+(hood ? 3 : 0))
        parent.addChildNode(node)
        var piece = Piece(node:node,origin:origin,velocity:velocity,road:road,hood:hood,side:side,flight:flight)
        _ = piece.advance(0)
        pieces.append(piece)
    }

    func update(dt: Float) {
        for i in pieces.indices.reversed() where !pieces[i].advance(dt) { pieces.remove(at:i) }
    }
}

// MARK: - Impact marks

extension VehicleDent {
    /// Glass has no paint UVs. Fit each screen to its own undeformed bounds.
    /// The second interval identifies the rear pane within the same draw call.
    static func glassCoordinates(_ points: [SCNVector3], _ normals: [SCNVector3]) -> SCNGeometrySource {
        var uv = Array(repeating:CGPoint(x:-1,y:-1),count:points.count)
        for rear in [false,true] {
            let pane = normals.indices.filter { abs(normals[$0].x)<0.6 && (normals[$0].z>0) == rear }
            guard let first = pane.first else { continue }
            var low = SIMD3<Float>(points[first]), high = low
            for i in pane {
                let p = SIMD3<Float>(points[i])
                low = simd_min(low,p)
                high = simd_max(high,p)
            }
            let size = simd_max(high-low,SIMD3<Float>(repeating:0.001))
            for i in pane {
                let t = (SIMD3<Float>(points[i])-low)/size
                uv[i] = CGPoint(x:CGFloat(t.x)+(rear ? 2 : 0),y:CGFloat(1-t.y))
            }
        }
        return SCNGeometrySource(textureCoordinates:uv)
    }

    /// Keep library finishes immutable. The fragment pass follows paint,
    /// livery, weathering and reflections, including on separated panels.
    func materials(for source: SCNGeometry, mask: SCNMaterialProperty) -> [SCNMaterial] {
        let glass = source.name == "Vehicle:window"
        switch source.name {
        case "Vehicle:window","Vehicle:body","Vehicle:fascia","Vehicle:tail": break
        default: return source.materials
        }
        let front = SIMD4<Float>(Float(damage[.leftFront]),Float(damage[.nose]),Float(damage[.rightFront]),Float(damage.roof))
        let rear = SIMD4<Float>(Float(damage[.leftRear]),Float(damage[.tail]),Float(damage[.rightRear]),Float(damage.roof))
        return source.materials.map { base in
            let material = base.copy() as! SCNMaterial
            func bind(_ v: SIMD4<Float>, _ name: String) {
                material.setValue(NSValue(scnVector4:SCNVector4(v)),forKey:name)
            }
            material.setValue(mask,forKey:"impactMask")
            bind(front,"frontHit")
            bind(rear,"rearHit")
            var parameters = """
            #pragma arguments
            texture2d<float> impactMask;
            float4 frontHit;
            float4 rearHit;

            """
            if !glass {
                bind([Float(damage[.frontLeftDoor]),Float(damage[.rearLeftDoor]),
                      Float(damage[.frontRightDoor]),Float(damage[.rearRightDoor])],"doorHit")
                bind([model.halfSize.x,model.halfSize.y,CarDamage.pillar(model),crown],"shellSize")
                parameters += "float4 doorHit;\nfloat4 shellSize;\n"
            }
            let finish = material.shaderModifiers?[.fragment] ?? "#pragma body"
            material.shaderModifiers?[.fragment] = parameters + finish + "\n" + (glass ? Self.cracks : Self.scrapes)
            return material
        }
    }

    private static let cracks = """
    float2 pane = _surface.diffuseTexcoord;
    if (pane.x >= 0.0) {
        bool back = pane.x > 1.5;
        pane.x -= back ? 2.0 : 0.0;
        float4 load = back ? rearHit : frontHit;
        float corner = mix(load.x,load.z,smoothstep(0.39,0.61,pane.x));
        float stress = max(max(corner,load.y),2.0*load.w);
        constexpr sampler laminated(filter::linear,mip_filter::linear,address::clamp_to_edge);
        float fissure = impactMask.sample(laminated,pane).r;
        float coverage = smoothstep(2.0,5.0,stress)*saturate(fissure*2.15);
        _output.color.rgb = mix(_output.color.rgb,float3(0.77,0.86,0.89),coverage);
        _output.color.a = mix(_output.color.a,1.0,coverage);
    }
    """

    private static let scrapes = """
    float3 pos = (scn_node.inverseModelViewTransform * float4(_surface.position,1.0)).xyz;
    float4 load = pos.z < 0.0 ? frontHit : rearHit;
    float lateral = pos.x / shellSize.x;
    float corner = mix(load.x,load.z,smoothstep(-0.65,0.65,lateral));
    float depth = shellSize.y-abs(pos.z);
    float endHit = max(corner,load.y*(1.0-0.36*abs(lateral)))*(1.0-smoothstep(0.67,1.56,depth));
    float2 door = pos.x < 0.0 ? doorHit.xy : doorHit.zw;
    float2 sideHit = door*(1.0-smoothstep(0.18,0.85,abs(pos.z-shellSize.z+float2(0.54,-0.54))));
    float sideLoad = max(sideHit.x,sideHit.y)*smoothstep(0.41,0.76,abs(lateral));
    float roofLoad = load.w*2.0*smoothstep(shellSize.w-0.42,shellSize.w-0.19,pos.y);
    float damage = max(max(endHit,sideLoad),roofLoad)/7.0;
    // Keep chips attached to the original paint through every stage of a
    // dent. Offset the sample on the second half of the mirrored paint UVs.
    float2 markUV = _surface.diffuseTexcoord*float2(2.45,3.3);
    if (pos.x > 0.0) { markUV.y = 0.57-markUV.y; }
    constexpr sampler enamel(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(4));
    float2 marks = impactMask.sample(enamel,markUV).gb;
    float rub = smoothstep(0.028,0.54,marks.x*damage);
    float metal = smoothstep(0.06,0.54,marks.y*damage);
    _output.color.rgb *= 1.0-0.80*rub;
    _output.color.rgb = mix(_output.color.rgb,float3(0.46,0.49,0.51),metal);
    """
}
