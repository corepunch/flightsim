import Foundation

func length(_ v: Vec) -> Float { sqrt(v.x*v.x + v.y*v.y) }
func distance(_ a: Vec, _ b: Vec) -> Float { length(a-b) }
func dot(_ a: Vec, _ b: Vec) -> Float { a.x*b.x+a.y*b.y }
func forward(_ yaw: Float) -> Vec { Vec(sin(yaw), -cos(yaw)) }
func bearing(_ v: Vec) -> Float { atan2(v.x, -v.y) }
func clamp(_ x: Float, _ low: Float, _ high: Float) -> Float { min(high, max(low, x)) }
func shortAngle(_ a: Float) -> Float { atan2(sin(a),cos(a)) }

/// A shutter opens for an aligned car, or someone walking up to the door.
/// Keep the bay open while occupied, including when backing out.
struct GarageGate {
    let bay: DistrictLayout.Garage
    let floor: Float
    private(set) var lift: Float = 0
    private var hold: Float = 0
    var clearance: Float { (bay.lintel-floor)*lift }

    init(_ bay: DistrictLayout.Garage, floor: Float) {
        self.bay = bay
        self.floor = floor
    }

    func admits(_ model: CarModel) -> Bool {
        !bay.restricted && model.height <= (bay.maxHeight ?? .infinity)
    }

    private func senses(_ car: Car) -> Bool {
        let offset = car.position-bay.center
        let depth = dot(offset,bay.inward)
        guard (depth>=0 || admits(car.model)), depth >= -12, depth <= bay.depth else { return false }
        let side = abs(dot(offset,bay.across))
        let half = car.model.halfSize
        let facing = dot(forward(car.yaw),bay.inward)
        if abs(depth) <= half.y*abs(facing)+half.x+0.25 && side < bay.width/2+half.x { return true }
        // A car reversing away can stop on the opposite side of a narrow
        // street while still facing the garage. Let the shutter close.
        let approaching = abs(facing)>0.7 && (depth > -5 || facing*car.speed>0.1)
        return side < bay.width/2 && (depth >= 0 || approaching)
    }

    mutating func update(cars: [Car], pedestrian: Vec?, dt: Float) {
        let walking = !bay.restricted && (pedestrian.map { p in
            let offset = p-bay.center
            return abs(dot(offset,bay.across)) < bay.width/2 &&
                (-1.3...bay.depth).contains(dot(offset,bay.inward))
        } ?? false)
        hold = walking || cars.contains(where:senses) ? 1.5 : max(0,hold-dt)
        lift = clamp(lift + (hold>0 ? dt/1.35 : -dt/2),0,1)
    }

    func blocks(_ point: Vec, radius: Float) -> Bool {
        let offset = point-bay.center
        return clearance<1.95 && abs(dot(offset,bay.inward)) < radius+0.07 &&
            abs(dot(offset,bay.across)) < bay.width/2+radius
    }
}

/// Cars and pedestrians can follow a route. An interruption leaves the
/// current waypoint intact until the actor is free to move again.
enum RouteObjective: Equatable {
    case wait
    case patrol(Patrol)
}

enum Appearance: String, CaseIterable {
    case player, street, woman, local
}

/// A person's activity gates locomotion. Neither the camera nor the available
/// animation clips can change what the simulation says the person is doing.
struct Pedestrian {
    enum Activity: Equatable {
        case onFoot, driving(String), riding(String)
    }
    enum Gait {
        case idle, walk, run

        func moving(at speed: Float) -> Self {
            let metres = abs(speed)
            if metres < (self == .idle ? 0.24 : 0.13) { return .idle }
            if metres > (self == .run ? 2.1 : 2.4) { return .run }
            return .walk
        }
    }

    struct Reaction: Equatable {
        enum Kind: Equatable { case bumped, talking }

        let kind: Kind
        var elapsed: Float
        let duration: Float

        var isComplete: Bool { elapsed >= duration }
    }

    /// The player can steer throughout the jump. Takeoff and recovery stay
    /// grounded, and the renderer samples the pose on this same clock.
    struct Jump {
        static let duration: Float = 0.9
        var elapsed: Float = 0
        var progress: Float { elapsed / Self.duration }
        var height: Float {
            let flight = clamp((elapsed - 1/6) / 0.5, 0, 1)
            return 4 * 0.4 * flight * (1 - flight)
        }
    }

    struct Swing {
        static let contact: Float = 0.14
        static let duration: Float = 0.39
        var age: Float = 0
        var extensionRatio: Float {
            let t = age<Self.contact ? age/Self.contact : (Self.duration-age)/(Self.duration-Self.contact)
            return t*t*(3-2*t)
        }
    }

    var swing: Swing?
    let id: String
    var position: Vec
    var yaw: Float = 0
    let appearance: Appearance
    var objective: RouteObjective = .wait
    private var restingYaw: Float?
    private var touchingPlayer = false
    private(set) var reaction: Reaction?
    private(set) var jump: Jump?
    private(set) var activity: Activity = .onFoot
    private(set) var gait: Gait = .idle
    var speed: Float = 0 {
        didSet { gait = activity == .onFoot ? gait.moving(at:speed) : .idle }
    }

    init(id: String, position: Vec, yaw: Float = 0, appearance: Appearance) {
        self.id = id
        self.position = position
        self.yaw = yaw
        self.appearance = appearance
    }

    mutating func enter(_ next: Activity, at point: Vec) {
        activity = next
        position = point
        speed = 0
        reaction = nil
        restingYaw = nil
        jump = nil
        swing = nil
        touchingPlayer = false
    }

