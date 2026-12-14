import Foundation

func length(_ v: Vec) -> Float { sqrt(v.x*v.x + v.y*v.y) }
func distance(_ a: Vec, _ b: Vec) -> Float { length(a-b) }
func dot(_ a: Vec, _ b: Vec) -> Float { a.x*b.x+a.y*b.y }
func forward(_ yaw: Float) -> Vec { Vec(sin(yaw), -cos(yaw)) }
func bearing(_ v: Vec) -> Float { atan2(v.x, -v.y) }
func clamp(_ x: Float, _ low: Float, _ high: Float) -> Float { min(high, max(low, x)) }
func shortAngle(_ a: Float) -> Float { atan2(sin(a),cos(a)) }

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
        case onFoot, driving(String), riding(String), piloting, sailing(Int)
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

    mutating func followObjective(dt: Float) {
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
        let direction = forward(yaw)
        speed = min(remaining/dt,path.speed) * max(0,dot(direction,delta/remaining))
        position += direction * speed * dt
    }

    mutating func update(dt: Float, near player: Pedestrian) {
        guard activity == .onFoot else { return }
        if !advanceReaction(dt:dt,facing:player.position) { followObjective(dt:dt) }
        let contact = player.activity == .onFoot && distance(position,player.position) < 1.05
        if contact && !touchingPlayer && player.gait == .run { react(.bumped) }
        touchingPlayer = contact
    }
}

struct Car {
    let id: String
    var position: Vec
    var yaw: Float = 0
    var speed: Float = 0
    let style: Int
    var objective: RouteObjective = .wait
    private(set) var steering: Float = 0

    // Distances from the panel sedan's axle centers, in metres.
    static let wheelbase: Float = 2.56
    private static let rearOffset: Float = 1.24

