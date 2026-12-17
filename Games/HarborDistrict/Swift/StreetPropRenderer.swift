import Foundation
import SceneKit
import simd

enum StreetPropRenderer {
    // Keep the shared Scener kit’s HPR5 slot numbers when packaging just street furniture.
    private static let finishes: [Int:SCNMaterial] = [
        1:"wood2",5:"iron",6:"steel",7:"black",8:"brass",9:"post",10:"cream",
        11:"enamel",12:"gold",13:"red",14:"blue",18:"signs"
    ].mapValues { name in
        let m = SCNMaterial()
        m.name = name
        m.lightingModel = .lambert
        m.locksAmbientWithDiffuse = true
        m.diffuse.contents = ArchitecturePhotos.require("Games/HarborDistrict/Data/StreetProps/"+name+".jpg")
        m.diffuse.mipFilter = .linear
        if name != "signs" {
            m.diffuse.wrapS = .repeat
            m.diffuse.wrapT = .repeat
        }
        return m
    }

    // The reflector behind the diffuser keeps the glass visible even where
    // the downward-facing surface receives no sky light. Share the tile with
    // the phone casing but give only the lamps an emissive material.
    private static let lampFinishes: [Int:SCNMaterial] = {
        var palette = finishes
        let lens = finishes[10]!.copy() as! SCNMaterial
        lens.name = "lampLens"
        lens.emission.contents = lens.diffuse.contents
        lens.emission.wrapS = .repeat
        lens.emission.wrapT = .repeat
        lens.emission.mipFilter = .linear
        lens.emission.intensity = 0.55
        palette[10] = lens
        return palette
    }()

    struct Mesh {
        let near: SCNGeometry
        let far: SCNGeometry?

        init(_ name: String) {
            let palette = name.hasPrefix("lamp") ? StreetPropRenderer.lampFinishes : StreetPropRenderer.finishes
            self.init(path:"Games/HarborDistrict/Data/StreetProps/"+name,finishes:palette)
        }

        init(path: String, finishes: [Int:SCNMaterial]) {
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
                geometry.materials = sections.map { finishes[$0.slot]! }
                return geometry
            }
            near = read()
            far = cursor < data.count ? read() : nil
            precondition(cursor == data.count)
        }
    }
}
