import Foundation
@testable import HarborSimulation

struct PedestrianTests {
    static func check() throws {
        let missions = try Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json"))
        checkVisibility()
        checkTurns()
        checkThroughTraffic()
        checkSignals()
        try checkCarCamera()
        try checkJump(missions)
        try checkApproach()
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

    private static func checkSignals() {
        let clock = SignalCycle(stages:2,offset:0,clearance:10)
        let gate = CityRoutes.Gate(at:20,cycle:clock,stage:0)
        precondition(gate.limit(front:12,speed:5,time:0) == nil)
        precondition(clock.aspect(stage:0,at:16) == .amber)
        precondition(gate.limit(front:12,speed:5,time:17) != nil)
        precondition(gate.limit(front:19,speed:5,time:17) == nil)
        precondition(gate.limit(front:19.8,speed:0,time:20) == 0)
        precondition(gate.limit(front:21,speed:3,time:20) == nil)
        precondition(clock.aspect(stage:1,at:20) == .red)
        precondition(clock.aspect(stage:1,at:22) == .green)
        precondition(clock.aspect(stage:0,at:clock.period) == .green)

        var person = Pedestrian(id:"crossing",position:.zero,appearance:.local)
        person.patrol(Patrol(route:[[0,0],[0,-3],[0,-6],[0,-3]],speed:1.5,next:1,
                             crossing:clock,waiting:true))
        person.followObjective(dt:0.1,time:25)
        precondition(person.position == .zero && person.speed == 0)
        // The last permitted entry must clear even after the walk light goes out.
        for tick in 0..<55 { person.followObjective(dt:0.1,time:50.9+Float(tick)*0.1) }
        precondition(person.position.y < -5.6 && person.speed == 0)
        precondition(clock.aspect(stage:0,at:56) == .red && clock.aspect(stage:-1,at:56) == .red)
        let curb = person.position
        person.followObjective(dt:0.1,time:clock.period+1)
        precondition(person.position == curb)
        person.followObjective(dt:0.1,time:clock.period+45)
        precondition(person.position.y > curb.y)
    }

    private static func checkThroughTraffic() {
        var path = Patrol(route:[[-10,0],[0,0],[10,0]],speed:8,next:1,flow:0)
        precondition(path.lookAhead(from:[9,0],metres:4) == Vec(10,0) && path.lastLeg)
        path.next = 1
        let car = Car(id:"a",position:[-8,0],yaw:.pi/2,style:0,objective:.patrol(path))
        let cross = Patrol(route:[[0,-10],[0,0],[0,10]],speed:8,next:1,flow:1)
        let other = Car(id:"b",position:[0,-6],yaw:.pi,style:1,objective:.patrol(cross))
        let limits = Car.approachLimits([car,other])
        precondition(limits["a"] != nil && limits["b"] == nil)
        precondition(limits == Car.approachLimits([other,car]))
        var moving = other
        moving.speed = 6
        let controls = moving.trafficControls(dt:1/60,player:[50,50],cars:[],walkers:[[0,-2]])
        precondition(controls.brake>0 && controls.clearance.isFinite)
    }

    private static func checkVisibility() {
        var walker = Pedestrian(id:"walker",position:[4,7],appearance:.local)
        func unexpectedHeight() -> Float { preconditionFailure("Hidden actor queried terrain") }
        precondition(walker.visiblePosition(from:[4,2,71],height:unexpectedHeight()) == nil)
        precondition(walker.visiblePosition(from:[4,66,7],height:2) == nil)
        precondition(walker.visiblePosition(from:[4,2,70],height:2) == [4,2,7])
        walker.enter(.riding("kuruma"),at:.zero)
        precondition(walker.visiblePosition(from:.zero,height:unexpectedHeight()) == nil)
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

    private static func checkCarCamera() throws {
        let tracks = try CarTransition.tracks.get()[.left]!
        var camera = FollowCamera()
        var yaw: Float = 0
        let start = SIMD3<Float>(tracks.stance.x,0,tracks.stance.y)
        let walkingView = camera.frame(player:start,forward:[1,0,0],pitch:0)
        for (index,sample) in (tracks.entry + tracks.entry.reversed()).enumerated() {
            let player = SIMD3<Float>(sample.offset.x,Float(index)*0.01,sample.offset.y)
            let previous = yaw
            if index < tracks.entry.count {
                camera.enter(player:player,car:.zero,seated:index >= 21,yaw:&yaw,alignTo:.pi/2,dt:1.0/15)
            } else {
                camera.followCar(at:.zero)
            }
            let frame = camera.frame(player:player,forward:[1,0,0],pitch:0)
            let pullback = (-frame.boom.x-5.2)/3.5
            precondition(yaw >= previous && abs(yaw - pullback * .pi/2) < 0.0001)
            if index < 21 {
                precondition(frame.focus == walkingView.focus && frame.boom == walkingView.boom && yaw == 0)
            } else if index < 27 {
                precondition(yaw > previous && frame.boom.x < walkingView.boom.x)
            } else {
                let eye = frame.focus + frame.boom
                precondition(frame.focus.xz == .zero && eye.x < -8.6 && abs(eye.y-4.7) < 0.0001)
            }
        }
        camera.walk(dt:0.5)
        let walking = camera.frame(player:.zero,forward:[1,0,0],pitch:0)
        precondition(walking.boom.x == -5.2 && abs(yaw - .pi/2) < 0.0001)
    }

    private static func checkApproach() throws {
        let tracks = try CarTransition.tracks.get()
        let stance = tracks[.left]!.stance
        let car = Car(id:"sedan",position:[17,-24],yaw:1.9,style:1)
        let start = car.worldPoint([2,0])
        let door = car.worldPoint(stance)
        let route = car.approach(from:start,to:stance) { _ in true }
        precondition(route?.last == door && route?.count == 3)
        let alternate = car.approach(from:start,to:stance) { distance($0,route![0])>0.6 }
        precondition(alternate?.last == door && alternate?.first != route?.first)
        precondition(car.approach(from:start,to:stance) { distance($0,door)>0.2 } == nil)
        precondition(car.approach(from:door,to:stance) { _ in true } == [door])
        let right = tracks[.right]!.stance
        let rightDoor = car.worldPoint(right)
        precondition(car.approach(from:start,to:right) { _ in true } == [rightDoor])
        let around = car.approach(from:door,to:right) { _ in true }
        precondition(around?.last == rightDoor && around?.count == 3)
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
        let tracks = try CarTransition.tracks.get()
        world.player.position = world.cars[0].worldPoint(tracks[.left]!.stance)
        _ = world.tick(Intent(interact:true),dt:dt)
        precondition(world.carTransition?.id == "kuruma" && world.occupiedCar == nil)
        let car = world.cars[0]
        world.cars.reverse()
        var opened = false, closed = false
        var deepest: Float = 0
        for _ in 0..<420 {
            guard let entry = world.carTransition else { break }
            precondition(world.player.jump == nil && !world.photoMode && world.occupiedCar == nil)
            precondition(world.missions.stepIndex == 0 && world.ridersInCurrentCar.isEmpty)
            let ride = world.physics.ride(for:car.id)
            if let ride {
                precondition((entry.progress ?? 0) >= 0.6)
                let left = ride.body * SIMD4<Float>(-0.8,0,0,1)
                let right = ride.body * SIMD4<Float>(0.8,0,0,1)
                if left.y < deepest {
                    deepest = left.y
                    precondition(left.y < right.y)
                }
                for (hub,center) in zip(ride.wheels,CarModel.sedan.centers) {
                    precondition(simd_distance(hub.columns.3,SIMD4<Float>(center,1))<0.01)
                }
            } else {
                precondition((entry.progress ?? 0) < 0.6)
            }
            if let sample = entry.sample {
                precondition(distance(world.player.position,car.worldPoint(sample.offset))<0.001)
                precondition(abs(shortAngle(world.player.yaw-car.yaw - .pi/2))<0.001)
                if sample.opening == 1 { opened = true }
                if opened && sample.opening == 0 { closed = true }
            }
            _ = world.tick(Intent(move:[1,1],gas:1,interact:true,togglePhoto:true,shutter:true,jump:true),dt:dt)
        }
        precondition(opened && closed && world.currentCar?.position == car.position)
        precondition(world.driverPose?.progress == 1 && world.driverPose?.sample.opening == 0)
        _ = world.tick(tap,dt:dt)
        let settled = world.physics.ride(for:car.id)!.body
        let left = (settled * SIMD4<Float>(-0.8,0,0,1)).y
        let right = (settled * SIMD4<Float>(0.8,0,0,1)).y
        precondition(deepest < left-0.005 && left < right-0.003 && right < 0)
        // 120 kg on four 46.4 kN/m springs gives 6.34 mm mean compression.
        precondition(abs(settled.columns.3.y + 0.00634)<0.002)
        precondition(world.occupiedCar == "kuruma" && world.player.jump == nil)
        let stance = car.worldPoint(tracks[.left]!.stance)
        let rightStance = car.worldPoint(tracks[.right]!.stance)
        world.cars.append(Car(id:"left-blocker",position:stance,style:1))
        world.cars.append(Car(id:"right-blocker",position:rightStance,style:1))
        _ = world.tick(Intent(interact:true),dt:dt)
        precondition(world.carTransition == nil && world.occupiedCar == car.id)
        precondition(world.toast == "harbor.notice.no_room_to_exit")
        world.cars.removeAll { $0.id.hasSuffix("-blocker") }

        var elapsed: Float = 0, highest: Float = -.infinity
        opened = false
        closed = false
        for _ in 0..<150 {
            _ = world.tick(Intent(move:[1,1],gas:1,interact:true,togglePhoto:true,jump:true),dt:dt)
            guard let move = world.carTransition else { break }
            let pose = world.driverPose!
            precondition(pose.direction == .exit && pose.progress > elapsed)
            elapsed = pose.progress
            precondition(world.currentCar?.position == car.position && world.currentCar?.speed == 0)
            precondition(!world.photoMode && world.player.jump == nil)
            precondition(distance(world.player.position,car.worldPoint(pose.sample.offset))<0.001)
            let y = world.physics.ride(for:car.id)!.body.columns.3.y
            if move.onSeat {
                precondition(abs(y-settled.columns.3.y)<0.002)
            } else {
                if highest == -.infinity { precondition(y < -0.003) }
                highest = max(highest,y)
                if elapsed > 0.95 { precondition(abs(y)<0.001) }
            }
            if pose.sample.opening == 1 { opened = true }
            if opened && pose.sample.opening == 0 { closed = true }
        }
        precondition(elapsed > 0.98 && opened && closed && highest > 0)
        precondition(world.player.activity == .onFoot && world.driverPose == nil)
        precondition(distance(world.player.position,stance)<0.001 && world.physics.ride(for:car.id) == nil)
        world.player.position = rightStance
        _ = world.tick(Intent(interact:true),dt:dt)
        precondition(world.carTransition?.side == .right && world.occupiedCar == nil)
        var passengerOpened = false
        for _ in 0..<240 {
            guard world.carTransition != nil else { break }
            if let pose = world.driverPose {
                precondition(pose.side == .right && pose.direction == .entry)
                precondition(abs(shortAngle(world.player.yaw-car.yaw + .pi/2))<0.001)
                if pose.sample.opening == 1 { passengerOpened = true }
            }
            _ = world.tick(Intent(),dt:dt)
        }
        precondition(passengerOpened && world.occupiedCar == car.id)
        precondition(world.driverPose?.sample == tracks[.left]!.seat)
        world.cars.append(Car(id:"left-blocker",position:stance,style:1))
        _ = world.tick(Intent(interact:true),dt:dt)
        precondition(world.carTransition?.side == .right && world.carTransition?.direction == .exit)
        for _ in 0..<210 {
            guard world.carTransition != nil else { break }
            _ = world.tick(Intent(),dt:dt)
        }
        precondition(world.player.activity == .onFoot && world.driverPose == nil)
        precondition(distance(world.player.position,rightStance)<0.001)
        print("PASS: Passenger-side entry reaches the driver's seat and provides an exit when the left door is blocked.")
        print("PASS: Driver exits through the hinged door and the unloaded suspension settles.")
        print("PASS: stationary and moving jumps land once, retain collision and preserve the photo shutter.")
    }

    private static func checkCoast(_ missions: Data) throws {
        let w = try World(content:missions)
        for route in w.city.routes.walks {
            precondition(route.allSatisfy { w.clear($0,radius:0.38) })
        }
        let use = Intent(interact:true)
        func step(_ intent:Intent,_ times:Int = 1) {
            for _ in 0..<times { _ = w.tick(intent,dt:1/30) }
        }
        precondition(!w.canRest && !w.swimming)
        w.player.position = HarborRunway.start + HarborRunway.along*15
        precondition(w.canRest)
        step(use)
        precondition(w.resting)
        step(Intent(move:[0,1]))
        precondition(!w.resting)
        w.player.position = [2700,0]
        w.cameraYaw = 0
        step(Intent(jump:true))
        precondition(w.player.jump == nil && w.swimming)
        step(Intent(move:[1,0]),90)
        precondition(abs(w.player.position.x-2706)<0.02 && w.swimming)
        precondition(!w.clear([2700,0],radius:1) && !w.canRest)
        print("PASS: dry foot patrols, mapped sand, swimming and submerged driving exclusion.")
    }
}