    mutating func advanceJump(pressed: Bool, dt: Float) {
        guard activity == .onFoot else { return }
        if pressed && jump == nil { jump = Jump() }
        guard var current = jump else { return }
        current.elapsed += dt
        jump = current.elapsed >= Jump.duration ? nil : current
    }

    mutating func patrol(_ path: Patrol) {
        objective = .patrol(path)
        yaw = bearing(path.route[path.next]-position)
    }

    mutating func turn(toward target: Float, dt: Float) {
        let limit = 5 * dt
        yaw = shortAngle(yaw + clamp(shortAngle(target-yaw),-limit,limit))
    }

    mutating func react(_ kind: Reaction.Kind) {
        guard activity == .onFoot, kind == .talking || reaction == nil else { return }
        let duration: Float = kind == .bumped ? 0.8 : 1.15
        if objective == .wait && restingYaw == nil { restingYaw = yaw }
        reaction = Reaction(kind:kind,elapsed:0,duration:duration)
        speed = 0
    }

    mutating func advanceReaction(dt: Float, facing point: Vec) -> Bool {
        guard var current = reaction, activity == .onFoot else { reaction = nil; return false }
        current.elapsed = min(current.duration,current.elapsed+dt)
        if current.isComplete { reaction = nil; return false }
        if distance(position,point) > 0.001 { turn(toward:bearing(point-position),dt:dt) }
        reaction = current
        speed = 0
        return true
    }

    mutating func followObjective(dt: Float, time: Float = 0) {
        guard activity == .onFoot, reaction == nil, dt > 0 else { return }
        guard case .patrol(var path) = objective else {
            if let restingYaw {
                turn(toward:restingYaw,dt:dt)
                if abs(shortAngle(restingYaw-yaw)) < 0.001 { self.restingYaw = nil }
            }
            return
        }
        // Start the turn a stride early. Keep feet planted when the next
        // destination is behind us, then walk in the direction we face.
        if distance(position,path.route[path.next]) < path.speed * 0.25 {
            path.advance()
            objective = .patrol(path)
        }
        let delta = path.route[path.next]-position
        let remaining = length(delta)
        guard remaining > 0 else { speed = 0; return }
        turn(toward:bearing(delta),dt:dt)
        if let crossing = path.crossing, path.waiting {
            guard crossing.aspect(stage:-1,at:time) == .walk else { speed = 0; return }
            path.waiting = false
            objective = .patrol(path)
        }
        let direction = forward(yaw)
        speed = min(remaining/dt,path.speed) * max(0,dot(direction,delta/remaining))
        position += direction * speed * dt
    }

    mutating func update(dt: Float, near player: Pedestrian, time: Float = 0) {
        guard activity == .onFoot else { return }
        if !advanceReaction(dt:dt,facing:player.position) { followObjective(dt:dt,time:time) }
        let contact = player.activity == .onFoot && distance(position,player.position) < 1.05
        if contact && !touchingPlayer && player.gait == .run { react(.bumped) }
        touchingPlayer = contact
    }
}

/// The same fitted body dimensions drive steering, contact and the entry animation.
struct CarModel: Decodable {
    let id: String
    let centers: [SIMD3<Float>]
    let radius: Float
    let halfSize: Vec
    let seat: SIMD3<Float>
    let hinge: Vec
    let height: Float

    var rearOffset: Float { centers[2].z }
    var wheelbase: Float { rearOffset-centers[0].z }
    var lift: Float { seat.y-Self.sedan.seat.y }

    static let sedan = CarModel(id:"harbor-panel-sedan",
        centers:[[-0.8,0.34,-1.32],[0.8,0.34,-1.32],[-0.8,0.34,1.24],[0.8,0.34,1.24]],
        radius:0.34,halfSize:[0.95,2.536],seat:[-0.405,0.70,0.06],hinge:[-0.898,-0.89],height:1.44055)

    static func lineup(in directory: URL) throws -> [CarModel] {
        let data = try Data(contentsOf:directory.appendingPathComponent("Lineup/fleet.json"))
        let models = try JSONDecoder().decode([CarModel].self,from:data)
        guard !models.isEmpty, Set(models.map(\.id)).count == models.count,
              models.allSatisfy({ model in
                  !model.id.isEmpty && model.id.allSatisfy { $0.isLetter } &&
                  model.height.isFinite && model.height>0 && model.centers.count==4 && model.centers.allSatisfy { $0.y==model.radius } &&
                  (0.25...0.45).contains(model.radius) && (2...3.25).contains(model.wheelbase) &&
                  (0.8...1.1).contains(model.halfSize.x) && (1.7...2.8).contains(model.halfSize.y) &&
                  abs(model.seat.x)<0.6 && abs(model.seat.z)<1.4 && abs(model.lift)<0.4 &&
                  length(model.hinge)<2.6
              }) else { throw CocoaError(.fileReadCorruptFile) }
        return models + [.sedan]
    }
}

struct Car {
    let id: String
    var position: Vec
    var yaw: Float = 0
    var speed: Float = 0
    let style: Int
    private(set) var model: CarModel = .sedan
    var objective: RouteObjective = .wait
    private(set) var steering: Float = 0
    var travelHeight: Float?
    var bus: BusRun?
    var damage = CarDamage()

