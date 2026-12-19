import Foundation
@testable import HarborSimulation

enum InteriorTests {
    static func check() throws {
        try GlassTests.check(HarborData.missions())
        let plans = try CityMap.shared.architecture.plans(56)
        let close = LCBuildingGenerator.generate(plans,detail:.close)
        let flat = LCBuildingGenerator.generate(plans,detail:.flat)
        for mesh in [close.upper!,flat.upper!] {
            let photos = mesh.groups.filter { CityMesh.isElevation($0.slot) }
            precondition(!photos.isEmpty && !mesh.groups.contains { CityMesh.isFittedWindow($0.slot) })
            mesh.vertices.withUnsafeBytes { bytes in
                let v = bytes.bindMemory(to:Float.self)
                for photo in photos {
                    photo.indices.withUnsafeBytes { indices in
                        for i in indices.bindMemory(to:UInt32.self) {
                            let uv = Int(i)*8+6
                            precondition((-0.0001...1.0001).contains(v[uv]) && (-0.0001...1.0001).contains(v[uv+1]))
                        }
                    }
                }
            }
        }
        precondition(!close.upper!.groups.contains { $0.slot == 28 })
        precondition(!flat.upper!.groups.contains { $0.slot == 45 })
    }
}
