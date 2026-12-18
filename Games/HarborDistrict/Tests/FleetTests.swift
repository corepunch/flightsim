import Foundation
@testable import HarborSimulation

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
        precondition(w.fleet.vessels.allSatisfy { $0.clearOfLand() })
        for index in 0...1 {
            let boat = w.fleet.vessels[index]
            w.player.position = boat.position + boat.hull.across*(boat.half.x+1)
            precondition(w.swimming && w.boarding == index)
            step(use)
            precondition(w.captain == index && !w.swimming)
            step(use)
            precondition(w.captain == nil && w.swimming)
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
            precondition(w.swimming)
            step(use)
            precondition(w.captain == index)
            step(use)
        }
        for (a,b) in zip(traffic,w.fleet.vessels.filter({ $0.lane != nil })) {
            precondition(distance(a.position,b.position)>5)
        }
        let fleet = Fleet()
        let i = fleet.vessels.firstIndex { $0.lane != nil }!
        let start = fleet.vessels[i]
        let swimmer = start.position+forward(start.yaw)*(start.half.y+2)
        for _ in 0..<30 { fleet.update(Intent(),dt:1/30,captain:nil,swimmer:swimmer) }
        precondition(fleet.vessels[i].speed == 0 && fleet.open(swimmer) && fleet.nearby(swimmer) == i)
        fleet.board(i)
        precondition(fleet.vessels[i].lane == nil)
        for kind in [Vessel.Kind.liner,.launch] {
            precondition(!Vessel(kind:kind,position:HarborRunway.start,yaw:0).clearOfLand())
        }
        print("PASS: coastal traffic, boarding, steering both hull sizes, braking, disembarking and swimmer clearance.")
    }
}