    /// Include enough room to wake parked cars before either bumper
    /// reaches them. SceneKit resolves the actual contact.
    func overlaps(_ other: Car, margin: Float = 0) -> Bool {
        let delta = other.position-position
        let reach = length(model.halfSize)+length(other.model.halfSize)+margin
        guard dot(delta,delta)<reach*reach else { return false }
        let a = forward(yaw), b = forward(other.yaw)
        let cosine = abs(dot(a,b)), sine = abs(dot(Vec(-a.y,a.x),b))
        func intersects(on axis: Vec, own: Vec, other: Vec) -> Bool {
            let along = own.y + other.y*cosine + other.x*sine
            let across = own.x + other.x*cosine + other.y*sine
            return abs(dot(delta,axis))<along+margin && abs(dot(delta,Vec(-axis.y,axis.x)))<across+margin
        }
        return intersects(on:a,own:model.halfSize,other:other.model.halfSize) &&
               intersects(on:b,own:other.model.halfSize,other:model.halfSize)
    }

    mutating func drive(_ input: Intent, dt: Float) -> CarControls {
        let lock = 0.60 / (1 + speed*speed*0.0035)
        let target = clamp(input.move.x,-1,1)*lock
        steering += clamp(target-steering,-3.6*dt,3.6*dt)
        let gas = clamp(input.gas,0,1), pedal = clamp(input.brake,0,1)
        let brake = speed > 0.35 ? pedal : speed < -0.35 ? gas : 0
        // Ease off power as the wheels approach full lock. Holding the gas
        // through a corner should leave the tires room to scrub off speed.
        let corner = clamp((abs(steering)/lock-0.4)/0.6,0,1)
        let drive = brake > 0 ? 0 : gas*12.5*clamp((22-9*corner-speed)/4,0,1) - pedal*6*clamp((7+speed)/2,0,1)
        return CarControls(steering:steering,drive:drive,brake:gas+pedal > 0 ? brake*15 : min(2.9,abs(speed)/dt))
    }

    /// Traffic only needs a snapshot of the other bodies before this tick.
    /// Keep routes, stops and suspension state out of the pairwise checks.
    struct Obstacle {
        let id: String
        let position, halfSize: Vec
    }
    var flow: Int? {
        if case .patrol(let path) = objective { return path.flow }
        return nil
    }
    var obstacle: Obstacle { Obstacle(id:id,position:position,halfSize:model.halfSize) }

    /// Measure from the front bumper along the directed path. Once it
    /// crosses the stop line, clear the junction even if the light changes.
    func signalLimit(_ routes: CityRoutes, time: Float) -> Float? {
        guard case .patrol(let path) = objective, let i = path.flow else { return nil }
        let a = path.route[path.next-1], delta = path.route[path.next]-a
        let front = routes.stations[i][path.next-1] + dot(position-a,delta)/length(delta) + model.halfSize.y
        return routes.gates[i].compactMap { $0.limit(front:front,speed:speed,time:time) }.min()
    }

    /// Compare short stretches of the actual lane ahead. At a merge the car
    /// nearest the shared space goes first, with a stable tie break.
    static func approachLimits(_ cars: [Car], signals: [String:Float] = [:]) -> [String:Float] {
        let lanes: [(id:String,points:[Vec])] = cars.compactMap { car in
            guard case .patrol(var path) = car.objective, path.flow != nil else { return nil }
            // A queue held at red cannot claim priority on the cross street.
            let reach = min(22,signals[car.id] ?? 22)
            let ahead = (0..<Int(reach/2)).map { path.lookAhead(from:car.position,metres:Float($0+1)*2) }
            return (car.id,[car.position]+ahead)
        }
        var limits = signals
        for (i,a) in lanes.enumerated() {
            for b in lanes.dropFirst(i+1) {
                guard simd_distance_squared(a.points[0],b.points[0]) < 44*44 else { continue }
                var conflict: (Int,Int)?
                var best = (Float.infinity,Int.max)
                for (j,p) in a.points.enumerated() {
                    for (k,q) in b.points.enumerated() {
                        let separation = simd_distance_squared(p,q)
                        guard separation < 2.35*2.35 else { continue }
                        // Prefer the closest samples at the first intersection. Use a
                        // canonical order for ties so reordering actors cannot flip priority.
                        let rank = (Float(j+k)+separation*0.4,a.id < b.id ? j : k)
                        if rank < best {
                            best = rank
                            conflict = (j,k)
                        }
                    }
                }
                guard let (j,k) = conflict else { continue }
                let id = (j,a.id) > (k,b.id) ? a.id : b.id
                limits[id] = min(limits[id] ?? .infinity,max(0,Float(max(j,k))*2-5))
            }
        }
        return limits
    }

