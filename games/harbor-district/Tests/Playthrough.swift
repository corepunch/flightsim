import Foundation
@testable import HarborSimulation

struct Playthrough {
    private static func checkCorner() {
        let physics = CarPhysics(), dt: Float = 1/60
        let driver = CarPhysics.Driver(carID:"sedan",seat:CarModel.sedan.seat,sittingDown:false)
        var cars = [Car(id:"sedan",position:.zero,speed:21,style:0)]
        func rear(_ car: Car) -> Vec { car.position-forward(car.yaw)*car.model.rearOffset }
        var slide: Float = 0
        // Hold W+D into the intersection, then release D and keep driving.
        for _ in 0..<90 where cars[0].yaw < .pi/2 {
            let before = rear(cars[0])
            physics.step(&cars,dt:dt,driver:driver) { $0.drive(Intent(move:[1,0],gas:1),dt:dt) }
            let nose = forward(cars[0].yaw)
            slide = max(slide,dot(rear(cars[0])-before,Vec(nose.y,-nose.x))/dt)
        }
        let turn = cars[0]
        precondition(turn.yaw >= .pi/2 && turn.position.x > 5 && -turn.position.y < 16)
        precondition(slide > 0.6 && turn.speed > 10)
        for _ in 0..<30 {
            physics.step(&cars,dt:dt,driver:driver) { $0.drive(Intent(gas:1),dt:dt) }
        }
        precondition(cars[0].steering == 0 && abs(cars[0].yaw-turn.yaw) < 0.35)
    }

    private static func checkSuspension() {
        let physics = CarPhysics()
        var cars = [Car(id:"sedan",position:.zero,style:0)]
        let dt: Float = 1/60
        func run(_ intent: Intent, _ ticks: Int) -> simd_float4x4 {
            for _ in 0..<ticks {
                physics.step(&cars,dt:dt) { $0.drive(intent,dt:dt) }
            }
            let ride = physics.ride(for:"sedan")!
            precondition(ride.wheels.count == 4)
            for hub in ride.wheels { precondition(abs(hub.columns.3.y-CarModel.sedan.radius) < 0.01) }
            return ride.body
        }
        let launch = run(Intent(gas:1),40)
        precondition(cars[0].speed > 6 && launch.columns.2.y < -0.02)
        let turn = run(Intent(move:[1,0],gas:1),24)
        precondition(cars[0].yaw > 0 && turn.columns.0.y > 0.003)
        let brake = run(Intent(brake:1),24)
        precondition(cars[0].speed > 0 && brake.columns.2.y > 0.02)
        let parked = run(Intent(),240)
        precondition(cars[0].speed == 0 && abs(parked.columns.2.y) < 0.004 && abs(parked.columns.0.y) < 0.004)
        let reverse = run(Intent(brake:1),30)
        precondition(cars[0].speed < -2 && reverse.columns.2.y > 0.005)
    }

    private static func checkDamage() throws {
        var hood = CarDamage()
        hood.strike(at:[-0.8,-2.4],normal:[0,1],deltaSpeed:22,model:.sedan)
        precondition(hood[.leftFront] == 7 && hood.hood == 6)
        hood.strike(at:[0,-2.4],normal:[0,1],deltaSpeed:22,model:.sedan)
        precondition(hood[.nose] == 6 && hood.hood == 6)
        hood.strike(at:[0,-2.4],normal:[0,1],deltaSpeed:5,model:.sedan)
        precondition(hood.hood == 6)
        hood.strike(at:[0,-2.4],normal:[0,1],deltaSpeed:12,model:.sedan)
        precondition(hood.hood == 7)

        var damage = CarDamage()
        let hits: [(Vec,CarDamage.Zone)] = [
            ([0,-2.4],.nose), ([-0.8,-2.4],.leftFront), ([0.8,-2.4],.rightFront),
            ([0,2.4],.tail), ([-0.8,2.4],.leftRear), ([0.8,2.4],.rightRear),
            ([-1,-0.4],.frontLeftDoor), ([1,-0.4],.frontRightDoor),
            ([-1,0.6],.rearLeftDoor), ([1,0.6],.rearRightDoor)
        ]
        for (index,hit) in hits.enumerated() {
            let (point,zone) = hit
            let normal: Vec = abs(point.y)>2 ? [0,1] : [1,0]
            damage.strike(at:point,normal:normal,deltaSpeed:4.5,model:.sedan)
            precondition(damage[zone] == 2 && zone.rawValue == index*3)
            for _ in 0..<2 { damage.strike(at:point,normal:normal,deltaSpeed:13,model:.sedan) }
            precondition(damage[zone] == 7)
        }
        precondition(damage.driverDoorGone && damage.hood == 7 && MemoryLayout<CarDamage>.size == 4)
        let bytes = try JSONEncoder().encode(damage)
        precondition(String(decoding:bytes,as:UTF8.self) == "1073741823")
        let restored = try JSONDecoder().decode(CarDamage.self,from:bytes)
        precondition(restored == damage && restored.roof == 0)
        damage.strikeRoof(deltaSpeed:2)
        precondition(damage == restored)
        damage.strikeRoof(deltaSpeed:3)
        precondition(damage.roof == 1 && damage[.rearRightDoor] == 7)
        for _ in 0..<2 { damage.strikeRoof(deltaSpeed:10) }
        precondition(damage.rawValue == UInt32.max)
        let total = try JSONDecoder().decode(CarDamage.self,from:JSONEncoder().encode(damage))
        precondition(total == damage)
    }

