import Foundation
import SceneKit
import simd

/// Authored pockets and generated curb furniture share meshes and collision.
/// XZ half extents are the ground footprint (not the overhead bus flag).
final class StreetPropRenderer {
    typealias Kind = HarborStreetFurnishing.Kind
    typealias Placement = HarborStreetFurnishing

    let root = SCNNode()
    private var entries: [(node: SCNNode, mesh: Mesh)] = []

    private static let lens: SCNGeometry = {
        let glass = SCNSphere(radius:1)
        glass.segmentCount = 8
        let bulb = SCNMaterial()
        bulb.lightingModel = .constant
        bulb.diffuse.contents = paint(0xFFE0A4)
        glass.firstMaterial = bulb
        return glass
    }()

    init(placements: [Placement]) {
        root.name = "Street furnishings"
        var cache = [Kind:Mesh]()
        for item in placements {
            let mesh = cache[item.kind] ?? Mesh(item.kind.rawValue)
            cache[item.kind] = mesh
            let node = SCNNode(geometry:mesh.near)
            node.name = "Street:" + item.kind.rawValue
            node.simdPosition = [item.center.x,HarborPavement.slab+item.lift,item.center.y]
            node.simdEulerAngles.y = item.yaw
            node.castsShadow = true
            if item.kind == .lamp {
                let lens = SCNNode(geometry:Self.lens)
                lens.simdScale = [0.124,0.063,0.228]
                lens.simdPosition = [0,3.682,1.085]
                lens.castsShadow = false
                node.addChildNode(lens)
            }
            root.addChildNode(node)
            entries.append((node,mesh))
        }
        if !placements.isEmpty { root.addChildNode(Self.contacts(placements)) }
    }

    func select(for eye: SIMD3<Float>) {
        for (node,mesh) in entries {
            let d2 = simd_length_squared(eye-node.simdPosition)
            node.isHidden = d2 > 105*105
            guard let far = mesh.far else { continue }
            if d2 > 24*24, node.geometry !== far { node.geometry = far }
            else if d2 < 19*19, node.geometry !== mesh.near { node.geometry = mesh.near }
        }
        root.isHidden = entries.allSatisfy { $0.node.isHidden }
    }

    // HPR5 material slots are stable across the entire kit. Reuse the
    // SceneKit material as well as the decoded image across streets and rooms.
    private static let finishes: [SCNMaterial] = ["wood1","wood2","wood_dark","fabric","leather","iron","steel","black",
        "brass","post","cream","enamel","gold","red","blue","coating","glass","books","signs","jacquard"].map { name in
        let m = SCNMaterial()
        m.name = name
        m.lightingModel = .lambert
        m.locksAmbientWithDiffuse = true
        m.diffuse.contents = ArchitecturePhotos.require("Games/HarborDistrict/Data/StreetProps/"+name+".jpg")
        m.diffuse.mipFilter = .linear
        if name != "books" && name != "signs" {
            m.diffuse.wrapS = .repeat
            m.diffuse.wrapT = .repeat
        }
        return m
    }

    struct Mesh {
        let near: SCNGeometry
        let far: SCNGeometry?

        init(_ name: String) {
            self.init(path:"Games/HarborDistrict/Data/StreetProps/"+name,finishes:StreetPropRenderer.finishes)
        }

        static func pierLight() -> Mesh {
            var finishes = StreetPropRenderer.finishes
            let index = finishes.firstIndex { $0.name == "cream" }!
            let lens = finishes[index].copy() as! SCNMaterial
            lens.name = "pierLens"
            lens.emission.contents = paint(0xFFD58D)
            finishes[index] = lens
            return Mesh(path:"Games/HarborDistrict/Data/Waterfront/pierLight",finishes:finishes)
        }