    mutating func trafficControls(dt: Float, player: Vec, cars: [Obstacle], playerCar: String? = nil, walkers: [Vec] = [], approach: Float? = nil) -> CarControls {
        guard case .patrol(var path) = objective else { preconditionFailure() }
        let nose = forward(yaw), right = Vec(-nose.y,nose.x)
        let rear = position - nose * model.rearOffset
        let aim = path.lookAhead(from:rear,metres:3) - rear
        objective = .patrol(path)

        // Pure pursuit supplies the curvature of an arc from the rear axle
        // through a point ahead in the lane. Limit both lock and steering rate.
        let curvature = 2 * dot(aim,right) / max(0.01,dot(aim,aim))
        let limit: Float = bus == nil ? 0.54 : 0.76
        let lock = clamp(atan(model.wheelbase * curvature),-limit,limit)
        steering += clamp(lock-steering,-1.5*dt,1.5*dt)

        let brake: Float = 2.25
        // The rear axle can leave a tightly curved waypoint while the
        // wheels are still unwinding. Delay acceleration until they straighten.
        let steeringLimit = sqrt(3.25*model.wheelbase/max(0.001,abs(tan(steering))))
        var goal = max(speed-brake*dt,min(steeringLimit,path.safeSpeed(from:rear,brake:brake)))
        if let stop = bus?.speedLimit(path:path,rear:rear,nose:nose,speed:speed,dt:dt) {
            goal = min(goal,stop)
        }
        var clearance = approach ?? Float.infinity
        if let approach { goal = min(goal,sqrt(2*brake*approach)) }
        func yieldTo(_ point: Vec, width: Float, gap: Float, contact: Float?) {
            let offset = point-position
            guard dot(offset,nose) > 0, abs(dot(offset,right)) < width else { return }
            let separation = length(offset)
            let room = max(0,separation-gap)
            goal = min(goal,sqrt(2*brake*room))
            if let contact { clearance = min(clearance,max(0,separation-contact)) }
        }
        let front = max(2.4,model.halfSize.y)
        // Yield to the whole driven car. Its contact impulse handles late
        // cut-ins, so the pedestrian stop must not pin either car in place.
        if playerCar == nil { yieldTo(player,width:2,gap:front+1.6,contact:front+0.3) }
        for walker in walkers {
            yieldTo(walker,width:model.halfSize.x+0.65,gap:front+1.4,contact:front+0.4)
        }
        for other in cars where other.id != id {
            let contact = model.halfSize.y + other.halfSize.y
            yieldTo(other.position,width:model.halfSize.x+other.halfSize.x+(path.flow == nil ? 0.7 : 0.2),
                    gap:contact+0.9,contact:other.id == playerCar ? nil : contact)
        }

        let effort = clamp((goal-speed)/dt,-7.5,2.6)
        return CarControls(steering:steering,drive:max(0,effort),brake:max(0,-effort),clearance:clearance)
    }
}
struct Intent {
    var move = Vec.zero
    var look = Vec.zero
    var lookDelta = Vec.zero // one-shot angle in radians, not a held direction
    var gas: Float = 0
    var brake: Float = 0
    var interact = false
    var togglePhoto = false
    var shutter = false
    var jump = false

    /// Catch-up steps keep the sticks and pedals, but a tap or mouse
    /// delta belongs only to the first step after it arrived.
    mutating func consume() -> Intent {
        let step = self
        self = Intent(move:move,look:look,gas:gas,brake:brake)
        return step
    }
}
struct Effects {
    var photoTaken = false
    var flash = false
}
struct Patrol: Equatable {
    let route: [Vec]
    let speed: Float
    var next: Int = 0
    // Through traffic leaves at the far map edge. Patrols close back onto their first point.
    var flow: Int? = nil
    var crossing: SignalCycle?
    var waiting = false
    var lastLeg: Bool { flow != nil && next == route.count-1 }

    mutating func advance() {
        if crossing != nil && (next == 0 || next == route.count/2) { waiting = true }
        if !lastLeg { next = (next+1) % route.count }
    }

    /// The turning radius at each waypoint determines the lateral speed limit.
    /// Look ahead by stopping distance so resampling a straight never slows a car.
    func safeSpeed(from point: Vec, brake: Float) -> Float {
        var i = next
        let start = route[(i+route.count-1)%route.count]
        let delta = route[next]-start
        var run = max(0,dot(route[next]-point,delta)/max(0.001,length(delta)))
        var limit = speed*speed
        for _ in route.indices {
            if flow != nil && i == route.count-1 { break }
            let approach = max(0,run-2)*2*brake
            if approach >= limit { break }
            let a = route[(i+route.count-1)%route.count], b = route[i]
            i = (i+1)%route.count
            let c = route[i], u = b-a, v = c-b
            let cross = abs(u.x*v.y-u.y*v.x)
            if cross > 0.00001 {
                let radius = length(u)*length(v)*length(c-a)/(2*cross)
                limit = min(limit,max(9,3.25*radius)+approach)
            }
            run += length(v)
        }
        return sqrt(limit)
    }

    /// Advance by passing a waypoint's tangent plane. A car can track the
    /// sampled curve without ever landing exactly on one of its vertices.
    mutating func lookAhead(from point: Vec, metres: Float) -> Vec {
        var origin = point
        for _ in route.indices {
            let start = route[(next+route.count-1) % route.count]
            let segment = route[next]-start
            let spanSquared = dot(segment,segment)
            let projection = dot(point-start,segment)
            if projection < spanSquared || lastLeg {
                origin = start + segment*max(0,projection/spanSquared)
                break
            }
            advance()
        }
        var remaining = metres
        var index = next
        for _ in route.indices {
            let delta = route[index]-origin
            let span = length(delta)
            if span >= remaining { return origin + delta*(remaining/span) }
            if flow != nil && index == route.count-1 { return route[index] }
            remaining -= span
            origin = route[index]
            index = (index+1) % route.count
        }
        return origin
    }
}

final class World {
    private(set) lazy var physics = CarPhysics()
    private(set) var gates = [GarageGate]()
    let city: CityMap
    private(set) var windows = WindowDamage()
    let layout: DistrictLayout
    var player: Pedestrian
    var npcs = [Pedestrian]()
    var cars = [Car]()
    private(set) var lastCar: String?
    private(set) var carTransition: CarTransition?
    private let carTracks: [String:[CarTransition.Side:CarTransition.Tracks]]
    private let carModels: [CarModel]
    private let parkedModels: [CarModel]
    var driverPose: CarTransition.Pose? {
        if let move = carTransition, let sample = move.sample, let progress = move.progress {
            return .init(id:move.id,side:move.side,direction:move.direction,sample:sample,progress:progress)
        }
        guard let car = currentCar else { return nil }
        return .init(id:car.id,side:.left,direction:.entry,sample:carTracks[car.model.id]![.left]!.seat,progress:1)
    }
    var occupiedCar: String? {
        if case .driving(let id) = player.activity { return id }
        return nil
    }
    var cameraYaw: Float = 0
    var cameraPitch: Float = 0
    private(set) var followCamera = FollowCamera()
    private var cameraManualHold: Float = 0
    var photoMode = false
    private var travelHeight: Float?
    var playerBase: Float { city.surface(player.position,from:travelHeight) }
    private(set) var missions = MissionLog(definitions:[])
    private var missionActors = Set<String>()
    private(set) var toast = ""
    private var toastTicks: Float = 0
    private var carIDs = Set<String>()
    private var persistentCars = Set<String>()
    private var unloadedDamage = [String:CarDamage]()
    private var parkingGenerations = [Int:Int]()
    private var parkingRetry: Float?
    private var populationOrigin: Vec?
    private(set) var elapsed: Float = 0