    private static func checkImpacts(_ data: Data) throws {
        try checkDamage()
        let world = try World(content:data)
        let dt: Float = 1/60
        // Stream the test block before installing the controlled traffic.
        let start = Vec(-120,62)
        world.player.position = start
        _ = world.tick(Intent(),dt:dt)
        world.npcs.removeAll()
        let parked = Car(id:"sedan",position:start,style:1)
        let lane = forward(parked.yaw)
        let approach = parked.position-lane*7
        world.cars = [Car(id:"kuruma",position:approach,yaw:parked.yaw,style:0),parked]
        world.player.enter(.driving("kuruma"),at:approach)
        for _ in 0..<72 { _ = world.tick(Intent(gas:1),dt:dt) }
        let pushed = dot(world.cars[1].position-parked.position,lane)
        precondition(pushed>1 && world.cars.allSatisfy { $0.speed>1 })

        let span = 2*parked.model.halfSize.y
        func drive(_ yaw: Float, parked: Vec) {
            world.cars = [Car(id:"kuruma",position:start,yaw:yaw,speed:14,style:0),
                          Car(id:"sedan",position:start+parked,style:1)]
            world.player.enter(.driving("kuruma"),at:start)
        }
        drive(0,parked:[0,-span-0.1])
        for _ in 0..<4 {
            _ = world.tick(Intent(),dt:dt)
            if world.cars[1].speed > 0 { break }
        }
        let damage = world.cars.map(\.damage)
        precondition(damage[0][.nose] >= 4 && damage[1][.tail] >= 4 && damage[1].hood == 0)
        let speeds = world.cars.map(\.speed)
        precondition(speeds[0]>5 && speeds[1]>speeds[0])
        precondition(abs(1570*speeds[0]+1450*speeds[1]-1570*14)<200)
        var lift: Float = 0
        for _ in 0..<18 {
            _ = world.tick(Intent(),dt:dt)
            let body = world.physics.ride(for:"kuruma")!.body
            lift = max(lift,(body * SIMD4<Float>(0,0,CarModel.sedan.rearOffset,1)).y)
        }
        precondition(lift > 0.025 && start.y-world.cars[1].position.y > 6.5)
        for _ in 0..<150 { _ = world.tick(Intent(),dt:dt) }
        precondition(abs(world.cars[0].position.x-start.x)<0.1)
        precondition(world.cars.map(\.damage) == damage)
        precondition(world.cars[1].speed == 0 && world.physics.ride(for:"sedan") == nil)

        drive(0,parked:[0,-span-0.02])
        world.cars[0].speed = 2
        for _ in 0..<8 { _ = world.tick(Intent(),dt:dt) }
        precondition(world.cars.allSatisfy { $0.damage.rawValue == 0 })
        precondition(world.cars[0].speed>0.3 && start.y-world.cars[1].position.y>span+0.06)

        drive(0,parked:[0,-span-0.1])
        world.cars.append(Car(id:"third",position:start-[0,2*span+0.4],style:2))
        for _ in 0..<6 { _ = world.tick(Intent(),dt:dt) }
        precondition(world.cars[2].speed > 2 && start.y-world.cars[2].position.y > 2*span+0.4)

        drive(0.06,parked:[2.04,-1.8])
        for _ in 0..<16 { _ = world.tick(Intent(),dt:dt) }
        precondition(world.cars[0].speed > 12 && start.y-world.cars[0].position.y > 3.2)
        precondition(!world.cars[0].overlaps(world.cars[1]))
        precondition(world.cars[1].position.x > start.x+2.05)

        // The moving car faces east and strikes the driver's side.
        // A broadside shove has almost no signed speed along the victim's nose.
        drive(.pi/2,parked:[span/2+parked.model.halfSize.x+0.1,0.4])
        world.cars[0].speed = 22
        for _ in 0..<4 { _ = world.tick(Intent(),dt:dt) }
        precondition(world.cars[0].damage.hood == 6 && world.cars[1].damage.driverDoorGone)
        precondition(world.cars[1].damage[.frontRightDoor] == 0)

        drive(0,parked:[0,span+0.1])
        let route = Patrol(route:[start+[0,20],start-[0,40],start+[40,0]],speed:12,next:1)
        world.cars[0].speed = 3
        world.cars[1].speed = 12
        world.cars[1].objective = .patrol(route)
        for _ in 0..<4 { _ = world.tick(Intent(),dt:dt) }
        precondition(world.cars[0].speed > 6 && world.cars[1].speed > 5)

        // Let oncoming traffic catch the driver's front corner. Check
        // that the cars are still close when the driver selects reverse.
        let crossing = start+Vec(-0.65,-span-0.35)
        let heading: Float = 0.4 - .pi
        let travel = forward(heading)
        let path = Patrol(route:[crossing-travel*10,crossing+travel*30,start+[20,0]],speed:6,next:1)
        world.cars = [Car(id:"kuruma",position:start,speed:5,style:0),
                      Car(id:"crossing",position:crossing,yaw:heading,speed:3,style:1,objective:.patrol(path))]
        world.player.enter(.driving("kuruma"),at:start)
        for _ in 0..<90 { _ = world.tick(Intent(),dt:dt) }
        let stopped = world.cars[0]
        precondition(abs(stopped.speed)<0.35 && stopped.overlaps(world.cars[1],margin:0.15))
        for _ in 0..<60 { _ = world.tick(Intent(brake:1),dt:dt) }
        let away = dot(stopped.position-world.cars[0].position,forward(stopped.yaw))
        precondition(away>1.5 && world.cars[0].speed < -2 && !world.cars[0].overlaps(world.cars[1]))
        print("PASS: parked car push, suspension lift, chain impacts, sideswipes and reversing clear of traffic.")
    }

