import SceneKit
import simd

/// One batch of glass per building. The horizontal texture coordinate
/// carries the exposure of the wall at each end of the opening.
struct WindowGlass {
    private var vertices = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint](),
        faces = [UInt32]()
    static let material: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.blendMode = .alpha
        m.transparencyMode = .aOne
        m.writesToDepthBuffer = false
        let images = ["px", "nx", "py", "ny", "pz", "nz"].map {
            ArchitecturePhotos.require("Games/HarborDistrict/Data/Interiors/\($0).png")
        }
        let map = SCNMaterialProperty(contents: images)
        map.mipFilter = .linear
        m.setValue(map, forKey: "streetMap")
        m.shaderModifiers = [
            .fragment: """
            #pragma arguments
            texturecube<float> streetMap;
            #pragma transparent
            #pragma body
            constexpr sampler env(filter::linear, mip_filter::linear);
            float3 v = normalize(_surface.view);
            float3 n = normalize(_surface.normal);
            float3 ray = (scn_frame.inverseViewTransform * float4(reflect(-v,n),0.0)).xyz;
            float3 city = streetMap.sample(env,float3(ray.x,ray.y,-ray.z),level(0.28)).rgb;
            float edge = 1.0-saturate(dot(v,n));
            float alpha = 0.115 + 0.68*edge*edge*edge;
            float3 reflected = city*float3(0.92,1.02,1.09)+float3(0.009,0.016,0.025);
            // Window mesh stores its local sky exposure in the first UV component.
            // Keep Fresnel opacity while replacing bright sky radiance with dark wall bounce.
            float exposure = saturate(_surface.diffuseTexcoord.x);
            float3 wall = float3(0.055,0.062,0.075)*exposure;
            float3 radiance = mix(wall,reflected,exposure*exposure);
            _output.color = float4(alpha*radiance,alpha);
            """
        ]
        return m
    }()

    mutating func add(_ bay: WindowBay) {
        let base = UInt32(vertices.count)
        for (sign, y) in [(Float(-1), bay.sill), (1, bay.sill), (1, bay.head), (-1, bay.head)] {
            vertices.append(SCNVector3(bay.point(bay.center + sign * bay.half, y)))
            normals.append(SCNVector3(bay.normal))
            uv.append(CGPoint(x: CGFloat(sign < 0 ? bay.exposure.x : bay.exposure.y), y: 0))
        }
        faces += [base, base + 1, base + 2, base, base + 2, base + 3]
    }

    func mount(_ group: SCNNode) {
        guard !faces.isEmpty else { return }
        let g = SCNGeometry(
            sources: [.init(vertices: vertices), .init(normals: normals), .init(textureCoordinates: uv)],
            elements: [SCNGeometryElement(indices: faces, primitiveType: .triangles)])
        g.firstMaterial = Self.material
        let node = SCNNode(geometry: g)
        node.castsShadow = false
        node.name = "Facade:glass"
        node.renderingOrder = 12
        group.addChildNode(node)
    }
}