    var targetID: String? { missions.step?.target }
    var targetZone: Vec? { missions.step?.zone }
    var target: Vec? {
        targetZone ?? npcs.first { $0.id == targetID }?.position ?? cars.first { $0.id == targetID }?.position
    }
    var currentCar: Car? { cars.first { $0.id == occupiedCar } }
    var ridersInCurrentCar: Set<String> {
        guard let car = occupiedCar else { return [] }
        return Set(npcs.lazy.filter { $0.activity == .riding(car) }.map(\.id))
    }

    init(content: Data) throws {
        let tracks = try CarTransition.tracks.get()
        city = try CityMap.packaged.get()
        layout = try HarborData.survey.get().layout
        let start = layout.player
        guard city.contains(start.position,margin:0.38)
        else { throw CocoaError(.fileReadCorruptFile) }
        player = Pedestrian(id:"player",position:start.position,yaw:start.yaw,appearance:.player)
        carModels = try CarModel.lineup(in:HarborData.dataDirectory().appendingPathComponent("Vehicles"))
        let models = carModels, routes = city.routes
        parkedModels = try routes.parked.indices.map { i in
            guard let ids = routes.parkedModels else { return models[i%models.count] }
            guard let model = models.first(where:{ $0.id == ids[i] }) else { throw CocoaError(.fileReadCorruptFile) }
            return model
        }
        carTracks = Dictionary(uniqueKeysWithValues:carModels.map { model in
            (model.id,tracks.mapValues { $0.fitted(to:model) })
        })
        cameraYaw = player.yaw
        for bay in layout.garages ?? [] {
            gates.append(GarageGate(bay,floor:city.bed(bay.center)))
        }
        populate()
        try installQuestPack(content,allowEmpty:true)
        seedTraffic()
    }

    private var arrivals: [(flow:Int,style:Int)] = []

    private func trafficCar(flow: Int, style: Int, start: Int) -> Car {
        let stream = city.routes.flows[flow]
        let route = stream.points
        let path = Patrol(route:route,speed:stream.speed,next:start+1,flow:flow)
        return Car(id:"through-\(style)",position:route[start],yaw:bearing(route[start+1]-route[start]),
                   style:style,model:carModels[style%carModels.count],objective:.patrol(path))
    }

    private func available(_ position: Vec) -> Bool {
        distance(position,player.position)>14 &&
        !cars.contains { distance($0.position,position)<8 } &&
        !npcs.contains { distance($0.position,position)<4 }
    }

    private func seedTraffic() {
        var style = 0
        for (i,stream) in city.routes.flows.enumerated() {
            var remaining = stream.spacing*0.5
            for j in 1..<stream.points.count {
                remaining -= distance(stream.points[j-1],stream.points[j])
                if remaining > 0 { continue }
                if available(stream.points[j-1]) {
                    cars.append(trafficCar(flow:i,style:style,start:j-1))
                    style += 1
                }
                remaining += stream.spacing
            }
        }
    }

    private func advanceTraffic() {
        guard !city.routes.flows.isEmpty else { return }
        // Re-enter only from a route's upstream boundary and only when it is clear.
        var waiting: [(flow:Int,style:Int)] = []
        for slot in arrivals {
            let start = city.routes.flows[slot.flow].points[0]
            if available(start) { cars.append(trafficCar(flow:slot.flow,style:slot.style,start:0)) }
            else { waiting.append(slot) }
        }
        cars.removeAll { car in
            guard case .patrol(let path) = car.objective, let flow = path.flow,
                  path.lastLeg, distance(car.position,path.route[path.next]) < 2.5 else { return false }
            waiting.append((flow,car.style))
            return true
        }
        arrivals = waiting
    }

    /// Keep a wider exit radius so crossing the loading boundary never
    /// restarts a patrol. Mission actors and cars driven by the player persist.
    private func populate() {
        let here = player.position
        let initial = populationOrigin == nil
        populationOrigin = here
        npcs.removeAll { !missionActors.contains($0.id) && distance($0.position,here)>220 }
        cars.removeAll { car in
            guard car.flow == nil, !persistentCars.contains(car.id), distance(car.position,here)>205 else { return false }
            if car.damage.rawValue != 0 { unloadedDamage[car.id] = car.damage }
            return true
        }
        let people = Set(npcs.map(\.id))
        let cast: [Appearance] = [.street,.local,.street,.woman,.local,.street,.woman]
        for (i,loop) in city.routes.walks.enumerated() {
            let cycle = city.routes.crossings[i]
            // Stream controlled pedestrians onto either sidewalk, never into live traffic.
            let start = cycle == nil ? i%loop.count : (i%2)*(loop.count/2)
            guard distance(here,loop[start])<160 else { continue }
            let id = "walker-\(i)"
            guard !people.contains(id) else { continue }
            var walker = Pedestrian(id:id,position:loop[start],appearance:cast[i % cast.count])
            walker.patrol(Patrol(route:loop,speed:1.25+Float(i%4)*0.17,next:(start+1)%loop.count,
                                 crossing:cycle,waiting:cycle != nil))
            npcs.append(walker)
        }
        populateParking(initial:initial)
    }

