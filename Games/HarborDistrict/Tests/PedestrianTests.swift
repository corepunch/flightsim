import Foundation

struct PedestrianTests {
    static func check() throws {
        let missions = try Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json"))
        checkTurns()
        try checkJump(missions)
        try checkCoast(missions)
        let world = try World(content:missions)
        let walkerIndex = world.npcs.firstIndex { $0.objective != .wait }!
        let walkerID = world.npcs[walkerIndex].id
        let startingObjective = world.npcs[walkerIndex].objective
        guard case .patrol = startingObjective else { preconditionFailure("Missing patrol") }

        world.npcs[walkerIndex].react(.bumped)
        let stationary = world.npcs[walkerIndex].position
        precondition(world.npcs[walkerIndex].reaction?.kind == .bumped)
        precondition(world.npcs[walkerIndex].advanceReaction(dt:0.3,facing:Vec(20,20)))
        world.npcs[walkerIndex].followObjective(dt:1.0/60)
        precondition(world.npcs[walkerIndex].position == stationary)
        precondition(world.npcs[walkerIndex].reaction?.elapsed == 0.3)
        world.npcs[walkerIndex].react(.talking)
        precondition(world.npcs[walkerIndex].reaction?.kind == .talking)
        precondition(world.npcs[walkerIndex].reaction?.elapsed == 0)
        precondition(world.npcs[walkerIndex].objective == startingObjective)
        world.npcs.swapAt(0,walkerIndex)
        let reorderedIndex = world.npcs.firstIndex { $0.id == walkerID }!
        precondition(world.npcs[reorderedIndex].reaction?.kind == .talking)
        precondition(world.npcs[reorderedIndex].objective == startingObjective)

        _ = world.npcs[reorderedIndex].advanceReaction(dt:2,facing:Vec(21,20))
        precondition(world.npcs[reorderedIndex].reaction == nil)
        world.npcs[reorderedIndex].followObjective(dt:1.0/60)
        precondition(world.npcs[reorderedIndex].position != stationary)
        precondition(world.npcs[reorderedIndex].objective == startingObjective)

        world.npcs[reorderedIndex].react(.talking)
        world.npcs[reorderedIndex].enter(.riding("kuruma"),at:.zero)
        precondition(world.npcs[reorderedIndex].reaction == nil && world.npcs[reorderedIndex].gait == .idle)

        let talkContent = Data("""
        [{"id":"pedestrian-talk","title":"Talk","steps":[
          {"kind":"talk","target":"eight-ball","objective":"Talk to 8-Ball."}
        ]}]
        """.utf8)
        let talkWorld = try World(content:missions)
        try talkWorld.installQuestPack(talkContent)
        let eightBall = talkWorld.npcs.first { $0.id == "eight-ball" }!
        talkWorld.player.position = eightBall.position+Vec(1,0)
        var interact = Intent()
        interact.interact = true
        _ = talkWorld.tick(interact,dt:1.0/60)
        precondition(talkWorld.missions.missionIndex == 1,"Conversation did not complete its mission step")
        precondition(talkWorld.npcs.first { $0.id == "eight-ball" }?.reaction?.kind == .talking)

        let bumpWorld = try World(content:missions)
        let contactIndex = bumpWorld.npcs.firstIndex { $0.id == "eight-ball" }!
        let contactPosition = bumpWorld.npcs[contactIndex].position
        bumpWorld.cameraYaw = .pi
        bumpWorld.player.position = contactPosition+Vec(0,-1.15)
        var run = Intent()
        run.move.y = 1
        _ = bumpWorld.tick(run,dt:1.0/30)
        precondition(bumpWorld.npcs[contactIndex].reaction?.kind == .bumped,"Running contact did not start a bump reaction")
        let elapsed = bumpWorld.npcs[contactIndex].reaction!.elapsed
        _ = bumpWorld.tick(run,dt:1.0/30)
        precondition(bumpWorld.npcs[contactIndex].reaction!.elapsed > elapsed,"Sustained contact restarted the reaction")
        print("PASS: pedestrian objectives survive reactions and array reordering; talk and run-in reactions resolve in simulation.")
    }