/// Both facade sources feed this builder. Corner windows can share a room
/// across two elevations. Walk-in floors already have furniture and walls.
struct WindowRooms {
    private let seed: Int
    private let kind: LotKind
    private let arc: HarborCornerArc?
    private var glass = WindowGlass()
    private var bays = [BuildingPlan.Room]()
    private static let homes = [
        16, 9, 20, 22, 12, 26, 8, 23, 1, 29, 4, 27, 19, 21, 24, 17, 28, 0, 5, 30, 18, 13, 31, 25,
    ]
    private static let work = [2, 3, 6, 7, 10, 11, 14, 15]
    init(lot: Lot) {
        seed = Int(lot.transform.seed)
        kind = lot.kind
        arc = lot.arc
    }
    mutating func add(_ bay: WindowBay, index: Int, walkIn: Bool = false) {
        glass.add(bay)
        if !walkIn { bays.append(.init(bay, index: index)) }
    }
    func mount(shared: SCNNode, near: SCNNode) {
        var boxes = RoomShells()
        var coverings = WindowCoverings()
        let plan = BuildingPlan.planRooms(bays,arc:arc)
        let footprints = arc.map { BuildingPlan.footprints(plan,arc:$0) }
        for (i,room) in plan.enumerated() {
            let bay = room.front
            let treatment = WindowTreatment(room, seed: seed, kind: kind)
            if treatment.coverage > 0 {
                coverings.add(bay, treatment)
                if let side = room.sideWindow { coverings.add(side, treatment) }
                if treatment.coverage == 1 { continue }
            }
            let options = !room.display && (kind == .terrace || kind == .apartment) ? Self.homes : Self.work
            let slot = options[(seed * 23 + bay.side * 7 + room.index) % options.count]
            boxes.add(room,slot:slot,footprint:footprints?[i])
        }
        glass.mount(shared)
        coverings.mount(shared)
        boxes.mount(shared)
        boxes.doors.mount(near)
    }
}