        init(path: String, finishes: [SCNMaterial]) {
            let roots = [Bundle.main.resourceURL,URL(fileURLWithPath:FileManager.default.currentDirectoryPath)]
            guard let data = roots.lazy.compactMap({ root -> Data? in
                guard let url = root?.appendingPathComponent(path+".hprop") else { return nil }
                return try? Data(contentsOf:url)
            }).first, data.starts(with:"HPR5".utf8)
            else { fatalError("Missing or invalid prop: "+path) }
            var cursor = 4
            func read() -> SCNGeometry {
                func count() -> Int {
                    defer { cursor += 4 }
                    return data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset:cursor,as:UInt32.self)) }
                }
                let vertices = count(), groups = count(), stride = 32
                precondition(vertices > 0 && vertices <= 65536 && groups > 0 && groups <= finishes.count)
                let sections = (0..<groups).map { _ in (slot:count(), indices:count()) }
                let indexStart = cursor + stride*vertices
                let colorStart = indexStart + sections.reduce(0) { $0 + 2*$1.indices }
                let next = (colorStart + vertices + 3) & ~3
                precondition(next <= data.count)
                func source(_ semantic: SCNGeometrySource.Semantic, _ offset: Int, _ size: Int) -> SCNGeometrySource {
                    SCNGeometrySource(data:data, semantic:semantic, vectorCount:vertices, usesFloatComponents:true,
                                      componentsPerVector:size, bytesPerComponent:4, dataOffset:cursor+offset,
                                      dataStride:stride)
                }
                // Only linear visibility goes into vertex colour. All hues,
                // including the grain and pores, belong to the diffuse maps.
                let shade = HarborVertexAO.source(data[colorStart..<(colorStart+vertices)].map { Float($0)/255 })
                let sources = [source(.vertex,0,3),source(.normal,12,3),source(.texcoord,24,2),shade]
                var start = indexStart
                let elements = sections.map { section -> SCNGeometryElement in
                    precondition(section.indices > 0 && section.indices % 3 == 0)
                    let end = start+2*section.indices
                    defer { start = end }
                    return SCNGeometryElement(data:data.subdata(in:start..<end),primitiveType:.triangles,
                                              primitiveCount:section.indices/3,bytesPerIndex:2)
                }
                cursor = next
                let geometry = SCNGeometry(sources:sources,elements:elements)
                geometry.materials = sections.map { finishes[$0.slot] }
                return geometry
            }
            near = read()
            far = cursor < data.count ? read() : nil
            precondition(cursor == data.count)
        }
    }

    /// One mesh of soft vertex-opacity contacts on the receiving slab. Sample
    /// the actual paving in world space, not a painted shadow texture.
    private static func contacts(_ placements: [Placement]) -> SCNNode {
        var points = [SCNVector3](), uv = [CGPoint](), colors = [SIMD4<Float>](), indices = [UInt16]()
        for item in placements where item.lift == 0 {
            let size = (item.localHalf ?? item.half) + 0.095
            let start = UInt16(points.count)
            for j in 0...4 {
                for i in 0...4 {
                    let p = item.center + item.worldOffset(size * Vec(Float(i-2),Float(j-2))*0.5)
                    points.append(SCNVector3(p.x,HarborPavement.slab+0.004,p.y))
                    uv.append(CGPoint(x:CGFloat(p.x),y:CGFloat(p.y)))
                    let alpha: Float = i*j == 0 || i == 4 || j == 4 ? 0 : (item.kind.isBench ? 0.37 : 0.64)
                    colors.append([0.06,0.07,0.09,alpha])
                    if i*j != 0 {
                        let k = start + UInt16(j*5+i)
                        indices += [k-6,k-1,k,k-6,k,k-5]
                    }
                }
            }
        }
        let source = SCNGeometrySource(data:colors.withUnsafeBufferPointer { Data(buffer:$0) },
            semantic:.color,vectorCount:colors.count,usesFloatComponents:true,componentsPerVector:4,
            bytesPerComponent:4,dataOffset:0,dataStride:16)
        let geo = SCNGeometry(sources:[.init(vertices:points),.init(textureCoordinates:uv),source],
                              elements:[SCNGeometryElement(indices:indices,primitiveType:.triangles)])
        let material = StreetBlockRenderer.concrete.copy() as! SCNMaterial
        material.lightingModel = .constant
        material.blendMode = .alpha
        material.writesToDepthBuffer = false
        material.shaderModifiers = [.surface:"#pragma transparent\n#pragma body\n"]
        geo.firstMaterial = material
        let node = SCNNode(geometry:geo)
        node.name = "Street contacts"
        node.castsShadow = false
        node.renderingOrder = 10
        return node
    }
}
