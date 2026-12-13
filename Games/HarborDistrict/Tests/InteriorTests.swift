import Foundation

enum InteriorTests {
    static func check() throws {
        let w = try World(content:Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let homes = w.lots.filter { $0.kind == .terrace || $0.kind == .apartment }
        precondition(homes.count == 30 && w.city.interiors.count == homes.count+1)
        let signs = w.city.interiors.compactMap { $0.lot.business?.sign }
        precondition(signs.count == Set(signs).count && Set(signs) == Set(HarborBusinessDefinition.Sign.allCases))
        let painted = w.lots.filter { $0.transform.muralSide != nil }
        precondition(!painted.isEmpty && painted.count < homes.count)
        for lot in painted {
            precondition(GroundFloor(lot)?.side != lot.transform.muralSide,"Mural overlaps entry at \(lot.placementID)")
        }
        let dt: Float = 1/30
        let terrace = homes.first { $0.placementID == "r3c2.house-0-2" }!
        guard let arc = terrace.arc, arc.concave else { preconditionFailure("Missing curved row house") }
        let corner = terrace.center + terrace.transform.rotate(arc.sign*(terrace.size/2-0.48))
        w.player.position = corner
        precondition(!w.indoors && w.clear(corner,radius:0.38))
        for i in 0...16 {
            let p = terrace.center + terrace.transform.rotate(arc.point(arc.boundary(Float(i)/16)))
            precondition(!w.clear(p,radius:0.04),"Gap in the curved ground floor")
        }
        w.player.position = terrace.center
        precondition(w.indoors && w.clear(terrace.center,radius:0.38))
        for room in w.city.interiors {
            if let sign = room.lot.business?.sign {
                precondition(room.lot.inlandDistance <= 40)
                let fixture: GroundFloor.Fixture
                switch sign.use {
                case .hotel: fixture = .reception
                case .restaurant: fixture = .booth
                case .agency: fixture = .desk
                }
                precondition(room.fixtures.contains { $0.kind == fixture })
            }
            let door = room.entry
            precondition(w.clear(door,radius:0.38) && !w.clear(door,radius:1.04))
            precondition(!w.clear(door+room.right*1.35,radius:0.38))
            for f in room.fixtures { precondition(!w.clear(room.world(f.center),radius:0.38)) }
            w.player.position = door+room.normal*0.93
            w.cameraYaw = bearing(-room.normal)
            for _ in 0..<14 { _ = w.tick(Intent(move:[0,1]),dt:dt) }
            precondition(w.indoors && room.local(w.player.position).y < room.half.y-1.7,
                         "Entrance blocked at \(room.lot.placementID)")
            for _ in 0..<14 { _ = w.tick(Intent(move:[0,-1]),dt:dt) }
            precondition(!w.indoors && distance(w.player.position,door)<1.1)
        }
        var scene = BankScene(room:w.bank!.room)
        precondition(scene.cashAtBank)
        let witness = scene.room.entry+scene.room.normal*3
        var sawCounter = false, sawExit = false, transfer = false
        for _ in 0..<690 {
            let previous = scene.people.map(\.yaw)
            scene.update(player:witness,dt:dt)
            for (yaw,runner) in zip(previous,scene.people) {
                precondition(abs(shortAngle(runner.yaw-yaw)) <= 5.01*dt,"Bank runner snapped around")
            }
            if scene.phase == .gone { break }
            precondition(scene.people.count == 2 && scene.people.allSatisfy { w.clear($0.position,radius:0.35) })
            if scene.phase == .atCounter && scene.cashAtBank { sawCounter = true }
            if scene.collection > 0 && scene.collection < 1 { transfer = true }
            if scene.phase == .escaping {
                precondition(scene.carrying && !scene.cashAtBank)
                if scene.people.allSatisfy({ scene.room.local($0.position).y > scene.room.half.y }) { sawExit = true }
            }
        }
        precondition(sawCounter && transfer && sawExit && scene.phase == .gone && !scene.cashAtBank)
        scene.update(player:witness,dt:dt)
        precondition(scene.phase == .gone)
        scene.update(player:[0,100],dt:dt)
        precondition(scene.phase == .waiting && scene.cashAtBank)
        print("PASS: all entrances, six waterfront businesses, wall and furniture collision, murals and two fleeing thieves.")
    }
}