    static func check() throws {
        checkCorner()
        checkSuspension()
        let data = try HarborData.missions()
        try checkImpacts(data)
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
        func enterCar() {
            step(Intent(interact:true))
            expect(world.carTransition != nil && world.occupiedCar == nil,"Missing approach")
            for _ in 0..<420 {
                if world.carTransition == nil { break }
                step()
            }
            expect(world.carTransition == nil && world.occupiedCar != nil,"Entry stalled")
        }
        func exitCar() {
            step(Intent(interact:true))
            expect(world.carTransition?.direction == .exit,"Missing driver exit")
            for _ in 0..<150 {
                if world.carTransition == nil { break }
                step()
            }
            expect(world.occupiedCar == nil && world.carTransition == nil,"Exit stalled")
        }
        @discardableResult
        func drive(_ goal:Vec, maxSpeed:Float = 11) -> Bool {
            for _ in 0..<2400 {
                guard let car = world.currentCar else { expect(false,"Lost current car"); return false }
                let v = goal-car.position, d = length(v)
                if d < 0.95 && abs(car.speed) < 1 { return true }
                let err = shortAngle(bearing(v)-car.yaw)
                let reverse = abs(err) > 1.65
                let turnError = reverse ? shortAngle(err - .pi) : err
                let speedGoal = min(reverse ? 7 : maxSpeed,max(0.65,d*1.6))*max(0.44,1-abs(turnError)*0.45)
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
        expect(world.missions.mission == nil,"The default city must start in free roam")
        world.cars = [Car(id:"parked-0",position:[-120.0,62],style:1)]
        let start = world.cars[0].position
        world.player.position = start+Vec(-2,0)
        world.npcs = [Pedestrian(id:"rider",position:start+Vec(-3,0),appearance:.local)]
        let trip = Data("""
        [{"id":"trip","title":"Trip","steps":[
          {"kind":"drive","target":"parked-0","objective":"Get in","boardOnComplete":"rider"},
          {"kind":"arrive","objective":"Stop","zone":[-120.0,52],"radius":2,"requireVehicle":true,"requirePassenger":"rider","stop":true},
          {"kind":"arrive","objective":"Drop off","showPrompt":true,"zone":[-120.0,45],"radius":2,"requireVehicle":true,"requirePassenger":"rider","dropOnComplete":"rider","stop":true}
        ]}]
        """.utf8)
        try world.installQuestPack(trip)
        enterCar()
        expect(world.occupiedCar == "parked-0" && world.ridersInCurrentCar == ["rider"],"Car or passenger did not board")
        expect(world.player.gait == .idle,"Driver retained on-foot gait")
        drive([-120.0,52])
        expect(world.npcs[0].position == world.player.position && world.npcs[0].gait == .idle,"Rider left behind")
        expect(world.missions.stepIndex == 2,"Stop missed")
        drive([-120.0,45])
        expect(world.missions.mission == nil && world.npcs[0].activity == .onFoot,"Passenger did not leave")
        exitCar()
        expect(world.physics.ride(for:"parked-0") == nil,"Parked car retained driver load")
        step(Intent(togglePhoto:true))
        expect(world.photoMode,"Free-roam photo mode did not start")
        expect(world.tick(Intent(shutter:true),dt:dt).photoTaken,"Shutter did not trigger")
        step(Intent(togglePhoto:true))
        enterCar()
        expect(world.occupiedCar == "parked-0","Could not access car after the mission")
        exitCar()

        var log = MissionLog(definitions:try decodeMissions(trip,actors:["rider"],cars:["parked-0"]))
        expect(log.prompt(at:0) == nil,"The opening step showed an instruction")
        expect(!log.record(.entered("sedan"),at:1),"Wrong car advanced the mission")
        expect(log.record(.entered("parked-0"),at:2),"Correct car failed validation")
        expect(!log.record(.positioned(Vec(-120.0,52),inVehicle:true,speed:14,passengers:["rider"]),at:3),"Drove through a required stop")
        expect(!log.record(.positioned(Vec(-120.0,52),inVehicle:true,speed:0,passengers:[]),at:4),"Missing passenger was accepted")
        expect(!log.record(.positioned(Vec(-120.0,52),inVehicle:false,speed:0,passengers:["rider"]),at:5),"On-foot arrival was accepted")
        expect(log.prompt(at:5) == nil,"An unmarked step showed an instruction")
        expect(log.record(.positioned(Vec(-120.0,52),inVehicle:true,speed:0,passengers:["rider"]),at:6),"Stopped arrival was rejected")
        expect(log.prompt(at:6) == log.step?.objective && log.prompt(at:9.9) != nil,"The marked final step did not show an instruction")
        expect(log.prompt(at:10) == nil && log.stepIndex == 2,"The instruction outlasted its four seconds or expiry advanced the mission")
        expect(log.record(.positioned(Vec(-120.0,45),inVehicle:true,speed:0,passengers:["rider"]),at:9),"Final arrival was rejected")
        expect(log.prompt(at:9) == nil,"An instruction lingered after the mission ended")
        let cameraQuest = Data(#"[{"id":"photo","title":"Photo","steps":[{"kind":"photo","target":"misty","objective":"Frame Misty"}]}]"#.utf8)
        let photoWorld = try World(content:data)
        photoWorld.npcs = [Pedestrian(id:"misty",position:[-120.0,55],appearance:.woman)]
        try photoWorld.installQuestPack(cameraQuest)
        do {
            try photoWorld.installQuestPack(cameraQuest)
            expect(false,"Duplicate quest IDs were accepted")
        } catch { }
        expect(photoWorld.missions.mission?.id == "photo","Invalid pack replaced the quest")
        photoWorld.player.position = .zero
        _ = photoWorld.tick(Intent(),dt:dt)
        expect(photoWorld.target == Vec(-120.0,55),"Streaming discarded a quest contact")
        photoWorld.player.position = start
        photoWorld.photoMode = true
        photoWorld.cameraYaw = bearing(photoWorld.npcs[0].position-photoWorld.player.position)
        let aspectWrongDirection = photoWorld.cameraYaw + .pi
        expect(photoWorld.photoTargets(aspect:16/9).contains("misty"),"Centered target was rejected")
        photoWorld.cameraYaw = aspectWrongDirection
        expect(!photoWorld.photoTargets(aspect:16/9).contains("misty"),"Target behind camera was accepted")
        _ = photoWorld.tick(Intent(shutter:true),dt:dt)
        expect(photoWorld.missions.mission != nil,"Bad photo passed quest")
        photoWorld.cameraYaw -= .pi
        _ = photoWorld.tick(Intent(shutter:true),dt:dt)
        expect(photoWorld.missions.mission == nil,"Good photo did not complete the quest")
        print("PASS: free roam, passenger stops, re-entry and photo quest.")
    }
}
