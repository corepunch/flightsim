import Foundation

enum FleetTests {
    static func check() throws {
        let data = try Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json"))
        let w = try World(content:data)
        let use = Intent(interact:true)
        func step(_ intent: Intent,_ count: Int = 1) {
            for _ in 0..<count { _ = w.tick(intent,dt:1/30) }
        }
        let traffic = w.fleet.vessels.filter { $0.lane != nil }
        precondition(traffic.contains { $0.large } && traffic.contains { !$0.large })
        precondition(traffic.allSatisfy { $0.position.y < -200 })
        precondition(traffic.filter { !$0.large }.allSatisfy { $0.lane?.radius == 42 })
        precondition(traffic.filter { $0.large }.allSatisfy { $0.lane?.radius == 72 })
        precondition(w.fleet.vessels[0].position == Vec(-13,-160) &&
                     w.fleet.vessels[1].position == Vec(72,-179))
        precondition(w.fleet.vessels[3].position.y < -120 &&
                     w.fleet.vessels[4].position.y < -120)
        precondition(w.fleet.vessels[2].position == Vec(197,30))
        precondition(w.fleet.vessels.allSatisfy { $0.clearOfLand(in:w.roads) })
        let decks = try Marina.Decks.packaged.get()
        for (index,pier) in Marina.piers.enumerated() {
            let props = Coast.furnishings.filter { distance(pier.nearest($0.center),$0.center) < 0.001 }
            precondition(props.filter { $0.kind == .pierBench }.count == index+1)
            precondition(props.filter { $0.kind == .pierLight }.count == index+2)
            precondition(props.filter { $0.kind == .lifeRing }.count == 1)
            for prop in props {
                precondition(!Coast.open(prop.center,radius:0))
                for sign: Float in [-1,1] {
                    let edge = prop.center + prop.front * sign * prop.kind.half.y
                    precondition(decks.height(at:edge) != nil)
                }
            }
            for i in -22...22 {
                let p = pier.center + pier.ahead * (pier.half.y*Float(i)/22)
                precondition(Coast.open(p,radius:0.65),"Blocked pier aisle")
            }
            for end in [-pier.half.y,pier.half.y] {
                w.player.position = pier.center+Vec(0,end)
                precondition(w.playerBase == Marina.level && !w.swimming)
            }
            let heights = (-8...8).map { i in
                w.player.position = pier.center+Vec(pier.half.x*0.8,Float(i)*pier.half.y/8)
                return w.playerBase
            }
            precondition(heights.max()! - heights.min()! > 0.02)
            precondition(heights.allSatisfy { abs($0-Marina.level) <= 0.041 })
            w.cameraYaw = 0
            w.player.position = [pier.center.x,-138]
            step(Intent(move:[0,1]),index == 0 ? 99 : 136)
            precondition(!w.swimming && w.playerBase == decks.height(at:w.player.position) && w.boarding == index)
            step(use)
            precondition(w.captain == index && !w.swimming)
            step(use)
            precondition(w.captain == nil && Marina.onPier(w.player.position))
            step(use)
            guard let start = w.vessel else { preconditionFailure("Reboarding failed") }
            let throttle = Intent(move:[-0.18,0],gas:1)
            step(throttle,90)
            guard let moving = w.vessel else { preconditionFailure("Lost helm") }
            precondition(moving.speed > 3 && distance(start.position,moving.position)>5)
            precondition(abs(shortAngle(start.yaw-moving.yaw))>0.005)
            precondition(w.player.position == moving.position && w.player.yaw == moving.yaw)
            step(use)
            precondition(w.captain == index,"Leaving a moving vessel")
            step(Intent(),95)
            precondition(w.vessel?.speed == 0)
            step(use)
            precondition(w.captain == nil && w.fleet.open(w.player.position))
            precondition(w.swimming || Marina.onPier(w.player.position))
            step(use)
            precondition(w.captain == index)
            step(use)
        }
        for (a,b) in zip(traffic,w.fleet.vessels.filter({ $0.lane != nil })) {
            precondition(distance(a.position,b.position)>5)
        }
        let fleet = Fleet(roads:w.roads)
        let i = fleet.vessels.firstIndex { $0.lane != nil }!
        let start = fleet.vessels[i]
        let swimmer = start.position+forward(start.yaw)*(start.half.y+2)
        for _ in 0..<30 { fleet.update(Intent(),dt:1/30,captain:nil,swimmer:swimmer) }
        precondition(fleet.vessels[i].speed == 0 && fleet.open(swimmer) && fleet.nearby(swimmer) == i)
        fleet.board(i)
        precondition(fleet.vessels[i].lane == nil)
        let shallow = Vessel(kind:.liner,position:[0,-158],yaw:.pi/2)
        precondition(!shallow.clearOfLand(in:w.roads))
        let eastMainland = Vessel(kind:.launch,position:[300,0],yaw:0)
        precondition(!eastMainland.clearOfLand(in:w.roads))
        let dock = Vessel(kind:.launch,position:[-9,-160],yaw:0)
        precondition(!dock.clearOfLand(in:w.roads))
        print("PASS: traffic, pier boarding, steering both hull sizes, braking, disembarking and swimmer clearance.")
    }
}
