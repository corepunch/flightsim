import Foundation
@testable import HarborSimulation

enum InteriorTests {
    static func check() throws {
        try GlassTests.check(HarborData.missions())
        let plans = try CityMap.shared.architecture.plans(56)
        let close = LCBuildingGenerator.generate(plans,detail:.close)
        let flat = LCBuildingGenerator.generate(plans,detail:.flat)
        let panes = close.upper!.groups.first { $0.slot==45 }!
        panes.indices.withUnsafeBytes { indices in
            close.upper!.vertices.withUnsafeBytes { bytes in
                let v = bytes.bindMemory(to:Float.self)
                for i in indices.bindMemory(to:UInt32.self) {
                    let uv = Int(i)*8+6
                    precondition((45..<86).contains(v[uv]) && (0..<32).contains(v[uv+1]))
                }
            }
        }
        precondition(!close.upper!.groups.contains { $0.slot == 28 })
        precondition(flat.upper!.groups.contains { CityMesh.isFittedWindow($0.slot) })
        precondition(!flat.upper!.groups.contains { $0.slot == 45 })
    }
}
