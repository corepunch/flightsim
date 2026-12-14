import Foundation
import simd

struct DistrictTests {
    static func check() throws {
        let people = URL(fileURLWithPath:"Games/HarborDistrict/Data/People")
        let library = try MotionLibrary.load(from:people)
        precondition(library.jump == .jump)
        for appearance in Appearance.allCases {
            let set = library.motions(for:appearance)
            let woman = appearance == .woman
            precondition(set.idle == (woman ? .idleFemale : .idleMale))
            precondition(set.walk.take == (woman ? .walk : .walkMale))
            precondition(set.playback(for:.idle,speed:0,scale:1) == (.idle,1))
            precondition(set.run.take == (woman ? .runFemale : .runMale))
            let run = set.playback(for:.run,speed:6.5,scale:1)
            precondition(run.motion == .run && run.rate <= 1.6)
            if !woman {
                for speed: Float in [0.4,1.5,2,2.5,4.5,6.5] {
                    let gait = Pedestrian.Gait.idle.moving(at:speed)
                    let (motion,rate) = set.playback(for:gait,speed:speed,scale:1.79/1.82)
                    let travel = rate * set.movement(motion)!.metresPerSecond * (1.79/1.82)
                    precondition(abs(speed-travel) < 0.0001)
                }
            }
            for movement in [set.walk,set.run] {
                for phase in [0.0,0.3,0.5,0.95] {
                    let offset = movement.offset(phase:phase,duration:2)
                    let restored = (offset/2 - movement.leftStance) * Double(movement.strides)
                    precondition(abs(restored-phase-(restored-phase).rounded()) < 1e-6)
                }
            }
            let pace = set.playback(for:.walk,speed:set.walk.metresPerSecond,scale:0.8)
            precondition(pace.motion == .walk && abs(pace.rate - 1.25) < 0.0001)
        }
        let manifest = try String(contentsOf:people.appendingPathComponent("motions.json"),encoding:.utf8)
        for (old,new) in [("walk-male","walk"),("idle-female","idle-male"),("run-male","run-female"),("1.087918","0"),("0.39692","1"),("\"jump\": \"jump\"","\"jump\": \"walk\"")] {
            let invalid = Data(manifest.replacingOccurrences(of:old,with:new).utf8)
            do {
                _ = try MotionLibrary.decode(invalid)
                preconditionFailure("Accepted an invalid motion set")
            } catch CocoaError.fileReadCorruptFile {}
        }
        let authored = try HarborDistrictDefinition.bundled()
        let mercer = authored.block(column:1,row:1)!
        precondition(mercer.id=="mercer-exchange" && mercer.low == Vec(-48,-48) && mercer.high == .zero)
        precondition(mercer.plantings.filter { $0.kind == .tree }.count==3)
        precondition(mercer.plantings.filter { $0.kind == .bush }.count==3)
        precondition(HarborStreetSide.allCases.allSatisfy { authored.owns(mercer,side:$0) })
        let adjacent = Data("""
        {"version":1,"placements":[],"businesses":[],"blocks":[
          {"id":"mercer","column":1,"row":1,"surface":"merchant","plantings":[],"furnishings":[]},
          {"id":"east","column":2,"row":1,"surface":"merchant","plantings":[],
           "furnishings":[{"kind":"bench","x":40.3,"z":35.85,"halfWidth":0.31,"halfDepth":0.92,"yaw":1.57,"lift":0}]}
        ]}
        """.utf8)
        let test = try HarborDistrictDefinition.decode(adjacent,catalog:authored.catalog)
        let benchAtMercer = authored.furnishings.first { $0.kind == .bench }!
        precondition(authored.furnishings.count == 7 && test.furnishings.count == 1)
        precondition(distance(test.furnishings[0].center,benchAtMercer.center+Vec(48,0)) < 0.0001)
        let offCurb = String(decoding:adjacent,as:UTF8.self).replacingOccurrences(of:"40.3",with:"44")
        do {
            _ = try HarborDistrictDefinition.decode(Data(offCurb.utf8),catalog:authored.catalog)
            preconditionFailure("Accepted a bench in the road")
        } catch HarborDistrictDefinition.DefinitionError.invalidFurnishings {}
        let a = test.block(column:1,row:1)!, b = test.block(column:2,row:1)!
        precondition(a.street(.east)==b.street(.west))
        precondition(a.junction(.southEast)==b.junction(.southWest))
        precondition(!test.owns(a,side:.east) && test.owns(b,side:.west))
        precondition(!test.owns(a,corner:.southEast) && test.owns(b,corner:.southWest))
        precondition(test.owner(of:a.street(.north))?.id=="mercer")
        precondition(test.legacyArms(at:a.junction(.southEast))==[.south])
        let invalid = Data(String(decoding:adjacent,as:UTF8.self).replacingOccurrences(of:"\"column\":2",with:"\"column\":1").utf8)
        do {
            _ = try HarborDistrictDefinition.decode(invalid,catalog:authored.catalog)
            preconditionFailure("Accepted two treatments for the same block.")
        } catch HarborDistrictDefinition.DefinitionError.invalidBlocks {}
        let route = HarborDistrictDefinition.loop(column:1,row:1,pedestrian:false)
        precondition(route==[Vec(-45.2,-45.2),Vec(-2.8,-45.2),Vec(-2.8,-2.8),Vec(-45.2,-2.8)])
        let missions=try Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json"))
        let world=try World(content:missions,district:authored)
        let placed = world.furnishings
        precondition(Set(placed.map(\.kind)) == Set(HarborStreetFurnishing.Kind.allCases))
        let benches = placed.filter { $0.kind.isBench }
        precondition(benches.count == 8 && benches.allSatisfy { ($0.localHalf ?? Vec($0.half.y,$0.half.x)) == Vec(0.92,0.31) })
        for style in HarborStreetFurnishing.Kind.allCases where style.isBench {
            precondition(benches.filter { $0.kind == style }.count >= 2)
        }
        let bins = placed.filter { $0.kind == .bin || $0.kind == .pierBin }
        precondition(bins.count == benches.count)
        for seat in benches {
            let adjacent = bins.filter { distance($0.center,seat.center)<2 }
            precondition(adjacent.count == 1 && adjacent[0].kind == (seat.kind == .pierBench ? .pierBin : .bin))
        }
        for i in placed.indices where placed[i].lift == 0 {
            let a = placed[i]
            for b in placed[..<i] where b.lift == 0 {
                let gap = simd_abs(a.center-b.center)-a.half-b.half
                precondition(max(gap.x,gap.y) >= 0,"Overlapping street furniture")
            }
        }
        for block in world.roads.blocks {
            let path = block.walk
            for (p,q) in zip(path,path.dropFirst()+path.prefix(1)) {
                let v = q-p
                precondition(block.height(at:p) == HarborPavement.slab)
                for item in placed where item.lift == 0 {
                    let nearest = p + v*clamp(dot(item.center-p,v)/dot(v,v),0,1)
                    precondition(!item.blocks(nearest,radius:0.38),"Blocked patrol at \(item.center)")
                }
                for tree in block.plantings {
                    let nearest = p + v*clamp(dot(tree.position-p,v)/dot(v,v),0,1)
                    precondition(distance(tree.position,nearest) > 0.84, "Plant blocks sidewalk")
                }
            }
        }
        try checkRoads(world)
        checkTraffic(world)
        let circle = HarborCircle.market
        let arcs = world.lots.compactMap { $0.arc }
        precondition(arcs.count == 4 && arcs.filter { $0.concave }.count == 2)
        for arc in arcs {
            let middle = arc.boundary(0.5)
            let chord = (arc.boundary(0)+arc.boundary(1))/2
            precondition((middle.x < chord.x) == arc.concave)
            if let center = arc.roadCenter {
                let expected = distance(center,arc.boundary(0))
                for i in 1...16 { precondition(abs(distance(center,arc.boundary(Float(i)/16))-expected) < 0.001) }
            }
        }
        precondition(!world.clear(circle.center,radius:1.04))
        for i in 0..<72 {
            let angle = Float(i)*Float.pi/36
            let at = circle.center+Vec(cos(angle),sin(angle))*7.9
            precondition(world.clear(at,radius:1.04),"Obstructed roundabout lane")
        }
        let passing = world.roads.circuits.flatMap { $0 }.filter { distance($0,circle.center)<12 }
        precondition(!passing.isEmpty && passing.allSatisfy { distance($0,circle.center) >= circle.island+1.5 })
        let reversed = try authored.replacingPlacements(authored.lots.reversed().map(\.transform))
        let reordered = try World(content:missions,district:reversed)
        precondition(world.lots == Array(reordered.lots.reversed()))
        precondition(world.cars.map(\.position) == reordered.cars.map(\.position))
        SectorTests.check(world)
        precondition(mercer.plantings.allSatisfy { world.clear($0.position,radius:0.45) })
        let dt: Float = 1.0/60
        let tick: (Float) -> Void = { x in
            var input = Intent()
            input.move.x = x
            _ = world.tick(input,dt:dt)
        }
        world.cameraYaw = 0
        world.player.position = Vec(3,10)
        tick(0)
        precondition(world.player.speed == 0)
        let beforeWalk = world.player.position
        tick(0.25)
        precondition(world.player.gait == .walk && (1.60...1.65).contains(world.player.speed))
        precondition(abs(distance(beforeWalk,world.player.position)-world.player.speed*dt) < 0.0001)
        tick(1)
        precondition(world.player.gait == .run && (6.49...6.51).contains(world.player.speed))
        precondition(world.npcs.contains { $0.gait == .walk })
        precondition(Pedestrian.Gait.idle.moving(at:0.18) == .idle && Pedestrian.Gait.walk.moving(at:0.18) == .walk)
        precondition(Pedestrian.Gait.run.moving(at:2.25) == .run && Pedestrian.Gait.walk.moving(at:2.25) == .walk)
        let contact = world.npcs[0]
        let walker = world.npcs[3]
        world.npcs.swapAt(0,3)
        tick(0)
        precondition(world.npcs[0].position != walker.position && world.npcs[3].position == contact.position,
                     "Reordering actors transferred a pedestrian route")
        let bench = world.furnishings.first { $0.kind == .bench }!
        world.player.position = bench.center+Vec(1,0)
        for _ in 0..<18 { tick(-1) }
        let stopped = world.player.position
        tick(-1)
        precondition(world.player.position == stopped && world.player.speed == 0 && world.player.gait == .idle,
                     "Held input must not play a walking gait when a fixture blocks movement")
        tick(0.25)
        precondition(world.player.position.x > stopped.x && world.player.speed > 0)
        print("PASS: on-foot gait receives accepted walk/jog speed and idles against street furniture.")
        print("PASS: Mercer definition, single ownership for shared roads/junctions, street furniture and collision.")
    }

