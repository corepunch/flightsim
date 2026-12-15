import Foundation

enum SectorTests {
    static func check(_ world: World) {
        let city = world.city
        let walls = city.lots.flatMap(\.solids)
        // Compare narrow-phase results with an independent full scan, including
        // negative borders, sidewalk clearance and the airstrip beyond the grid.
        let points = HarborDistrictDefinition.centers.flatMap { road in
            [Vec(road,0),Vec(road-0.01,-48),Vec(road+0.01,48)]
        } + city.lots.flatMap { [$0.lower,$0.center,$0.upper] }
          + city.furnishings.map(\.center) + [Vec(-116,26),Vec(-118,104),Vec(-178,104)]
        for p in points {
            let blocked = (Coast.bed(p) < 0 && world.roads.surface(at:p) == nil) || walls.contains {
                $0.base == 0 && $0.contains(p,margin:0.38)
            } || city.furnishings.contains { $0.blocks(p,radius:0.38) }
                || distance(p,HarborCircle.market.center) < HarborCircle.market.island+0.38
            precondition(world.clear(p,radius:0.38) == !blocked,"Sector mismatch at \(p)")
            let occupied = walls.contains {
                $0.base <= 13.3 && 12 < $0.height+1.8 && $0.contains(p,margin:1.3)
            }
            precondition(city.canFly(at:p,height:12) == !occupied)
        }
        let placement = HarborPlacementTransform(placementID:"span",definitionID:"test",x:0,z:0,yaw:0,seed:0)
        let span = Lot(transform:placement,size:[16,16],height:10,style:0,finish:.redBrick,kind:.commercial,business:nil)
        let grid = CitySectors(lots:[span],furnishings:[])
        for p in [Vec(-1,-1), Vec(-1,1), Vec(1,-1), Vec(1,1), .zero] {
            precondition(grid.containsLot(from:p,to:p,margin:0) { $0 == 0 })
        }
        var visits = 0
        _ = grid.containsSolid(from:[10,10],to:[-10,-10],margin:0.28) { _ in visits += 1; return false }
        precondition(visits == 1)
        let lot = city.lots[0]
        let p = lot.center+lot.transform.rotate([0,lot.size.y/2+2])
        let delta = lot.transform.rotate([0,-4])
        let eye = SIMD3<Float>(p.x,1.4,p.y)
        let scale = city.cameraScale(focus:eye,boom:[delta.x,0,delta.y])
        precondition(abs(scale - ((2-0.28)/4-0.045)) < 0.0001)
        precondition(city.cameraScale(focus:eye,boom:[0,1,0]) == 1)
        print("PASS: city sectors agree with full ground and flight scans and preserve camera clearance.")
    }
}
