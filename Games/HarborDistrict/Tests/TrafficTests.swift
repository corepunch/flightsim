import Foundation
@testable import HarborSimulation

enum TrafficTests {
    private static func checkBus(_ start: Car, dt: Float) {
        let physics = CarPhysics()
        var vehicles = [start]
        let stops = start.bus!.stops
        precondition(stops.count == 3)
        for stop in stops {
            precondition(stop.reserves([stop.sign.x,stop.sign.y,bearing(stop.direction)]))
        }
        var arrivals = 0, paused = 0, opened = false
        for _ in 0..<3800 {
            let previous = vehicles[0]
            physics.step(&vehicles,dt:dt) {
                $0.trafficControls(dt:dt,player:[100,100],cars:[])
            }
            let car = vehicles[0], run = car.bus!
            if run.dwell > 0 {
                precondition(car.speed == 0 && car.position == previous.position)
                if paused == 0 {
                    precondition(run.next == arrivals%stops.count)
                    let delta = stops[run.next].sign-car.worldPoint(car.model.hinge+[0,0.5])
                    precondition(abs(dot(delta,forward(car.yaw)))<0.2 && length(delta)<4)
                    arrivals += 1
                }
                paused += 1
                opened = opened || run.opening == 1
            } else {
                precondition(run.opening == 0)
                if paused>0 {
                    precondition(opened && abs(Float(paused)*dt-BusRun.duration)<2*dt)
                    paused = 0
                    opened = false
                }
                if arrivals>stops.count && car.speed>0 { return }
            }
        }
        preconditionFailure("Incomplete bus circuit: \(start.id), \(arrivals) stops")
    }

    static func check(shard: Int,count: Int) throws {
        if shard==0 {
            let parked = Car(id:"curb",position:.zero,style:2)
            var moving = Car(id:"passing",position:[2.25,0],style:3)
            precondition(!moving.overlaps(parked))
            moving.position = [0,4.6]
            precondition(moving.overlaps(parked))
            moving.position = [2.5,0]
            moving.yaw = .pi/2
            precondition(moving.overlaps(parked) && parked.overlaps(moving))
            moving.position = [parked.model.halfSize.x+moving.model.halfSize.y+0.15,0]
            precondition(!moving.overlaps(parked))
        }
        let data = try HarborData.missions()
        let world = try World(content:data)
        let dt: Float = 1/30
        let physics = CarPhysics()
        let moving = world.cars.filter { $0.flow != nil }
        precondition(!moving.isEmpty)
        for car in moving {
            guard case .patrol(let path) = car.objective, let flow = path.flow else { preconditionFailure() }
            precondition(path.route == world.city.routes.flows[flow].points)
            precondition(world.city.contains(car.position,margin:0))
        }
        // Open through routes terminate at the map boundary. Use a closed
        // circular fixture for a complete lap and repeated bus stops.
        let route = (0..<64).map { forward(Float($0)*Float.pi/32)*32 }
        let nose = normalize(route[1]-route[0])
        let models = try CarModel.buses(in:HarborData.dataDirectory().appendingPathComponent("Vehicles"))
        for (i,model) in models.enumerated() where i%count == shard {
            let run = try BusRun(route:route,signs:[8,28,48].map { route[$0]*0.92 },model:model)
            checkBus(Car(id:model.id,position:route[0]+nose*model.rearOffset,yaw:bearing(nose),
                         style:i,model:model,objective:.patrol(Patrol(route:route,speed:8.5,next:1)),bus:run),dt:dt)
        }
        let starts = [Car(id:"lap",position:route[0]+nose*CarModel.sedan.rearOffset,yaw:bearing(nose),
                          style:shard,objective:.patrol(Patrol(route:route,speed:8+Float(shard),next:1)))]

        struct Lap {
            let start: Car
            var remaining: Int
            var heading: Float = 0
            var peak: Float = 0
        }
        var laps = starts.map { car -> Lap in
            guard case .patrol(let patrol) = car.objective else { preconditionFailure() }
            let metres = zip(patrol.route,patrol.route.dropFirst()).reduce(Float(0)) { $0 + distance($1.0,$1.1) }
            return Lap(start:car,remaining:Int(metres*10))
        }
        var running = starts
        while !running.isEmpty {
            let before = running
            physics.step(&running,dt:dt) {
                $0.trafficControls(dt:dt,player:[100,100],cars:[])
            }
            for i in running.indices.reversed() {
                let previous = before[i], car = running[i]
                let turn = shortAngle(car.yaw-previous.yaw)
                laps[i].heading += turn
                laps[i].peak = max(laps[i].peak,car.speed)
                laps[i].remaining -= 1
                precondition(car.speed > 0 && abs(car.speed-previous.speed) < 4*dt,"speed \(car.id) \(car.position) \(car.speed) from \(previous.speed)")
                precondition(abs(car.steering-previous.steering) <= 1.51*dt)
                precondition(abs(turn) < 1.2*dt && abs(turn)*car.speed < 5*dt,"Turn too fast \(car.id) \(car.position) @ \(car.speed) / \(turn/dt)")
                precondition(abs(length(car.position)-32)<1.04,"Traffic left its lane")
                let lap = laps[i]
                if abs(lap.heading) >= 2 * .pi - 0.01 && distance(car.position,lap.start.position) < 3 {
                    precondition(lap.peak > 7)
                    laps.remove(at:i)
                    running.remove(at:i)
                } else {
                    precondition(lap.remaining > 0,"Traffic failed to complete a lap \(car.id) \(car.position) \(lap.heading) \(lap.peak)")
                }
            }
        }

        for start in starts {
            guard case .patrol(let patrol) = start.objective else { preconditionFailure() }
            var car = start
            func drive(_ player: Vec) {
                var cars = [car]
                physics.step(&cars,dt:dt) { $0.trafficControls(dt:dt,player:player,cars:[]) }
                car = cars[0]
            }
            // Test straight-line stopping independent of where the curved route starts.
            var straight = start
            straight.objective = .patrol(Patrol(route:[start.position,start.position+forward(start.yaw)*70],
                                                 speed:patrol.speed,next:1))
            car = straight
            let crossing = car.position + forward(car.yaw)*24
            var braking = false
            for _ in 0..<240 {
                let previous = car.speed
                drive(crossing)
                if car.speed < previous { braking = true }
                precondition(abs(car.speed-previous) <= 7.51*dt && car.speed >= 0,"speed \(car.speed) from \(previous) at \(distance(crossing,car.position))")
            }
            let clearance = distance(crossing,car.position)-max(2.4,car.model.halfSize.y)
            precondition(braking && car.speed == 0 && (1.5...1.7).contains(clearance),"stopped at \(distance(crossing,car.position)) speed \(car.speed)")
            let stopped = car
            drive(crossing)
            precondition(car.position == stopped.position && car.yaw == stopped.yaw)
            drive(start.position)
            precondition(car.speed > 0 && car.speed < 3*dt && car.position != stopped.position)

            car = straight
            car.speed = 8
            let cutIn = car.position + forward(car.yaw)*4
            drive(cutIn)
            precondition(car.speed > 7 && car.speed < 8,"Late obstacle skipped braking")
            for _ in 0..<12 { drive(cutIn) }
            precondition(car.speed == 0 && distance(car.position,cutIn) > 2.6,"Bumper passed through player")
        }
        print("PASS: traffic group \(shard+1) steers through full laps, brakes to a standstill and pulls away.")
    }
}
