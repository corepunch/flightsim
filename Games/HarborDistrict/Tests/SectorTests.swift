import Foundation
@testable import HarborSimulation

enum SectorTests {
    static func check(_ world: World) {
        let map = world.city
        // At this height the only possible obstruction in these cells is a building.
        for point in [Vec(600,680),[599.99,705],[600.01,705],[530,672],[2700,0]] {
            let atRoof = map.buildings.contains { b in
                b.bottom <= 13.3 && b.top + 1.3 > 12 && b.blocks(point,radius:1.3)
            }
            precondition(map.canFly(at:point,height:12) == !atRoof)
        }
        let p = world.player.position
        let eye = SIMD3<Float>(p.x,world.playerBase+1.5,p.y)
        precondition(map.cameraScale(focus:eye,boom:[0,1,0]) == 1)
        precondition(map.cameraScale(focus:eye,boom:[0,-3,0]) < 0.5)
        let wall = map.buildings.first { $0.bottom < 2 && $0.top > 6 }!
        let corner = wall.points[0]
        precondition(map.blocks(corner,radius:0.28,altitude:4))
        let focus = SIMD3<Float>(corner.x-3,4,corner.y)
        precondition(map.cameraScale(focus:focus,boom:[6,0,0]) < 0.51)
    }
}