    /// Surveyed spaces are generators. A driven car keeps its identity
    /// after leaving the space, which can refill on a later visit.
    private func populateParking(initial: Bool = false) {
        let here = player.position
        let active = Dictionary(uniqueKeysWithValues:cars.map { ($0.id,$0) })
        parkingRetry = nil
        for i in city.routes.parked.indices {
            var car = parkedCar(i,generation:parkingGenerations[i,default:0])
            let range = distance(here,car.position)
            if let incumbent = active[car.id] {
                if range>205, persistentCars.contains(car.id), !incumbent.overlaps(car,margin:1) {
                    parkingGenerations[i,default:0] += 1
                }
                continue
            }
            guard range<155 else { continue }
            guard (initial || range>14), car.bodyDistance(to:here)>0.42,
                  !cars.contains(where:{ car.overlaps($0,margin:0.15) }),
                  !npcs.contains(where:{ $0.activity == .onFoot && car.bodyDistance(to:$0.position)<0.42 }) else {
                parkingRetry = elapsed+1
                continue
            }
            carIDs.insert(car.id)
            car.damage = unloadedDamage.removeValue(forKey:car.id) ?? CarDamage()
            cars.append(car)
        }
    }

    func parkedCar(_ i: Int,generation: Int = 0) -> Car {
        let pose = city.routes.parked[i]
        let spot = "parked-\(i)"
        let id = generation == 0 ? spot : "\(spot)-\(generation)"
        return Car(id:id,position:[pose.x,pose.y],yaw:pose.z,style:i+2,model:parkedModels[i])
    }

