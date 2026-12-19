import Foundation
import SceneKit
import Metal
import AppKit

@main struct ReviewStreetProps {
    static func main() throws {
        let w = try World(content: HarborData.missions())
        let v = HarborRenderer(world:w)
        v.update(world:w,dt:0)
        let cells = v.scene.rootNode.childNodes(passingTest:{ node,_ in node.name == "CityMap:fixtures" })
        let instances = cells.flatMap { $0.childNodes }.filter { $0.geometry?.levelsOfDetail?.first?.worldSpaceDistance == 22 }
        precondition(!instances.isEmpty)
        for prop in instances {
            precondition(w.city.fixtures.contains { f in
                f.position == prop.simdPosition && abs(shortAngle(f.yaw-prop.simdEulerAngles.y)) < 0.001
            })
        }
        var finishes = [String:SCNMaterial]()
        func total(_ mesh: SCNGeometry) -> Int {
            mesh.elements.reduce(0) { $0 + $1.primitiveCount }
        }
        func checkBake(_ geometry: SCNGeometry, _ far: SCNGeometry?) {
            for level in [geometry,far].compactMap({$0}) {
                precondition(level.materials.count == level.elements.count)
                precondition(Set(level.materials.map { $0.name! }).count == level.elements.count)
                for m in level.materials {
                    let name = m.name!
                    if let seen = finishes[name] { precondition(seen === m) }
                    finishes[name] = m
                    let image = m.diffuse.contents as! CGImage
                    let tiled = name != "books" && name != "signs"
                    let small = ["black","brass","cream","lampLens","glass","post"].contains(name)
                    let edge = !tiled || name == "fabric" ? 256 : (small ? 64 : 128)
                    precondition(image.width == edge && image.height == edge)
                    precondition((m.diffuse.wrapS == .repeat) == tiled && (m.diffuse.wrapT == .repeat) == tiled)
                }
                let uv = level.sources(for:.texcoord)[0]
                let colors = level.sources(for:.color)
                precondition(colors.count == 1 && colors[0].vectorCount == uv.vectorCount)
                let ao = colors[0]
                precondition(ao.componentsPerVector == 4 && ao.bytesPerComponent == 4 && ao.usesFloatComponents)
                ao.data.withUnsafeBytes { bytes in
                    var low: Float = 1, high: Float = 0
                    for i in 0..<ao.vectorCount {
                        let v = bytes.loadUnaligned(fromByteOffset:ao.dataOffset+i*ao.dataStride,as:SIMD4<Float>.self)
                        precondition(v.x == v.y && v.y == v.z && v.w == 1 && (0...1).contains(v.x))
                        low = min(low,v.x)
                        high = max(high,v.x)
                    }
                    precondition(low < high,"Missing vertex occlusion")
                }
                for (element,m) in zip(level.elements,level.materials) {
                    let tiled = m.diffuse.wrapS == .repeat
                    element.data.withUnsafeBytes { indices in
                        uv.data.withUnsafeBytes { bytes in
                            for k in 0..<(3*element.primitiveCount) {
                                let i = Int(indices.loadUnaligned(fromByteOffset:2*k,as:UInt16.self))
                                precondition(i < uv.vectorCount)
                                for j in 0..<2 {
                                    let t = bytes.loadUnaligned(fromByteOffset:uv.dataOffset+i*uv.dataStride+4*j,as:Float.self)
                                    precondition(t.isFinite && (tiled || (t >= 3.0/256 && t <= 253.0/256)))
                                }
                            }
                        }
                    }
                }
            }
        }
        for name in ["bench","bin","hydrant","meter","news","stop","phone"] + LampStyle.allCases.map(\.prefab) {
            let mesh = StreetPropRenderer.Mesh(name)
            checkBake(mesh.near,mesh.far)
            if let far = mesh.far { precondition(total(far)<total(mesh.near)) }
        }
        print("PASS: surveyed fixture transforms, shared materials, AO and both levels of detail.")
    }
}