    private static func checkRoads(_ world: World) throws {
        let roads = world.roads, original = world.player.position
        defer { world.player.position = original }
        precondition(roads.links.count == 45 && roads.circuits.count == 5)
        precondition(roads.blocks.count == 14 && world.lots.filter { !$0.transform.isAxisAligned }.count > 35)
        let ends = roads.links.flatMap { [$0.sections.first!.center,$0.sections.last!.center] }
        precondition(ends.contains { $0.x == -750 } && ends.contains { $0.x == 750 })
        precondition(Dictionary(grouping:ends,by:{ $0 }).values.filter { $0.count == 3 }.count > 8)
        let shores = Coast.shores(low:roads.low,high:roads.high)
        precondition(shores.count == 3 && shores[1].allSatisfy {
            abs($0.x-Coast.islandCenterX) < Coast.islandHalfWidth+8
        })
        for p in roads.verge {
            precondition(!world.clear(p,radius:0.38))
            precondition(roads.links.allSatisfy { $0.projection(p,margin:0.9) == nil },
                         "Tree on road at \(p)")
        }
        let crossings = roads.links.filter { $0.surface == .bridge }
        precondition(crossings.count == 3)
        for link in crossings {
            var overWater = false
            for row in link.roadway {
                let p = row.center
                precondition(world.clear(p,radius:1.04))
                world.player.position = p
                precondition(!world.swimming && !world.canRest && abs(world.playerBase-row.height) < 0.001)
                for prop in Coast.harborTrees+Coast.shrubs+Coast.palms {
                    precondition(distance(p,prop) > link.halfWidth+0.6,"Plant on bridge approach")
                }
                if row.bridge && Coast.depth(p) > 1 {
                    overWater = true
                    precondition(roads.hitsRail(p+row.right*(link.halfWidth-0.18),radius:0.38))
                    precondition(!world.clear(p+row.right*link.halfWidth,radius:0.38))
                }
            }
            precondition(overWater)
            let mid = link.roadway[link.roadway.count/2]
            precondition(!Vessel(kind:.launch,position:mid.center,yaw:0).clearOfLand(in:roads))
            if link.id != "estuary" {
                precondition(roads.circuits.contains { $0.contains { distance($0,mid.center) < 3 } })
            }
        }
        let url = try HarborDistrictDefinition.dataDirectory().appendingPathComponent("roads.json")
        let data = try String(contentsOf:url,encoding:.utf8)
        for (match,replacement) in [("\"version\":2","\"version\":0"),("\"headland\"","\"breakwater\""),
                                    ("\"width\":11","\"width\":0"),("\"from\":\"apron\"","\"from\":\"missing\"")] {
            let bad = data.replacingOccurrences(of:match,with:replacement)
            do {
                _ = try HarborRoads(data:Data(bad.utf8))
                preconditionFailure("Accepted bad road definition")
            } catch CocoaError.fileReadCorruptFile {}
        }
        let directory = try HarborDistrictDefinition.dataDirectory().appendingPathComponent("Traffic")
        let cells = try [27,28].reduce(into:[Int:Data]()) { result,cell in
            result[cell] = try Data(contentsOf:directory.appendingPathComponent("nodes\(cell).json"))
        }
        let mapData = Data(data.utf8)
        let graph = try HarborRoads(data:mapData,trafficCells:cells)
        guard let crossCell = graph.trafficPath(from:"westGate",to:"eastGate") else {
            preconditionFailure("Traffic graph must connect both map boundaries")
        }
        precondition(crossCell.first?.x == -750 && crossCell.last?.x == 750 &&
                     crossCell.contains { $0.x < 0 } && crossCell.contains { $0.x > 0 })
        do {
            _ = try HarborRoads(data:mapData,trafficCells:[27:cells[27]!])
            preconditionFailure("Accepted missing neighboring traffic cell")
        } catch CocoaError.fileReadCorruptFile {}
        let westText = String(decoding:cells[27]!,as:UTF8.self)
        let outside = westText.replacingOccurrences(of:"\"westGate\":[-750,16]",with:"\"westGate\":[-751,16]")
        precondition(outside != westText)
        do {
            var malformed = cells
            malformed[27] = Data(outside.utf8)
            _ = try HarborRoads(data:mapData,trafficCells:malformed)
            preconditionFailure("Accepted traffic node outside its cell bounds")
        } catch CocoaError.fileReadCorruptFile {}
        let eastText = String(decoding:cells[28]!,as:UTF8.self)
        let moved = eastText.replacingOccurrences(of:"\"clinic\":[48,-101]",with:"\"clinic\":[48.5,-101]")
        precondition(moved != eastText)
        do {
            var malformed = cells
            malformed[28] = Data(moved.utf8)
            _ = try HarborRoads(data:mapData,trafficCells:malformed)
            preconditionFailure("Accepted a disconnected traffic edge endpoint")
        } catch CocoaError.fileReadCorruptFile {}
        print("PASS: curved road circuits, dry bridge decks, rail, plant and vessel clearance.")
    }

