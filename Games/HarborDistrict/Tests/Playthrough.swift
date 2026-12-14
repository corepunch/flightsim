import Foundation
import simd

struct Playthrough {
    static func check() throws {
        let data = try Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json"))
        let world = try World(content:data)
        let dt:Float = 1/60
        func step(_ intent:Intent = Intent(),_ ticks:Int = 1) {
            for _ in 0..<ticks { _ = world.tick(intent,dt:dt) }
        }
        func expect(_ result:@autoclosure ()->Bool,_ message:String) {
            if !result() {
                fatalError("\(message); position \(world.player.position), car \(String(describing:world.currentCar)), step \(world.missions.missionIndex)/\(world.missions.stepIndex)")
            }
        }
        let replay = try World(content:data)
        expect(world.lots == replay.lots, "District changed on restart")
        expect(world.lots.count <= 64, "City exceeded the building budget")
        for kind in LotKind.allCases {
            expect(world.lots.contains { $0.kind == kind }, "Missing neighbourhood type: \(kind)")
        }
        let businesses = ["r1c2.east-shop","r1c2.corner","r1c1.corner","r2c2.corner","r2c1.corner",
                          "r0c3.corner","r0c3.south-clinic","r3c0.corner","r2c3.corner","r0c2.court-west",
                          "r0c1.house-0-1","r0c1.house-0-2","r2c0.court-west","r3c2.house-1-0","r3c2.house-1-1"]
        for id in businesses {
            expect(world.lots.contains { $0.placementID == id && $0.business != nil },
                   "Business lost at placement \(id)")
        }

        func outline(_ lot: Lot) -> [Vec] {
            let h = lot.size/2
            let corners = [Vec(-h.x,-h.y),Vec(h.x,-h.y),Vec(h.x,h.y),Vec(-h.x,h.y)]
            guard let arc = lot.arc else {
                return corners.map { lot.center+lot.transform.rotate($0) }
            }
            return corners.enumerated().flatMap { index,corner -> [Vec] in
                let previous = corners[(index+3)%corners.count]
                let next = corners[(index+1)%corners.count]
                if (corner.x > 0 ? 1 : -1) != Int(arc.sign.x) ||
                   (corner.y > 0 ? 1 : -1) != Int(arc.sign.y) { return [corner] }
                var curve = (0...12).map { arc.point(arc.boundary(Float($0)/12)) }
                let before = length(curve[0]-previous)+length(curve.last!-next)
                let after = length(curve.last!-previous)+length(curve[0]-next)
                if after < before { curve.reverse() }
                return curve
            }.map { lot.center+lot.transform.rotate($0) }
        }
        func pointSegmentDistance(_ p: Vec, _ a: Vec, _ b: Vec) -> Float {
            let d = b-a
            let t = dot(p-a,d)/max(dot(d,d),0.000001)
            return distance(p,a+d*clamp(t,0,1))
        }
        func orientation(_ a: Vec, _ b: Vec, _ c: Vec) -> Float {
            let ab = b-a, ac = c-a
            return ab.x*ac.y-ab.y*ac.x
        }
        func segmentsTouch(_ a: Vec, _ b: Vec, _ c: Vec, _ d: Vec) -> Bool {
            let abC = orientation(a,b,c), abD = orientation(a,b,d)
            let cdA = orientation(c,d,a), cdB = orientation(c,d,b)
            func onSegment(_ p: Vec, _ x: Vec, _ y: Vec) -> Bool {
                p.x >= min(x.x,y.x)-0.0001 && p.x <= max(x.x,y.x)+0.0001 &&
                p.y >= min(x.y,y.y)-0.0001 && p.y <= max(x.y,y.y)+0.0001
            }
            if abC*abD < 0 && cdA*cdB < 0 { return true }
            return (abs(abC)<0.0001 && onSegment(c,a,b)) || (abs(abD)<0.0001 && onSegment(d,a,b)) ||
                   (abs(cdA)<0.0001 && onSegment(a,c,d)) || (abs(cdB)<0.0001 && onSegment(b,c,d))
        }
        func inside(_ p: Vec, polygon: [Vec]) -> Bool {
            var result = false
            for i in polygon.indices {
                let a = polygon[i], b = polygon[(i+1)%polygon.count]
                if (a.y > p.y) != (b.y > p.y) && p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { result.toggle() }
            }
            return result
        }
        func nearestDistance(_ a: [Vec], _ b: [Vec], boundaryOnly: Bool = false) -> Float {
            for i in a.indices {
                let p = a[i], q = a[(i+1)%a.count]
                for j in b.indices {
                    let r = b[j], s = b[(j+1)%b.count]
                    if segmentsTouch(p,q,r,s) { return 0 }
                }
            }
            if !boundaryOnly && (inside(a[0],polygon:b) || inside(b[0],polygon:a)) { return 0 }
            var closest = Float.infinity
            for p in a { for i in b.indices { closest=min(closest,pointSegmentDistance(p,b[i],b[(i+1)%b.count])) } }
            for p in b { for i in a.indices { closest=min(closest,pointSegmentDistance(p,a[i],a[(i+1)%a.count])) } }
            return closest
        }
        let footprints = world.lots.map(outline)
        for (i, lot) in world.lots.enumerated() {
            expect(min(lot.size.x,lot.size.y) >= 8.4 && (7...30).contains(lot.height), "Invalid facade or skyline")
            let boundary = footprints[i]
            guard let block = world.roads.blocks.first(where:{ inside(lot.center,polygon:$0.outline) }) else {
                fatalError("Building off pavement at \(lot.center)")
            }
            let walkGap = nearestDistance(boundary,block.outline,boundaryOnly:true)
            let blockClearance: Float = lot.arc == nil ? 2.45 : 1.81
            expect(walkGap >= blockClearance,"Blocked sidewalk near \(lot.center): \(walkGap)m")
            for j in world.lots.indices.dropFirst(i+1) {
                let other = world.lots[j]
                let bounds = simd_abs(lot.center-other.center)-(lot.footprint+other.footprint)/2
                if simd_reduce_max(bounds) > 1.81 { continue }
                let gap = nearestDistance(boundary,footprints[j])
                expect(gap >= 1.81,
                       "Insufficient clearance between \(lot.center) and \(other.center)")
            }
        }
        print("PASS: \(world.lots.count) buildings, deterministic districts, business anchors, alleys and patrol envelopes.")
        func walk(_ goal:Vec) {
            for _ in 0..<1200 {
                let v = goal-world.player.position, d = length(v)
                if d < 0.25 { return }
                let f = forward(world.cameraYaw), r = Vec(-f.y,f.x)
                step(Intent(move:Vec(dot(v/d,r),dot(v/d,f))))
            }
            expect(false,"Walk stalled at \(goal)")
        }
        @discardableResult
        func drive(_ goal:Vec, maxSpeed:Float = 7) -> Bool {
            for _ in 0..<2400 {
                guard let car = world.currentCar else { expect(false,"Lost current car"); return false }
                let v = goal-car.position, d = length(v)
                if d < 0.95 && abs(car.speed) < 1 { return true }
                let err = shortAngle(bearing(v)-car.yaw)
                let reverse = abs(err) > 1.65 && d < 7
                let turnError = reverse ? shortAngle(err - .pi) : err
                let speedGoal = min(maxSpeed,max(0.65,d*1.6))*max(0.44,1-abs(turnError)*0.45)
                let steer = clamp(turnError*1.8,-1,1)*(reverse ? -1:1)
                let atGoal = d < 0.8
                let gas = atGoal ? 0 : reverse ? 0 : clamp((speedGoal-car.speed)*0.72,0,1)
                let brake = atGoal ? (car.speed > 1.05 ? 0.45 : 0) : reverse
                    ? clamp((speedGoal + car.speed)*0.65,0,1)
                    : car.speed > speedGoal+0.9 ? 0.28 : 0
                step(Intent(move:Vec(steer,0),gas:gas,brake:brake))
            }
            expect(false,"Drive stalled near \(goal)")
            return false
        }
        expect(world.missions.mission?.id == "give-me-liberty","Wrong opening mission")
        step(Intent(interact:true))
        expect(world.occupiedCar == nil,"Entered from out of range")
        walk(Vec(3.1,6))
        step(Intent(interact:true))
        expect(world.occupiedCar == "kuruma" && world.ridersInCurrentCar == ["eight-ball"],"Kuruma or passenger did not board")
        expect(world.player.activity == .driving("kuruma") && world.player.gait == .idle,"Driver retained on-foot gait")
        drive(Vec(2.8,-34.8))
        expect(world.npcs[0].position == world.player.position && world.npcs[0].gait == .idle,"Rider left behind")
        expect(world.missions.stepIndex == 2,"Hideout missed")
        drive(Vec(3.0,-45.9))
        drive(Vec(40.9,-45.4))
        expect(world.missions.mission?.id == "luigis-girls" && world.npcs.allSatisfy({ $0.activity == .onFoot }),"First mission failed")
        step(Intent(interact:true))
        expect(world.occupiedCar == nil,"Exit failed")
        walk(Vec(42.4,-42.5))
        step(Intent(interact:true))
        expect(world.missions.stepIndex == 1,"Talking to Luigi failed")
        step(Intent(interact:true))
        expect(world.occupiedCar == "kuruma","Could not get back into the Kuruma")
        drive(Vec(49.8,-45.7))
        drive(Vec(50.0,-88.1))
        expect(world.ridersInCurrentCar == ["misty"] && world.missions.stepIndex == 2,"Misty did not board")
        drive(Vec(50.0,-50.5))
        drive(Vec(41.8,-45.6))
        expect(world.missions.mission == nil && world.npcs.allSatisfy({ $0.activity == .onFoot }),"Second mission failed")

        step(Intent(interact:true)); step(Intent(togglePhoto:true))
        expect(world.photoMode,"Free-roam photo mode did not start")
        expect(world.tick(Intent(shutter:true),dt:dt).photoTaken,"Shutter did not trigger")

        step(Intent(togglePhoto:true))
        step(Intent(interact:true))
        expect(world.occupiedCar == "kuruma","Could not access car after the missions")
        drive(Vec(0,-50.5))
        drive(Vec(-46.5,-50.5))
        drive(Vec(-95.5,-50.5))
        drive(Vec(-96.1,1.3))
        drive(Vec(-96.1,49.5))
        drive(Vec(-96.1,80.8))
        let parked = world.currentCar!.position
        step(Intent(interact:true))
        expect(world.occupiedCar == nil,"Airfield parking: could not exit car")
        walk(Vec(-104.6,80))
        step(Intent(interact:true))
        expect(world.aircraftOccupied && world.aircraft.grounded,"Trainer boarding failed")
        let flightStart = world.aircraft.position
        for _ in 0..<290 {
            if !world.aircraft.grounded { break }
            step(Intent(move:Vec(0,0.65),gas:1))
        }
        expect(!world.aircraft.grounded,"Trainer never took off")
        step(Intent(move:Vec(0,0.45),gas:0.6),35)
        expect(world.aircraft.height > 0.4,"Trainer did not gain altitude")
        step(Intent(interact:true))
        expect(world.aircraftOccupied,"Could leave plane while airborne")
        for _ in 0..<420 {
            if world.aircraft.grounded { break }
            step(Intent(move:Vec(0,-0.28),brake:0.34))
        }
        expect(world.aircraft.grounded && distance(world.aircraft.position,flightStart)>20,"Trainer did not touch down")
        step(Intent(brake:1),160)
        step(Intent(interact:true))
        expect(!world.aircraftOccupied,"Could not disembark landed and parked trainer")
        expect(world.cars.first(where: { $0.id == "kuruma" })!.position == parked,"Car moved while flying")
        expect(world.missions.mission == nil,"Mission progress reset at vehicle switch")
        walk(Vec(world.player.position.x,parked.y))
        walk(parked + Vec(-2,0))
        step(Intent(interact:true))
        expect(world.occupiedCar == "kuruma","Could not return to same car after flying")

        var log = MissionLog(definitions:try decodeMissions(data,actors:["eight-ball","luigi","misty"],cars:["kuruma","sedan"]))
        expect(!log.record(.entered("sedan")),"Wrong car advanced the mission")
        expect(log.record(.entered("kuruma")),"Correct car failed validation")
        expect(!log.record(.positioned(Vec(3,-35),inVehicle:true,speed:14,passengers:["eight-ball"])),"Drove through a required stop")
        expect(!log.record(.positioned(Vec(3,-35),inVehicle:true,speed:0,passengers:[])),"Missing passenger was accepted")
        expect(!log.record(.positioned(Vec(3,-35),inVehicle:false,speed:0,passengers:["eight-ball"])),"On-foot arrival was accepted")
        expect(log.record(.positioned(Vec(3,-35),inVehicle:true,speed:0,passengers:["eight-ball"])),"Stopped arrival was rejected")
        expect(!world.clear(world.lots[0].center,radius:1),"Building collision was not solid")
        expect(!world.clear(Vec(500,500),radius:1),"Map bounds not solid")
        guard let storefront = world.lots.first(where: { $0.southPorch != nil }),
              let porch = storefront.southPorch else { fatalError("Mercer vestibule missing") }
        let entry = Vec(storefront.center.x, storefront.upper.y-porch.depth/2)
        expect(world.clear(entry,radius:0.38),"Pedestrian cannot enter the Mercer vestibule")
        expect(!world.clear(entry + Vec(porch.halfWidth,0),radius:0.38),"Vestibule side wall is not solid")
        expect(!world.clear(entry - Vec(0,porch.depth/2),radius:0.38),"Closed door does not block the vestibule")
        let cameraQuest = Data(#"[{"id":"photo","title":"Photo","steps":[{"kind":"photo","target":"misty","objective":"Frame Misty"}]}]"#.utf8)
        let photoWorld = try World(content:data)
        do {
            try photoWorld.installQuestPack(data)
            expect(false,"Built-in campaign IDs could be overridden")
        } catch { }
        expect(photoWorld.missions.mission?.id == "give-me-liberty","Invalid pack replaced the campaign")
        try photoWorld.installQuestPack(cameraQuest)
        expect(photoWorld.missions.mission?.id == "photo","Local creator quest did not come first")
        photoWorld.player.position = Vec(54.7,-95)
        photoWorld.photoMode = true
        photoWorld.cameraYaw = bearing(photoWorld.npcs[2].position-photoWorld.player.position)
        let aspectWrongDirection = photoWorld.cameraYaw + .pi
        expect(photoWorld.photoTargets(aspect:16/9).contains("misty"),"Centered target was rejected")
        photoWorld.cameraYaw = aspectWrongDirection
        expect(!photoWorld.photoTargets(aspect:16/9).contains("misty"),"Target behind camera was accepted")
        _ = photoWorld.tick(Intent(shutter:true),dt:dt)
        expect(photoWorld.missions.mission != nil,"Bad photo passed quest")
        photoWorld.cameraYaw -= .pi
        _ = photoWorld.tick(Intent(shutter:true),dt:dt)
        expect(photoWorld.missions.mission?.id == "give-me-liberty","Good photo did not advance to the original campaign")
        print("PASS: both missions, drive to airfield, takeoff/landing, disembark, return to the same car, and alternate photo quest.")
    }
}