/// A room has inward-facing surfaces with UVs encoding a cell and face.
/// The surface shader projects the calibrated photograph onto those faces.
private struct RoomShells {
    typealias V = SIMD3<Float>
    var vertices = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint](), faces = [UInt32]()
    var colors = [Float]()
    var doors = InteriorDoors()
    static let atlas: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        let photo = ArchitecturePhotos.require("Games/HarborDistrict/Data/Interiors/rooms.jpg")
        let sheet = SCNMaterialProperty(contents: photo)
        sheet.mipFilter = .linear
        sheet.maxAnisotropy = 4
        m.setValue(sheet, forKey: "roomSheet")
        m.shaderModifiers = [
            .surface: """
            #pragma arguments
            texture2d<float> roomSheet;
            #pragma body
            constexpr sampler atlasSampler(filter::linear, mip_filter::linear,address::clamp_to_edge);
            constexpr float4 back[32]={float4(182,447,107,255),
            float4(182,447,108,248),
            float4(184,443,111,254),
            float4(182,445,114,257),
            float4(182,447,108,261),
            float4(182,447,106,261),
            float4(179,449,111,258),
            float4(175,451,111,257),
            float4(182,445,108,256),
            float4(180,451,105,267),
            float4(172,455,108,261),
            float4(166,462,105,258),
            float4(182,446,104,251),
            float4(179,448,106,257),
            float4(181,446,110,257),
            float4(180,446,110,257),
            float4(196,430,135,258),
            float4(192,433,133,259),
            float4(180,448,112,252),
            float4(180,448,112,249),
            float4(193,431,132,272),
            float4(189,437,131,274),
            float4(180,448,111,253),
            float4(180,448,111,253),
            float4(195,433,132,266),
            float4(192,435,131,264),
            float4(180,448,112,251),
            float4(180,448,112,251),
            float4(194,432,135,263),
            float4(194,433,134,258),
            float4(180,448,113,254),
            float4(180,448,111,246)};
            constexpr float4 front[32]={float4(26,604,43,584),
            float4(27,601,47,575),
            float4(13,620,52,565),
            float4(14,611,75,546),
            float4(23,604,42,588),
            float4(22,601,51,572),
            float4(8,619,73,551),
            float4(10,618,64,563),
            float4(26,601,66,550),
            float4(30,602,74,556),
            float4(10,619,75,542),
            float4(10,618,60,560),
            float4(29,598,61,572),
            float4(23,603,70,562),
            float4(10,617,81,545),
            float4(12,616,82,545),
            float4(12,616,47,571),
            float4(12,616,50,568),
            float4(11,616,70,559),
            float4(13,617,63,562),
            float4(12,616,51,573),
            float4(11,616,56,572),
            float4(10,616,60,558),
            float4(11,616,60,562),
            float4(10,616,49,571),
            float4(11,616,54,569),
            float4(10,616,68,561),
            float4(11,616,68,561),
            float4(10,616,61,565),
            float4(11,616,61,565),
            float4(11,616,69,559),
            float4(11,616,60,559)};
            float2 code = _surface.diffuseTexcoord;
            int slot = clamp(int(floor(code.x)),0,31);
            int face = int(floor(code.y));
            float2 param = saturate((fract(code)-0.125)/0.75);
            float u=param.x,v=param.y,z=1.0;
            if(face==1 || face==2){z=v;v=float(face-1);}
            if(face==3 || face==4){z=u;u=float(face-3);}
            float4 rear=back[slot]/float4(627,627,313.5,313.5);
            float4 edge=front[slot]/627.0;
            float2 nearUV=float2(mix(mix(edge.x,edge.y,u),mix(edge.z,edge.w,u),v),mix(0.013,0.987,v));
            float2 farUV=float2(mix(rear.x,rear.y,u),mix(rear.z,rear.w,v));
            float f=2.2*z/(1.0+1.2*z);
            float2 cell=(face==5)?float2(0.08+u*0.055,0.32+0.31*v):mix(nearUV,farUV,f);
            float2 coord=(float2(slot%4,slot/4)+cell)/float2(4,8);
            _surface.diffuse.rgb *= roomSheet.sample(atlasSampler,coord).rgb;
            """
        ]
        m.multiply.contents = paint(0xB7C0CF)
        return m
    }()
    mutating func add(_ room: BuildingPlan.Room, slot: Int, footprint: BuildingPlan.RoomFootprint?) {
        let bay = room.front
        let curved = footprint?.followsArc == true
        let corner = room.sideWindow != nil && !curved
        let first = corner && room.onLeft
        let last = corner && !first
        let center = bay.center
        let frontHalf = bay.half
        let sill = bay.sill
        let head = bay.head
        let minX = room.left
        let maxX = room.right
        let depth = room.depth
        let side = room.sideWindow ?? bay
        let floor = min(bay.floor, side.floor)
        let ceiling = max(bay.ceiling, side.ceiling)
        let sideCenter = bay.offset + (first ? -side.center : side.center)
        let holeA = max(0, (sideCenter - side.half) / depth)
        let holeB = min(1, (sideCenter + side.half) / depth)
        let light = (bay.light + side.light) / 2
        doors.light = light
        func point(_ p: V) -> V {
            guard let footprint else { return bay.point(p.x,p.y,depth*p.z) }
            let q = footprint.point((p.x-minX)/(maxX-minX),p.z)
            return [q.x,p.y,q.y]
        }
        func face(_ a: V, _ b: V, _ c: V, _ d: V, reverse: Bool = false, lining: Bool = false) {
            let base = UInt32(vertices.count)
            let n =
                simd_normalize(simd_cross(point(b) - point(a), point(c) - point(a)))
                * (reverse ? Float(-1) : 1)
            for p in [a, b, c, d] {
                colors.append(light)
                vertices.append(SCNVector3(point(p)))
                normals.append(SCNVector3(n))
                let s = (p.x - minX) / (maxX - minX)
                let v = (ceiling - p.y) / (ceiling - floor)
                var x = s
                var y = v
                var code: Float = 0
                if lining {
                    code = 5
                } else if a.y == b.y && a.y == c.y {
                    code = a.y == ceiling ? 1 : 2
                    y = p.z
                } else if a.x == b.x && a.x == c.x {
                    code = a.x == minX ? 3 : 4
                    x = p.z
                }
                uv.append(
                    CGPoint(x: CGFloat(Float(slot) + 0.125 + x * 0.75), y: CGFloat(code + 0.125 + y * 0.75)))
            }
            let order: [UInt32] = reverse ? [0, 2, 1, 0, 3, 2] : [0, 1, 2, 0, 2, 3]
            faces += order.map { base + $0 }
        }
        // Keep both exterior openings clear, including the perpendicular corner window.
        if (slot % 3 != 1 || slot == 17) && depth > 1.55 && ceiling - floor > 1.95 {
            let pair = !corner && (slot == 17 || slot == 8)
            let left = last || (!first && slot.isMultiple(of: 2))
            for atLeft in [true,false] where atLeft == left || pair {
                let x = atLeft ? minX : maxX
                let wall = point([x,floor,1])-point([x,floor,0])
                guard simd_length(wall) > 1.55 else { continue }
                let axis = simd_normalize(wall)*(atLeft ? Float(1) : -1)
                doors.add(base:point([x,floor,atLeft ? 0.55 : 0.63]),horizontal:axis,
                          inward:[-axis.z,0,axis.x],height:ceiling-floor)
            }
        }
        face([minX, floor, 1], [maxX, floor, 1], [maxX, ceiling, 1], [minX, ceiling, 1])
        var cuts: [Float] = [0, 1]
        if corner {
            cuts += [holeA, holeB]
            cuts.sort()
        }
        for (z, q) in zip(cuts, cuts.dropFirst()) where q - z > 0.00001 {
            let steps = (footprint?.front.count ?? 2)-1
            for j in 0..<steps {
                let l = minX+(maxX-minX)*Float(j)/Float(steps)
                let r = j+1 == steps ? maxX : minX+(maxX-minX)*Float(j+1)/Float(steps)
                for y in [floor, ceiling] {
                    face([l,y,z],[r,y,z],[r,y,q],[l,y,q],reverse:y == ceiling)
                }
            }
            for x in [minX, maxX] {
                let opening = ((x == minX && first) || (x == maxX && last)) && z >= holeA && q <= holeB
                let runs = opening ? [(floor, side.sill), (side.head, ceiling)] : [(floor, ceiling)]
                for (l, h) in runs {
                    face([x, l, z], [x, l, q], [x, h, q], [x, h, z], reverse: x == maxX)
                }
            }
        }
        if corner {
            // Complete the interior face of the front around its own opening.
            let left = center - frontHalf
            let right = center + frontHalf
            for (l, r, b, t) in [
                (minX, maxX, floor, sill), (minX, maxX, head, ceiling), (minX, left, sill, head),
                (right, maxX, sill, head),
            ] where r - l > 0.00001 && t - b > 0.00001 {
                face([l, b, 0], [r, b, 0], [r, t, 0], [l, t, 0], reverse: true, lining: true)
            }
        }
    }
    func mount(_ group: SCNNode) {
        guard !vertices.isEmpty else { return }
        let g = SCNGeometry(
            sources: [
                .init(vertices: vertices), .init(normals: normals), .init(textureCoordinates: uv),
                HarborVertexAO.source(colors),
            ], elements: [SCNGeometryElement(indices: faces, primitiveType: .triangles)])
        g.firstMaterial = Self.atlas
        let node = SCNNode(geometry: g)
        node.castsShadow = false
        node.name = "Facade:rooms"
        group.addChildNode(node)
    }
}