    private static func checkTurns() {
        let dt: Float = 1/60
        var walker = Pedestrian(id:"walker",position:.zero,appearance:.local)
        walker.patrol(Patrol(route:[[0,-1],[3,-1],[3,2],[0,2]],speed:1.5))
        for _ in 0..<80 {
            let previous = walker
            walker.followObjective(dt:dt)
            precondition(abs(shortAngle(walker.yaw-previous.yaw)) <= 5.01*dt)
            let travel = walker.position-previous.position
            precondition(abs(dot(travel,forward(walker.yaw))-walker.speed*dt) < 0.0001)
        }
        precondition(walker.position.x > 0.8 && abs(walker.yaw - .pi/2) < 0.1)

        var contact = Pedestrian(id:"contact",position:.zero,yaw:3,appearance:.local)
        let player = Pedestrian(id:"player",position:forward(-1.5)*2,appearance:.player)
        contact.react(.talking)
        precondition(contact.yaw == 3)
        for step in 0..<120 {
            let before = contact.yaw
            contact.update(dt:dt,near:player)
            let turn = shortAngle(contact.yaw-before)
            precondition(abs(turn) <= 5.01*dt && contact.position == .zero)
            if step == 0 { precondition(turn > 0,"Took the long way around the angle wrap") }
            if step == 40 { precondition(abs(contact.yaw + 1.5) < 0.001) }
        }
        precondition(contact.reaction == nil && abs(contact.yaw-3) < 0.001)
    }

    private static func checkJump(_ missions: Data) throws {
        let world = try World(content:missions)
        let dt: Float = 1/60
        let start = world.player.position
        var space = Intent(shutter:true,jump:true)
        let tap = space.consume()
        precondition(!space.consume().jump && !space.shutter)
        precondition(!world.tick(tap,dt:dt).photoTaken)
        precondition(world.player.jump?.height == 0)
        for _ in 1..<25 { _ = world.tick(Intent(),dt:dt) }
        precondition(world.player.position == start && abs(world.player.jump!.height-0.4) < 0.001)
        _ = world.tick(tap,dt:dt)
        precondition(world.player.jump!.elapsed > 0.4,"Second press restarted the jump")
        for _ in 0..<33 { _ = world.tick(Intent(),dt:dt) }
        precondition(world.player.jump == nil && world.player.gait == .idle)

        var run = Intent(move:Vec(0,1),jump:true)
        for _ in 0..<30 { _ = world.tick(run.consume(),dt:dt) }
        precondition(world.player.jump!.height > 0 && distance(start,world.player.position) > 3)
        _ = world.tick(Intent(interact:true,togglePhoto:true),dt:dt)
        precondition(world.occupiedCar == nil && !world.photoMode)
        for _ in 0..<30 { _ = world.tick(run,dt:dt) }
        precondition(world.player.jump == nil && distance(world.player.position,world.cars[0].position) >= 1.6)
        _ = world.tick(Intent(togglePhoto:true),dt:dt)
        precondition(world.tick(tap,dt:dt).photoTaken && world.player.jump == nil)
        _ = world.tick(Intent(togglePhoto:true),dt:dt)
        _ = world.tick(Intent(interact:true),dt:dt)
        _ = world.tick(tap,dt:dt)
        precondition(world.occupiedCar == "kuruma" && world.player.jump == nil)
        print("PASS: stationary and moving jumps land once, retain collision and preserve the photo shutter.")
    }

