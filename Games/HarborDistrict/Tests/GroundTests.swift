import Foundation
import func simd.simd_abs
@testable import HarborSimulation

enum GroundTests {
    static func check(_ map: CityMap) throws {
        // Check the actual ground triangles beside the walls. A material
        // elsewhere in the cell does not establish coverage at the door.
        func covers(_ mesh: CityMesh,_ slot: Int,_ p: Vec) -> Bool {
            guard let group = mesh.groups.first(where:{ $0.slot==slot }) else { return false }
            return mesh.vertices.withUnsafeBytes { bytes in
                let v = bytes.bindMemory(to:Float.self)
                func vertex(_ index: UInt32) -> SIMD3<Float> {
                    let i = Int(index)*8
                    return [v[i],v[i+1],v[i+2]]
                }
                return group.indices.withUnsafeBytes { data in
                    let ix = data.bindMemory(to:UInt32.self)
                    for i in stride(from:0,to:ix.count,by:3) {
                        let face = CityTriangle(a:vertex(ix[i]),b:vertex(ix[i+1]),c:vertex(ix[i+2]))
                        if face.height(at:p) != nil { return true }
                    }
                    return false
                }
            }
        }
        var tiles = [Int:CityMesh]()
        func check(_ p: Vec,_ slots: Int...) throws {
            let cell = map.archive.cell(p)
            let key = map.archive.grid.key(cell.x,cell.y)
            if tiles[key] == nil { tiles[key] = try map.archive.mesh(key,.base) }
            precondition(slots.contains { covers(tiles[key]!,$0,p) },"Missing surface \(slots) at \(p)")
        }
        let start = try HarborData.survey.get().layout.player.position
        let parked = map.routes.parked[0]
        try check(start,1,CityMesh.sidewalk,9)
        try check([parked.x,parked.y],1,9)
        // Track supports and station stairs must block the same ground as the mesh.
        let rail = map.elevatedRail!
        precondition(!rail.columns.isEmpty && !rail.stations.isEmpty)
        precondition(rail.tracks.count == 2 && !rail.portals.isEmpty)
        precondition(rail.stations.allSatisfy { $0.stairs.count >= 2 && $0.platforms.count == 2 })
        let bays = try HarborData.survey.get().layout.garages ?? []
        precondition(!bays.isEmpty)
        for bay in bays {
            for d in stride(from:Float(-10),through:0,by:0.5) {
                precondition(!map.blocks(bay.center + bay.inward*d,radius:1,altitude:1),
                             "Blocked approach to \(bay.center) at \(d)")
            }
            let middle = bay.center + bay.inward*2
            precondition(!map.blocks(middle,radius:0.6,altitude:1))
            precondition(map.blocks(middle,radius:0.1,altitude:bay.lintel+0.1))
        }
        for column in rail.columns {
            precondition(map.blocks(column.points[0],radius:0.15,altitude:column.bottom+1))
        }
    }
}