// One batch of closed doors per near building, using the existing panel photograph.
private struct InteriorDoors {
    var light: Float = 1
    var colors = [Float]()
    typealias V = SIMD3<Float>
    var vertices = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint](), faces = [UInt32]()
    static let wood: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.isDoubleSided = true
        let panel = SCNMaterialProperty(
            contents: ArchitecturePhotos.require(
                "Games/HarborDistrict/Data/Facades/mercer-door.jpg"))
        panel.mipFilter = .linear
        panel.maxAnisotropy = 8
        m.shaderModifiers = [
            .surface: """
            #pragma arguments
            texture2d<float> woodPhoto;
            #pragma body
            constexpr sampler photo(filter::linear, mip_filter::linear);
            float2 at=_surface.diffuseTexcoord;
            int finish=int(floor(at.x));
            float3 grain=woodPhoto.sample(photo,fract(at)).rgb;
            float3 c=grain*float3(1.48,1.30,1.06);
            if(finish==1) c=grain*float3(2.40,2.18,1.92);
            if(finish==2) c=grain*0.26;
            if(finish==3) c=grain*0.62+float3(0.52,0.31,0.12);
            if(finish==4) c=grain*0.22+float3(0.17,0.09,0.033);
            _surface.diffuse.rgb *= c;
            """
        ]
        m.setValue(panel, forKey: "woodPhoto")
        return m
    }()
    mutating func add(base: V, horizontal: V, inward: V, height: Float) {
        let up = V(0, 1, 0)
        let h = min(2.04, height - 0.09)
        let half: Float = 0.405
        let trim: Float = 0.064
        let front: Float = 0.047
        func quad(_ a: V, _ b: V, _ c: V, _ d: V, _ style: Int, _ panel: Bool = false) {
            let k = UInt32(vertices.count)
            let n = simd_normalize(simd_cross(b - a, c - a))
            for p in [a, b, c, d] {
                colors.append(light)
                vertices.append(SCNVector3(base + p.x * horizontal + p.y * up + p.z * inward))
                normals.append(SCNVector3(n))
            }
            let left = CGFloat(style) + (panel ? 0.035 : 0.31)
            let right = CGFloat(style) + (panel ? 0.965 : 0.65)
            let t: CGFloat = panel ? 0.565 : 0.55
            let bottom: CGFloat = panel ? 0.962 : 0.598
            uv += [
                CGPoint(x: left, y: bottom), CGPoint(x: right, y: bottom), CGPoint(x: right, y: t),
                CGPoint(x: left, y: t),
            ]
            faces += [k, k + 1, k + 2, k, k + 2, k + 3]
        }
        func flat(
            _ l: Float, _ r: Float, _ b: Float, _ t: Float, _ z: Float, _ style: Int,
            _ panel: Bool = false
        ) {
            quad([l, b, z], [r, b, z], [r, t, z], [l, t, z], style, panel)
        }
        flat(-half - trim - 0.015, half + trim + 0.015, 0, h + trim + 0.018, 0.004, 2)
        flat(-half + 0.009, half - 0.009, 0.014, h * 0.43, 0.013, 0, true)
        flat(-half + 0.009, half - 0.009, h * 0.43, h - 0.012, 0.013, 0, true)
        for side: Float in [-1, 1] {
            let x = half * side
            let y = (half + trim) * side
            flat(min(x, y), max(x, y), 0, h, front, 1)
            for u in [x, y] {
                quad([u, 0, 0.005], [u, 0, front], [u, h, front], [u, h, 0.005], 2)
            }
        }
        let w = half + trim
        flat(-w, w, h, h + trim, front, 1)
        quad([-w, h, 0.005], [w, h, 0.005], [w, h, front], [-w, h, front], 2)
        let y = h * 0.49
        flat(0.29, 0.356, y - 0.09, y + 0.06, 0.017, 4)
        flat(0.302, 0.346, y - 0.02, y + 0.026, 0.023, 3)
        quad(
            [0.323, y - 0.012, 0.018], [0.323, y - 0.012, 0.084], [0.323, y + 0.012, 0.084],
            [0.323, y + 0.012, 0.018], 4)
        flat(0.198, 0.338, y - 0.011, y + 0.013, 0.084, 3)
        quad(
            [0.198, y - 0.011, 0.063], [0.338, y - 0.011, 0.063], [0.338, y - 0.011, 0.084],
            [0.198, y - 0.011, 0.084], 4)
    }
    func mount(_ group: SCNNode) {
        guard !vertices.isEmpty else { return }
        let g = SCNGeometry(
            sources: [
                .init(vertices: vertices), .init(normals: normals), .init(textureCoordinates: uv),
                HarborVertexAO.source(colors),
            ], elements: [SCNGeometryElement(indices: faces, primitiveType: .triangles)])
        g.firstMaterial = Self.wood
        let node = SCNNode(geometry: g)
        node.castsShadow = false
        node.name = "Interior doors"
        group.addChildNode(node)
    }
}