    mutating func driveTraffic(dt: Float, player: Vec, cars: [Car]) {
        guard case .patrol(var path) = objective, dt > 0 else { return }
        let nose = forward(yaw), right = Vec(-nose.y,nose.x)
        let rear = position - nose * Self.rearOffset
        let aim = path.lookAhead(from:rear,metres:3) - rear
        objective = .patrol(path)

        // Pure pursuit supplies the curvature of an arc from the rear axle
        // through a point ahead in the lane. Limit both lock and steering rate.
        let curvature = 2 * dot(aim,right) / max(0.01,dot(aim,aim))
        let lock = clamp(atan(Self.wheelbase * curvature),-0.54,0.54)
        steering += clamp(lock-steering,-1.5*dt,1.5*dt)

        // Brake on the straight to reach the bend at urban cornering speed.
        // On the bend the closely spaced samples keep the same speed limit.
        let brake: Float = 3.5
        let approach = max(0,distance(rear,path.route[path.next])-2)
        let cornerSpeed: Float = 4.2
        var goal = min(path.speed,sqrt(cornerSpeed*cornerSpeed + 2*brake*approach))
        var clearance = Float.infinity
        func yieldTo(_ point: Vec, width: Float, gap: Float, contact: Float) {
            let offset = point-position
            guard dot(offset,nose) > 0, abs(dot(offset,right)) < width else { return }
            let separation = length(offset)
            let room = max(0,separation-gap)
            goal = min(goal,sqrt(2*brake*room))
            clearance = min(clearance,max(0,separation-contact))
        }
        yieldTo(player,width:2,gap:4,contact:2.7)
        for other in cars where other.id != id {
            yieldTo(other.position,width:2.6,gap:5.5,contact:4.6)
        }

        // Integrate the bicycle model at the rear axle. The body center
        // swings around that axle, and a stopped car cannot pivot in place.
        let previous = speed
        speed += clamp(goal-speed,-7.5*dt,2.6*dt)
        // A sudden cut-in inside the emergency stopping distance can still
        // cause contact. Resolve it before the bumper crosses the obstacle.
        let travel = min(clearance,(previous+speed)*0.5*dt)
        if travel == clearance { speed = 0 }
        guard travel > 0 else { return }
        let turn = travel * tan(steering) / Self.wheelbase
        let nextRear = rear + forward(yaw+turn*0.5)*travel
        yaw = shortAngle(yaw+turn)
        position = nextRear + forward(yaw)*Self.rearOffset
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

    mutating func advance() { next = (next+1) % route.count }

    /// Advance by passing a waypoint's tangent plane. A car can track the
    /// sampled curve without ever landing exactly on one of its vertices.
    mutating func lookAhead(from point: Vec, metres: Float) -> Vec {
        var origin = point
        for _ in route.indices {
            let start = route[(next+route.count-1) % route.count]
            let segment = route[next]-start
            let spanSquared = dot(segment,segment)
            let projection = dot(point-start,segment)
            if projection < spanSquared {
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
            remaining -= span
            origin = route[index]
            index = (index+1) % route.count
        }
        return origin
    }
}

final class World {
    let city: CityLayout
    var district: HarborDistrictDefinition { city.district }
    var roadCenters: [Float] { city.roadCenters }
    var roadWidth: Float { city.roadWidth }
    var extent: Float { city.extent }
    var lots: [Lot] { city.lots }
    var furnishings: [HarborStreetFurnishing] { city.furnishings }
    var player = Pedestrian(id:"player", position:Vec(4,10), appearance:.player)
    var npcs = [
        Pedestrian(id:"eight-ball", position:Vec(6.6,4), yaw:-1.55, appearance:.local),
        Pedestrian(id:"luigi", position:Vec(42.2,-40.8), yaw:2.8, appearance:.street),
        Pedestrian(id:"misty", position:Vec(54.7,-88), yaw:-1.55, appearance:.woman)
    ]
    var cars = [
        Car(id:"kuruma", position:Vec(3,3), style:0),
        Car(id:"sedan", position:Vec(-3,19), yaw:.pi, style:1)
    ]
    private(set) var lastCar: String?
    var occupiedCar: String? {
        if case .driving(let id) = player.activity { return id }
        return nil
    }
    private(set) var aircraft = HarborAircraft(position:Vec(-109,80),yaw:0)
    private(set) var bank: BankScene?
    var indoors: Bool {
        guard player.activity == .onFoot else { return false }
        let p = player.position
        return city.sectors.containsLot(from:p,to:p,margin:0) { i in
            let lot = lots[i]
            return lot.contains(p) && GroundFloor(lot) != nil
        }
    }
    let fleet = Fleet()
    private let decks: Marina.Decks
    var captain: Int? {
        if case .sailing(let index) = player.activity { return index }
        return nil
    }
    var vessel: Vessel? { captain.map { fleet.vessels[$0] } }
    var boarding: Int? { player.activity == .onFoot ? fleet.nearby(player.position) : nil }
    var aircraftOccupied: Bool { player.activity == .piloting }
    var cameraYaw: Float = 0
    var cameraPitch: Float = 0
    private var cameraManualHold: Float = 0
    var photoMode = false
    private(set) var resting = false
    var swimming: Bool { player.activity == .onFoot && player.jump == nil && !Marina.onPier(player.position) && Coast.swimBlend(player.position) > 0 }
    var canRest: Bool { player.activity == .onFoot && !Marina.onPier(player.position) && Coast.canRest(player.position) }
    var playerBase: Float {
        if let height = decks.height(at:player.position) { return height }
        let bed = Coast.bed(player.position)
        if resting { return bed - 0.84 }
        if swimming { return max(bed,Coast.seaLevel-1.30) }
        return bed
    }
    private(set) var missions: MissionLog
    private(set) var toast = ""
    private var toastTicks: Float = 0
    static let questActorIDs: Set<String> = ["eight-ball","luigi","misty"]
    static let questCarIDs: Set<String> = ["kuruma","sedan"]
    private let carIDs = World.questCarIDs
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

    init(content: Data, district: HarborDistrictDefinition? = nil) throws {
        decks = try Marina.Decks.packaged.get()
        let district = try district ?? HarborDistrictDefinition.bundled()
        city = CityLayout(district:district)
        bank = city.interiors.first(where: { $0.bank }).map(BankScene.init)
        missions = MissionLog(definitions: try decodeMissions(content, actors:Self.questActorIDs,cars:Self.questCarIDs))
        let cast: [Appearance] = [.street,.local,.street,.woman,.local,.street,.woman]
        let blocks = roadCenters.count-1
        for row in 0..<blocks { for column in 0..<blocks {
            let loop = HarborDistrictDefinition.loop(column:column,row:row,pedestrian:true)
            let ix = npcs.count
            npcs.append(Pedestrian(id:"walker-\(ix)",position:loop[ix % 4],appearance:cast[ix % cast.count]))
            let pace = 1.25 + Float((row*blocks+column)%4)*0.17
            npcs[ix].patrol(Patrol(route:loop,speed:pace,next:(ix+1)%loop.count))
        }}
        npcs += Coast.visitors()
        for (i,cell) in [(1,1),(3,2),(1,3),(3,0)].enumerated() {
            let route = HarborDistrictDefinition.loop(column:cell.0,row:cell.1,pedestrian:false,turnRadius:5.5)
            // Each quarter of the loop starts with one sampled bend. Spawn
            // on its exit tangent, with the next bend straight ahead.
            let next = (i+1)*(route.count/4) % route.count
            let start = route[(next+route.count-1) % route.count]
            let path = Patrol(route:route,speed:7.8+Float(i)*0.75,next:next)
            cars.append(Car(id:"traffic-\(i)",position:start,yaw:bearing(route[next]-start),
                            style:i+2,objective:.patrol(path)))
        }
    }
    func installQuestPack(_ data: Data) throws {
        guard elapsed == 0 else { throw MissionContentError.invalidStep("runtime already started") }
        let custom = try decodeMissions(data,actors:Self.questActorIDs,cars:Self.questCarIDs)
        let combined = custom + missions.definitions
        guard Set(combined.map(\.id)).count == combined.count else { throw MissionContentError.duplicateOrEmpty }
        let validZone = combined.allSatisfy { mission in
            mission.steps.allSatisfy { step in step.zone.map { self.clear($0,radius:0.38) } ?? true }
        }
        guard validZone else { throw MissionContentError.invalidStep("target zone is outside playable ground") }
        missions = MissionLog(definitions:combined)
    }
    func notice(_ key: String) { toast = key; toastTicks = 2.8 }
    func clear(_ p: Vec, radius: Float) -> Bool {
        guard abs(p.x) < extent-0.8, abs(p.y) < extent-0.8 else { return false }
        return unobstructed(p,radius:radius)
    }
    private func unobstructed(_ p: Vec, radius: Float) -> Bool {
        if HarborCircle.market.blocks(p,radius:radius) { return false }
        if Coast.outsideCity(p) > radius { return Coast.open(p,radius:radius) && fleet.open(p) }
        return !city.sectors.containsSolid(from:p,to:p,margin:radius) { $0.base == 0 && p.x > $0.lower.x-radius && p.y > $0.lower.y-radius
                            && p.x < $0.upper.x+radius && p.y < $0.upper.y+radius }
            && !city.sectors.containsProp(near:p,margin:radius) { furnishings[$0].blocks(p,radius:radius) }
    }
    private func slide(_ p: Vec, _ d: Vec, radius: Float) -> Vec {
        let q = Vec(p.x + d.x, p.y)
        let h = unobstructed(q, radius: radius) ? q : p
        let v = Vec(h.x, h.y + d.y)
        return unobstructed(v, radius: radius) ? v : h
    }
    private func canReach(_ a: Vec, _ b: Vec) -> Bool {
        !city.sectors.containsSolid(from:a,to:b,margin:0) { lot in
            guard lot.base == 0 else { return false }
            // Segment against the lot's XZ footprint. Keep portraits blocked by buildings, not by arbitrary distance samples.
            var low: Float = 0, high: Float = 1
            for axis in 0..<2 {
                let delta = b[axis]-a[axis]
                if abs(delta) < 0.0001 {
                    if a[axis] < lot.lower[axis] || a[axis] > lot.upper[axis] { high = -1; break }
                } else {
                    let t0 = (lot.lower[axis]-a[axis])/delta, t1 = (lot.upper[axis]-a[axis])/delta
                    low = max(low,min(t0,t1)); high = min(high,max(t0,t1))
                    if low > high { break }
                }
            }
            return low <= high
        }
    }
    func photoTargets(aspect: Float) -> Set<String> {
        let f = forward(cameraYaw), r = Vec(-f.y,f.x)
        let halfTan = tan(Float(53) * .pi / 360)
        return Set(npcs.filter { npc in
            guard npc.activity == .onFoot else { return false }
            let d = npc.position - player.position
            let depth = dot(d,f), side = dot(d,r), height = Coast.bed(npc.position)-playerBase-0.07
            let viewZ = depth*cos(cameraPitch)+height*sin(cameraPitch)
            let viewY = height*cos(cameraPitch)-depth*sin(cameraPitch)
            return length(d) >= 1.8 && length(d) <= 23 && viewZ > 0
                && abs(side/viewZ) < halfTan*aspect*0.52 && abs(viewY/viewZ) < halfTan*0.64
                && canReach(player.position,npc.position)
        }.map(\.id))
    }
    private func advance(_ event: WorldEvent) {
        guard let step = missions.step else { return }
        let oldTitle = missions.mission?.title
        var next = missions
        guard next.record(event) else { return }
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
        else if oldTitle != missions.mission?.title { notice("harbor.notice.mission_passed") }
        else { notice("harbor.notice.objective_complete") }
    }
    private func interact() {
        if photoMode { photoMode = false; cameraPitch = 0; return }
        if let index = captain {
            guard abs(fleet.vessels[index].speed) < 1.2 else {
                notice("harbor.notice.slow_down_before_exit")
                return
            }
            guard let exit = fleet.leave(index) else { notice("harbor.notice.no_room_to_exit"); return }
            player.enter(.onFoot,at:exit)
            cameraYaw = bearing(fleet.vessels[index].position-exit)
            player.yaw = cameraYaw
            cameraPitch = 0
            return
        }
        if let index = boarding {
            fleet.board(index)
            let boat = fleet.vessels[index]
            resting = false
            player.enter(.sailing(index),at:boat.position)
            cameraYaw = boat.yaw
            cameraPitch = 0
            return
        }
        if aircraftOccupied {
            guard aircraft.grounded, abs(aircraft.speed) < 1.5 else {
                notice("harbor.notice.land_and_stop_before_exit"); return
            }
            let nose = forward(aircraft.yaw), side = Vec(-nose.y,nose.x)
            let p = aircraft.position
            guard let exit = [p+side*3.2,p-side*3.2,p-nose*4.5].first(where: {
                clear($0,radius:0.38)
            }) else { notice("harbor.notice.no_room_to_exit"); return }
            player.enter(.onFoot,at:exit)
            return
        }
        if let i = cars.firstIndex(where: { $0.id == occupiedCar }) {
            guard abs(cars[i].speed) < 2.8 else { notice("harbor.notice.slow_down_before_exit"); return }
            let nose = forward(cars[i].yaw), side = Vec(-nose.y,nose.x)
            let p = cars[i].position
            guard let exit = [p+side*2.35,p-side*2.35,p-nose*3.1,p+nose*3.1].first(where: { point in
                clear(point,radius:0.38) && !cars.enumerated().contains { $0.offset != i && distance($0.element.position,point) < 1.9 }
            }) else { notice("harbor.notice.no_room_to_exit"); return }
            player.enter(.onFoot,at:exit); cars[i].speed = 0
            return
        }
        if missions.step?.kind == .talk, let i = npcs.firstIndex(where: {
            $0.id == targetID && $0.activity == .onFoot && distance($0.position,player.position) < 3.2
        }) {
            npcs[i].react(.talking)
            advance(.talked(npcs[i].id))
            return
        }
        if aircraft.grounded && distance(aircraft.position,player.position) < 5 {
            player.enter(.piloting,at:aircraft.position)
            cameraYaw = aircraft.yaw
            notice("harbor.notice.trainer_ready")
            return
        }
        if let closest = cars.filter({ carIDs.contains($0.id) && distance($0.position,player.position) < 4.5 })
            .min(by:{distance($0.position,player.position) < distance($1.position,player.position)}) {
            lastCar = closest.id
            player.enter(.driving(closest.id),at:closest.position); cameraYaw = closest.yaw
            advance(.entered(closest.id)); return
        }
        if canRest { resting.toggle(); return }
        if !swimming { notice("harbor.notice.move_closer_to_contact") }
    }
    func tick(_ input: Intent, dt: Float, aspect: Float = 16/9) -> Effects {
        let dt = clamp(dt,0,1.0/30)
        elapsed += dt
        if toastTicks > 0 { toastTicks -= dt; if toastTicks <= 0 { toast = "" } }
        if input.interact && player.jump == nil { interact() }
        if input.togglePhoto && player.jump == nil {
            if player.activity == .onFoot { photoMode.toggle(); cameraPitch = 0 }
            else { notice("harbor.notice.step_out_for_camera") }
        }
        let delta = input.look * Vec(2.4,1.6)*dt + input.lookDelta
        let looking = abs(input.look.x) >= 0.08 || abs(input.look.y) >= 0.08 || input.lookDelta != .zero
        cameraManualHold = looking ? 1.35 : max(0,cameraManualHold-dt)
        cameraYaw = shortAngle(cameraYaw + clamp(delta.x,-1.2,1.2))
        // Downward orbit raises the chase boom; upward orbit lowers it.
        // Leave ground clearance at the most upward street angle.
        cameraPitch = clamp(cameraPitch + delta.y,-0.75,photoMode || aircraftOccupied ? 0.75 : 0.32)
        fleet.update(input,dt:dt,captain:captain,swimmer:swimming ? player.position : nil)
        if let boat = vessel {
            player.position = boat.position
            player.yaw = boat.yaw
            if cameraManualHold == 0 {
                cameraYaw = shortAngle(cameraYaw+shortAngle(boat.yaw-cameraYaw)*min(1,dt*3.5))
            }
        } else if aircraftOccupied {
            aircraft.step(input,dt:dt,canOccupy:city.canFly)
            player.position = aircraft.position
            player.yaw = aircraft.yaw
            if cameraManualHold == 0 {
                cameraYaw = shortAngle(cameraYaw + shortAngle(aircraft.yaw-cameraYaw)*min(1,dt*3.5))
            }
        } else if let i = cars.firstIndex(where:{ $0.id == occupiedCar }) {
            var car = cars[i]
            let forwardGas = clamp(input.gas,0,1), pedal = clamp(input.brake,0,1)
            let drive = forwardGas*12.5 - pedal*(car.speed > 1 ? 24 : 6)
            let drag: Float = abs(drive) < 0.02 ? 2.9 : 0.14
            car.speed += drive*dt
            car.speed -= clamp(car.speed,-drag*dt,drag*dt)
            car.speed = clamp(car.speed,-7,22)
            let steer = clamp(input.move.x,-1,1)
            car.yaw = shortAngle(car.yaw + steer*dt*clamp(car.speed/4,-1,1)*(1.55-abs(car.speed)*0.037))
            let dp = forward(car.yaw)*car.speed*dt, next = car.position+dp
            let nose = forward(car.yaw)
            let collision = !clear(next,radius:1.04) || !clear(next+nose*1.43,radius:0.9)
                || !clear(next-nose*1.43,radius:0.9)
                || cars.enumerated().contains { $0.offset != i && distance(next,$0.element.position) < 2.8 }
            if collision { car.speed *= -0.18 } else { car.position = next }
            cars[i] = car; player.position = car.position; player.yaw = car.yaw
            for rider in npcs.indices where npcs[rider].activity == .riding(car.id) {
                npcs[rider].position = car.position
            }
            if cameraManualHold == 0 && abs(car.speed) > 2 {
                cameraYaw = shortAngle(cameraYaw + shortAngle(car.yaw-cameraYaw)*min(1,dt*2.3))
            }
        } else {
            if length(input.move) > 0.01 || input.jump { resting = false }
            let depth = Marina.onPier(player.position) ? 0 : Coast.depth(player.position)
            player.advanceJump(pressed:input.jump && depth < 0.35 && !photoMode && !input.interact && !input.togglePhoto,dt:dt)
            let f = forward(cameraYaw), r = Vec(-f.y,f.x)
            let move = f*input.move.y + r*input.move.x
            let magnitude = length(move)
            let start = player.position
            let stride: Float = photoMode ? 2.5 : 6.5
            let requestedSpeed = min(1,magnitude)*(stride+(2.0-stride)*min(1,depth))
            if magnitude > 0.01 {
                player.yaw = bearing(move)
                let p = slide(start,move/magnitude*requestedSpeed*dt,radius:0.38)
                let touching = cars.contains { distance(p,$0.position) < 1.60 && distance(p,$0.position) < distance(player.position,$0.position) }
                if !touching { player.position = p }
            }
            // The input can stay held against a wall or a prop. Drive the
            // gait from displacement accepted by collision, not stick speed.
            player.speed = dt > 0 ? distance(start,player.position)/dt : 0
        }
        let before = bank?.phase
        if player.activity == .onFoot || before != .waiting {
            bank?.update(player:player.position,dt:dt)
        }
        if before != bank?.phase {
            if bank?.phase == .entering { notice("harbor.notice.bank_enter") }
            if bank?.phase == .escaping { notice("harbor.notice.bank_escape") }
        }
        for i in npcs.indices { npcs[i].update(dt:dt,near:player) }
        for i in cars.indices where cars[i].objective != .wait {
            var car = cars[i]
            car.driveTraffic(dt:dt,player:player.position,cars:cars)
            cars[i] = car
        }
        if let car = currentCar, abs(car.speed) < 2,
           let step = missions.step, step.kind == .board,
           let id = step.target, let i = npcs.firstIndex(where:{ $0.id == id && $0.activity == .onFoot }),
           distance(car.position,npcs[i].position) <= (step.radius ?? 5.5) {
            npcs[i].enter(.riding(car.id),at:car.position)
            advance(.boarded(id))
        }
        if !aircraftOccupied && captain == nil {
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