    private static func checkTraffic(_ world: World) {
        let dt: Float = 1/30
        for start in world.cars where start.objective != .wait {
            var car = start
            var heading: Float = 0
            var peak: Float = 0
            guard case .patrol(let patrol) = start.objective else { preconditionFailure() }
            let metres = zip(patrol.route,patrol.route.dropFirst()).reduce(Float(0)) { $0 + distance($1.0,$1.1) }
            for _ in 0..<Int(metres*10) {
                let previous = car
                car.driveTraffic(dt:dt,player:world.player.position,cars:world.cars)
                let turn = shortAngle(car.yaw-previous.yaw)
                heading += turn
                peak = max(peak,car.speed)
                precondition(car.speed > 0 && abs(car.speed-previous.speed) < 4*dt,"speed \(car.id) \(car.position) \(car.speed) from \(previous.speed)")
                precondition(abs(car.steering-previous.steering) <= 1.51*dt)
                precondition(abs(turn) < 1.2*dt && abs(turn)*car.speed < 5*dt,"Turn too fast \(car.id) \(car.position) @ \(car.speed) / \(turn/dt)")
                precondition(world.clear(car.position,radius:1.04),"Traffic left its lane \(car.id) \(car.position)")
                if heading >= 2 * .pi - 0.01 && distance(car.position,start.position) < 3 { break }
            }
            precondition(heading >= 2 * .pi - 0.01 && peak > 7 && distance(car.position,start.position) < 3,
                         "Traffic failed to complete a lap \(start.id) \(car.position) \(heading) \(peak)")

            // Test straight-line stopping independent of where the curved route starts.
            var straight = start
            straight.objective = .patrol(Patrol(route:[start.position,start.position+forward(start.yaw)*70],
                                                 speed:patrol.speed,next:1))
            car = straight
            let crossing = car.position + forward(car.yaw)*24
            var braking = false
            for _ in 0..<240 {
                let previous = car.speed
                car.driveTraffic(dt:dt,player:crossing,cars:[])
                if car.speed < previous { braking = true }
                precondition(abs(car.speed-previous) <= 7.51*dt && car.speed >= 0)
            }
            precondition(braking && car.speed == 0 && (3.9...4.1).contains(distance(crossing,car.position)))
            let stopped = car
            car.driveTraffic(dt:dt,player:crossing,cars:[])
            precondition(car.position == stopped.position && car.yaw == stopped.yaw)
            car.driveTraffic(dt:dt,player:start.position,cars:[])
            precondition(car.speed > 0 && car.speed < 3*dt && car.position != stopped.position)

            car = straight
            car.speed = 8
            let cutIn = car.position + forward(car.yaw)*4
            car.driveTraffic(dt:dt,player:cutIn,cars:[])
            precondition(car.speed > 7 && car.speed < 8,"Late obstacle skipped braking")
            for _ in 0..<12 { car.driveTraffic(dt:dt,player:cutIn,cars:[]) }
            precondition(car.speed == 0 && distance(car.position,cutIn) > 2.6,"Bumper passed through player")
        }
        print("PASS: traffic steers through full laps, brakes to a standstill and pulls away.")
    }
}