    func installQuestPack(_ data: Data,allowEmpty: Bool = false) throws {
        guard elapsed == 0 else { throw MissionContentError.invalidStep("runtime already started") }
        let custom = try decodeMissions(data,actors:Set(npcs.map(\.id)),cars:carIDs,allowEmpty:allowEmpty)
        let combined = custom + missions.definitions
        guard Set(combined.map(\.id)).count == combined.count else { throw MissionContentError.duplicateOrEmpty }
        let validZone = combined.allSatisfy { mission in
            mission.steps.allSatisfy { step in step.zone.map { self.clear($0,radius:0.38) } ?? true }
        }
        guard validZone else { throw MissionContentError.invalidStep("target zone is outside playable ground") }
        for mission in custom {
            for step in mission.steps {
                if step.kind == .drive, let id = step.target { persistentCars.insert(id) }
                else if let id = step.target { missionActors.insert(id) }
                missionActors.formUnion([step.boardOnComplete,step.requirePassenger,step.dropOnComplete].compactMap { $0 })
            }
        }
        missions = MissionLog(definitions:combined)
    }
    func notice(_ key: String) { toast = key; toastTicks = 2.8 }
    func clear(_ p: Vec, radius: Float) -> Bool {
        city.contains(p,margin:radius) && city.surface(p,from:travelHeight) >= 0 &&
            unobstructed(p,radius:radius)
    }
    private func unobstructed(_ p: Vec, radius: Float) -> Bool {
        city.contains(p,margin:radius) && !city.blocks(p,radius:radius,travelHeight:travelHeight)
            && !gates.contains { $0.blocks(p,radius:radius) }
    }
    private func slide(_ p: Vec, _ d: Vec, radius: Float) -> Vec {
        let q = Vec(p.x + d.x, p.y)
        let h = unobstructed(q, radius: radius) ? q : p
        let v = Vec(h.x, h.y + d.y)
        return unobstructed(v, radius: radius) ? v : h
    }
    private func canReach(_ a: Vec, _ b: Vec) -> Bool {
        let steps = max(1,Int(ceil(distance(a,b)*4)))
        let y = playerBase+1.6, end = city.bed(b)+1.6
        for i in 1..<steps {
            let t = Float(i)/Float(steps)
            if city.blocks(a+(b-a)*t,radius:0.05,altitude:y+(end-y)*t) { return false }
        }
        return true
    }
    func photoTargets(aspect: Float) -> Set<String> {
        let f = forward(cameraYaw), r = Vec(-f.y,f.x)
        let halfTan = tan(Float(53) * .pi / 360)
        return Set(npcs.filter { npc in
            guard npc.activity == .onFoot else { return false }
            let d = npc.position - player.position
            let depth = dot(d,f), side = dot(d,r), height = city.bed(npc.position)-playerBase-0.07
            let viewZ = depth*cos(cameraPitch)+height*sin(cameraPitch)
            let viewY = height*cos(cameraPitch)-depth*sin(cameraPitch)
            return length(d) >= 1.8 && length(d) <= 23 && viewZ > 0
                && abs(side/viewZ) < halfTan*aspect*0.52 && abs(viewY/viewZ) < halfTan*0.64
                && canReach(player.position,npc.position)
        }.map(\.id))
    }
    private func advance(_ event: WorldEvent) {
        guard let step = missions.step else { return }
        let oldMission = missions.missionIndex
        var next = missions
        guard next.record(event,at:elapsed) else { return }
        // Keep the arrival pending if a passenger cannot leave the car here.
        if let actor = step.dropOnComplete, let car = currentCar,
           let i = npcs.firstIndex(where:{ $0.id == actor }) {
            let f = forward(car.yaw), r = Vec(-f.y,f.x)
            guard let exit = [car.position+r*3.1,car.position-r*3.1,car.position-f*3.1,car.position+f*3.1]
                .first(where:{ clear($0,radius:0.38) }) else { return }
            npcs[i].enter(.onFoot,at:exit)
        }
        if let actor = step.boardOnComplete, let car = currentCar, let i = npcs.firstIndex(where:{ $0.id == actor }) {
            npcs[i].enter(.riding(car.id),at:car.position)
        }
        missions = next
        if missions.mission == nil { notice("harbor.notice.mission_passed_free_roam") }
        else if oldMission != missions.missionIndex { notice("harbor.notice.mission_passed") }
    }
    private func interact() {
        if photoMode { photoMode = false; cameraPitch = 0; return }
        if let i = cars.firstIndex(where: { $0.id == occupiedCar }) {
            guard abs(cars[i].speed) < 2.8 else { notice("harbor.notice.slow_down_before_exit"); return }
            let car = cars[i]
            func free(_ point: Vec) -> Bool {
                clear(point,radius:0.38) && !cars.contains { $0.id != car.id && distance($0.position,point)<1.9 }
            }
            let tracks = CarTransition.Side.allCases.lazy.map { self.carTracks[car.model.id]![$0]! }
            guard let exit = tracks.first(where: { $0.doorClear(on:car,free:free) && free(car.worldPoint($0.stance)) })
            else { notice("harbor.notice.no_room_to_exit"); return }
            cars[i].speed = 0
            carTransition = CarTransition(exiting:car.id,tracks:exit)
            return
        }
        if missions.step?.kind == .talk, let i = npcs.firstIndex(where: {
            $0.id == targetID && $0.activity == .onFoot && distance($0.position,player.position) < 3.2
        }) {
            npcs[i].react(.talking)
            advance(.talked(npcs[i].id))
            return
        }
        if let closest = cars.filter({ carIDs.contains($0.id) && distance($0.position,player.position) < 4.5 })
            .min(by:{distance($0.position,player.position) < distance($1.position,player.position)}) {
            let parked = cars.filter { $0.id != closest.id && $0.objective == .wait && distance($0.position,closest.position)<8 }
            func free(_ point: Vec) -> Bool {
                clear(point,radius:0.38) && !parked.contains { distance($0.position,point)<1.6 }
            }
            let start = player.position
            let approaches = CarTransition.Side.allCases.compactMap { side -> (CarTransition.Tracks,[Vec],Float)? in
                let tracks = carTracks[closest.model.id]![side]!
                guard tracks.doorClear(on:closest,free:free),
                      let route = closest.approach(from:start,to:tracks.stance,clear:free)
                else { return nil }
                let length = zip([start]+route,route).reduce(Float(0)) { $0 + distance($1.0,$1.1) }
                return (tracks,route,length)
            }
            guard let (tracks,route,_) = approaches.min(by:{ $0.2 < $1.2 })
            else { notice("harbor.notice.car_doors_blocked"); return }
            player.swing = nil
            carTransition = CarTransition(entering:closest.id,route:route,tracks:tracks)
            return
        }
        notice("harbor.notice.move_closer_to_contact")
    }
    func tick(_ input: Intent, dt: Float, aspect: Float = 16/9) -> Effects {
        let dt = clamp(dt,0,1.0/30)
        elapsed += dt
        if let origin = populationOrigin, distance(player.position,origin)>24 { populate() }
        else if let retry = parkingRetry, elapsed>=retry { populateParking() }
        if toastTicks > 0 { toastTicks -= dt; if toastTicks <= 0 { toast = "" } }
        if carTransition == nil && input.interact && player.jump == nil { interact() }
        if carTransition == nil && input.togglePhoto && player.jump == nil {
            if player.activity == .onFoot { photoMode.toggle(); cameraPitch = 0 }
            else { notice("harbor.notice.step_out_for_camera") }
        }
        let delta = input.look * Vec(2.4,1.6)*dt + input.lookDelta
        let looking = abs(input.look.x) >= 0.08 || abs(input.look.y) >= 0.08 || input.lookDelta != .zero
        cameraManualHold = looking ? 1.35 : max(0,cameraManualHold-dt)
        cameraYaw = shortAngle(cameraYaw + clamp(delta.x,-1.2,1.2))
        // Downward orbit raises the chase boom; upward orbit lowers it.
        // Leave ground clearance at the most upward street angle.
        cameraPitch = clamp(cameraPitch + delta.y,-0.75,photoMode ? 0.75 : 0.32)
        if let move = carTransition, let car = cars.first(where:{ $0.id == move.id }) {
            let ground = city.surface(car.position,from:car.travelHeight ?? travelHeight)
            let center = SIMD3<Float>(car.position.x,ground,car.position.y)
            let start = SIMD3<Float>(player.position.x,playerBase,player.position.y)
            carTransition?.step(&player,car:car,dt:dt)
            if move.direction == .entry {
                followCamera.enter(player:start,car:center,seated:carTransition?.onSeat == true,
                                   yaw:&cameraYaw,alignTo:cameraManualHold == 0 ? car.yaw : nil,dt:dt)
            } else {
                followCamera.followCar(at:center)
            }
        } else if occupiedCar == nil {
            followCamera.walk(dt:dt)
        }
        let driver = carTransition == nil ? occupiedCar : nil
        let loadedCar = driver ?? (carTransition?.onSeat == true ? carTransition?.id : nil)
        let load = loadedCar.flatMap { id in cars.first { $0.id == id } }.map {
            CarPhysics.Driver(carID:$0.id,seat:$0.model.seat,sittingDown:carTransition?.direction == .entry)
        }
        let parked = carTransition?.needsSuspension == true ? carTransition?.id : nil
        advanceTraffic()
        let traffic = cars.map(\.obstacle)
        var stops = [String:Float]()
        if !city.routes.signals.isEmpty {
            for car in cars where car.flow != nil { stops[car.id] = car.signalLimit(city.routes,time:elapsed) }
        }
        let limits = city.routes.flows.isEmpty ? [:] : Car.approachLimits(cars,signals:stops)
        let walkers: [Vec] = city.routes.flows.isEmpty ? [] : npcs.filter { $0.activity == .onFoot }.flatMap {
            [$0.position, $0.position + forward($0.yaw)*($0.speed*1.1)]
        }
        let street = CarPhysics.Street(city:city,driving:driver,level:travelHeight)
        for i in gates.indices {
            gates[i].update(cars:cars,pedestrian:driver == nil ? player.position : nil,dt:dt)
        }
        physics.step(&cars,dt:dt,driver:load,street:street,gates:gates) { car in
            if car.id == driver { return car.drive(input,dt:dt) }
            if car.id == parked { return CarControls(steering:0,drive:0,brake:0) }
            guard car.objective != .wait else { return nil }
            return car.trafficControls(dt:dt,player:player.position,cars:traffic,playerCar:driver,walkers:walkers,approach:limits[car.id])
        }
        if let hit = physics.strike {
            windows.strike(city:city,origin:hit.origin,direction:hit.direction,reach:hit.reach,
                           height:playerBase+1.05,time:elapsed)
        }
        if let move = carTransition {
            if let car = cars.first(where:{ $0.id == move.id }) {
                if move.progress == 1 {
                    carTransition = nil
                    switch move.direction {
                    case .entry:
                        persistentCars.insert(car.id)
                        lastCar = car.id
                        player.enter(.driving(car.id),at:car.position)
                        player.yaw = car.yaw
                        advance(.entered(car.id))
                    case .exit:
                        player.enter(.onFoot,at:car.worldPoint(move.stance))
                    }
                }
            } else {
                carTransition = nil
                player.enter(.onFoot,at:player.position)
            }
        } else if let i = cars.firstIndex(where:{ $0.id == driver }) {
            var car = cars[i]
            let ground = city.surface(car.position,from:car.travelHeight ?? travelHeight)
            car.travelHeight = ground
            travelHeight = ground
            cars[i] = car; player.position = car.position; player.yaw = car.yaw
            followCamera.followCar(at:[car.position.x,ground,car.position.y])
            for rider in npcs.indices where npcs[rider].activity == .riding(car.id) {
                npcs[rider].position = car.position
            }
            if cameraManualHold == 0 && abs(car.speed) > 2 {
                cameraYaw = shortAngle(cameraYaw + shortAngle(car.yaw-cameraYaw)*min(1,dt*2.3))
            }
        } else {
            player.advanceJump(pressed:input.jump && !photoMode && !input.interact && !input.togglePhoto,dt:dt)
            if photoMode || player.jump != nil || input.interact || input.togglePhoto {
                player.swing = nil
            } else if input.shutter && !input.jump && player.swing == nil {
                player.yaw = cameraYaw
                player.swing = Pedestrian.Swing()
            }
            if var swing = player.swing {
                let previous = swing.age
                swing.age += dt
                if previous<Pedestrian.Swing.contact && swing.age>=Pedestrian.Swing.contact {
                    windows.strike(city:city,origin:player.position,direction:forward(player.yaw),
                                   reach:0.95,height:playerBase+1.32,time:elapsed)
                }
                player.swing = swing.age<Pedestrian.Swing.duration ? swing : nil
            }
            let f = forward(cameraYaw), r = Vec(-f.y,f.x)
            let move = f*input.move.y + r*input.move.x
            let magnitude = length(move)
            let start = player.position
            let stride: Float = photoMode ? 2.5 : 6.5
            let requestedSpeed = min(1,magnitude)*stride
            if magnitude > 0.01 && player.swing == nil {
                player.yaw = bearing(move)
                let p = slide(start,move/magnitude*requestedSpeed*dt,radius:0.38)
                let touching = cars.contains { car in
                    if car.bus != nil {
                        let edge = car.bodyDistance(to:p)
                        return edge < 0.38 && edge < car.bodyDistance(to:player.position)
                    }
                    return distance(p,car.position)<1.60 && distance(p,car.position)<distance(player.position,car.position)
                }
                if !touching { player.position = p }
            }
            // The input can stay held against a wall or a prop. Drive the
            // gait from displacement accepted by collision, not stick speed.
            player.speed = dt > 0 ? distance(start,player.position)/dt : 0
        }
        if player.activity == .onFoot {
            travelHeight = city.surface(player.position,from:travelHeight)
        } else if currentCar == nil {
            travelHeight = nil
        }
        for i in npcs.indices { npcs[i].update(dt:dt,near:player,time:elapsed) }
        if carTransition == nil, let car = currentCar, abs(car.speed) < 2,
           let step = missions.step, step.kind == .board,
           let id = step.target, let i = npcs.firstIndex(where:{ $0.id == id && $0.activity == .onFoot }),
           distance(car.position,npcs[i].position) <= (step.radius ?? 5.5) {
            npcs[i].enter(.riding(car.id),at:car.position)
            advance(.boarded(id))
        }
        if carTransition == nil {
            advance(.positioned(player.position,inVehicle:occupiedCar != nil,
                                speed: currentCar?.speed ?? 0, passengers:ridersInCurrentCar))
        }
        var effects = Effects()
        if input.shutter && photoMode {
            effects.flash = true
            let seen = photoTargets(aspect:aspect)
            effects.photoTaken = true
            advance(.photographed(seen))
        }
        return effects
    }
}