    private static func checkCoast(_ missions: Data) throws {
        let w = try World(content:missions)
        let trunks = Coast.palms + Coast.harborTrees
        for (i,p) in trunks.enumerated() {
            precondition(!Coast.open(p) && Coast.depth(p) == 0 && Coast.onSand(p))
            precondition(trunks.dropFirst(i+1).allSatisfy { distance(p,$0) > 3 })
            precondition(Coast.umbrellas.allSatisfy { distance(p,$0.center) > 3 })
        }
        for p in trunks + Coast.shrubs {
            precondition(Coast.onSand(p) && Coast.depth(p) == 0,"Invalid coastal planting at \(p)")
            for pier in Marina.piers where p.y < -120 {
                precondition(abs(p.x-pier.center.x) > pier.half.x+1)
            }
        }
        let seats = Coast.umbrellas.flatMap(\.seats)
        precondition(seats.count == 10 && seats.filter { $0.kind == .loungerRaised }.count == 5)
        for seat in seats {
            let side = Vec(-seat.front.y,seat.front.x)
            precondition(!Coast.open(seat.center,radius:0))
            for sign: Float in [-1,1] {
                precondition(Coast.canRest(seat.center+seat.front*sign))
                precondition(!Coast.open(seat.center+seat.front*sign*0.95))
                precondition(Coast.open(seat.center+seat.front*sign*1.5))
                precondition(!Coast.open(seat.center+side*sign*0.65))
            }
        }
        let tables = Coast.furnishings.filter { $0.kind == .picnicTable }
        let rings = Coast.furnishings.filter { $0.kind == .lifeRing && !Marina.onPier($0.center) }
        precondition(tables.count == 8 && rings.count == Marina.piers.count)
        for table in tables {
            let side = Vec(-table.front.y,table.front.x)
            for sign: Float in [-1,1] {
                precondition(!Coast.open(table.center+table.front*sign*0.69,radius:0))
                precondition(Coast.open(table.center+table.front*sign*1.35))
                precondition(Coast.open(table.center+side*sign*1.45))
            }
        }
        for (ring,pier) in zip(rings,Marina.piers) {
            precondition(!Coast.open(ring.center,radius:0) && Coast.depth(ring.center)==0)
            for x: Float in [-pier.half.x,0,pier.half.x] {
                precondition(Coast.open(Vec(pier.center.x+x,ring.center.y)))
            }
        }
        for visitor in Coast.visitors() {
            precondition(Coast.depth(visitor.position) == 0)
            if case .patrol(let path) = visitor.objective {
                precondition(path.route.allSatisfy { Coast.depth($0) == 0 && Coast.open($0) })
            }
        }
        let use = Intent(interact:true)
        func step(_ intent:Intent,_ times:Int = 1) {
            for _ in 0..<times { _ = w.tick(intent,dt:1/30) }
        }
        w.cars[0].position = Vec(0,-110)
        w.player.position = Vec(-2,-110)
        step(use)
        step(Intent(gas:1),60)
        step(Intent(),30)
        guard let car = w.currentCar else { preconditionFailure("Missing car") }
        precondition(car.position.y < -115 && car.position.y > -120)
        step(use)
        precondition(w.currentCar == nil && w.lastCar == car.id)
        let seaward = Intent(move:Vec(0,1))
        step(seaward,50)
        precondition(w.canRest)
        step(use)
        precondition(w.resting)
        step(seaward,250)
        precondition(!w.resting && w.swimming)
        let afloat = w.player.position
        step(Intent(jump:true))
        precondition(w.player.jump == nil && w.player.position == afloat && w.swimming)
        step(Intent(move:Vec(1,0)),720)
        precondition(abs(w.player.position.x-afloat.x-48)<0.2 && w.swimming)
        let shoreward = Intent(move:Vec(0,-1))
        for _ in 0..<500 {
            if w.canRest { break }
            step(shoreward)
        }
        step(use)
        precondition(w.resting && !w.swimming && distance(w.player.position,Coast.beaches[2].center)<8)
        step(use)
        precondition(!w.resting)
        step(Intent(move:Vec(-1,0)),222)
        for _ in 0..<140 {
            if distance(w.player.position,car.position)<3 { break }
            step(shoreward)
        }
        step(use)
        precondition(w.currentCar?.id == car.id)
        step(use)
        w.player.position = Vec(500,-2000)
        step(seaward,30)
        precondition(w.swimming && w.player.position.y < -2001.9)
        precondition(w.city.canFly(at:w.player.position,height:50) && !w.city.canFly(at:w.player.position,height:0))
        print("PASS: park, walk to sand, sit, swim between beaches and swim in open water.")
    }
}
