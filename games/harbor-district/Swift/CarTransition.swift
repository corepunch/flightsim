import Foundation

extension Car {
    /// Vehicle coordinates use +X to the driver's right and -Z toward the hood.
    func worldPoint(_ offset: Vec) -> Vec {
        let nose = forward(yaw)
        return position + Vec(-nose.y,nose.x)*offset.x - nose*offset.y
    }

    private func localPoint(_ point: Vec) -> Vec {
        let nose = forward(yaw), delta = point-position
        return Vec(dot(delta,Vec(-nose.y,nose.x)),-dot(delta,nose))
    }

    func bodyDistance(to point: Vec) -> Float {
        length(simd_max(.zero,simd_abs(localPoint(point))-model.halfSize))
    }

    /// Try the straight approach, then the shorter clear route around either bumper.
    func approach(from start: Vec, to stance: Vec, clear: (Vec) -> Bool) -> [Vec]? {
        let origin = localPoint(start)
        let extent = model.halfSize + Vec(0.53,0.46)
        let bounds = model.halfSize + Vec(0.35,0.29)
        let side: Float = stance.x < 0 ? -1 : 1
        var paths = [[stance]]
        for end: Float in [-1,1] {
            let near = extent*Vec(side,end), far = extent*Vec(-side,end)
            paths.append([near,stance])
            paths.append([far,near,stance])
        }
        func lengthOfPath(_ path: [Vec]) -> Float {
            zip([origin]+path,path).reduce(0) { $0 + distance($1.0,$1.1) }
        }
        // Walking collision allows a foot position inside a bumper's
        // rectangle. In that case only allow movement out of the footprint.
        func clearance(_ p: Vec) -> Float { max(abs(p.x)-bounds.x,abs(p.y)-bounds.y) }
        for path in paths.sorted(by:{ lengthOfPath($0)<lengthOfPath($1) }) {
            var a = origin
            var free = true
            for b in path {
                let steps = max(1,Int(ceil(distance(a,b)*6)))
                var limit = min(0,clearance(a))
                for i in 1...steps {
                    let p = a+(b-a)*(Float(i)/Float(steps))
                    if clearance(p)<limit || !clear(worldPoint(p)) { free = false; break }
                    limit = min(0,clearance(p))
                }
                if !free { break }
                a = b
            }
            if free { return path.map(worldPoint) }
        }
        return nil
    }
}

/// The paired PoliceQuest tracks share a sample number. The USDZ owns joint
/// motion. Adjust its anchor for the sill and seat of each body.
struct CarTransition {
    enum Side: CaseIterable, Hashable {
        case left, right

        var facing: Float { self == .left ? .pi/2 : -.pi/2 }
        var damageZone: CarDamage.Zone { self == .left ? .frontLeftDoor : .frontRightDoor }
        var entryTake: MotionLibrary.Take { self == .left ? .carEntry : .carEntryRight }
        var exitTake: MotionLibrary.Take { self == .left ? .carExit : .carExitRight }

        func fromLeft(_ point: Vec) -> Vec {
            self == .left ? point : point*Vec(-1,1)
        }

        func openDoor(on model: CarModel) -> Vec {
            fromLeft(Vec(-1.8,-0.45) + model.hinge - CarModel.sedan.hinge)
        }
    }

    enum Direction: Hashable { case entry, exit }
    struct Sample: Decodable, Equatable {
        let offset: Vec
        let opening: Float
        var lift: Float = 0
        enum CodingKeys: String, CodingKey { case offset, opening }
    }
    struct Pose {
        let id: String
        let side: Side
        let direction: Direction
        let sample: Sample
        let progress: Float
    }

    struct Tracks {
        let side: Side
        let entry: [Sample]
        var seat: Sample { entry[entry.count-1] }
        var stance: Vec { entry[0].offset }

        func fitted(to model: CarModel) -> Tracks {
            let doorDelta = side.fromLeft(model.hinge - CarModel.sedan.hinge)
            let seatDelta = Vec(model.seat.x,model.seat.z) - seat.offset
            let doorSeat = side.fromLeft(seat.offset)
            let doorSeatDelta = side.fromLeft(seatDelta)
            let frames = entry.enumerated().map { index,sample in
                if index >= Self.doorSamples {
                    let t = (sample.offset.x-doorSeat.x)/(seat.offset.x-doorSeat.x)
                    let shift = doorSeatDelta + (seatDelta-doorSeatDelta)*t
                    return Sample(offset:sample.offset+shift,opening:sample.opening,lift:model.lift)
                }
                let t = clamp((sample.offset.x-stance.x)/(doorSeat.x-stance.x),0,1)
                let shift = doorDelta + (doorSeatDelta-doorDelta)*t
                return Sample(offset:sample.offset+shift,opening:sample.opening,lift:t*model.lift)
            }
            return Tracks(side:side,entry:frames)
        }

        static let doorSamples = 36
        var contactFrame: Float { side == .left ? 21 : Float(entry.count-2) }

        func doorClear(on car: Car, free: (Vec) -> Bool) -> Bool {
            car.damage[side.damageZone] == 7 || free(car.worldPoint(side.openDoor(on:car.model)))
        }
    }

    static let tracks = Result<[Side:Tracks],Error> {
        let directory = try HarborData.dataDirectory().appendingPathComponent("People")
        let pairs = try Side.allCases.map { side in
            let url = directory.appendingPathComponent(side.entryTake.rawValue+".json")
            let frames = try JSONDecoder().decode([Sample].self,from:Data(contentsOf:url))
            let count = side == .left ? Tracks.doorSamples : Tracks.doorSamples+12
            guard frames.count == count, frames.first?.opening == 0, frames.last?.opening == 0,
                  frames.allSatisfy({ (0...1).contains($0.opening) && length($0.offset)<2.5 })
            else { throw CocoaError(.fileReadCorruptFile) }
            return (side,Tracks(side:side,entry:frames))
        }
        let tracks = Dictionary(uniqueKeysWithValues:pairs)
        guard tracks[.left]!.seat == tracks[.right]!.seat,
              tracks[.left]!.seat.offset.x < 0, tracks[.left]!.stance.x < tracks[.left]!.seat.offset.x,
              tracks[.right]!.stance.x > -tracks[.right]!.seat.offset.x
        else { throw CocoaError(.fileReadCorruptFile) }
        return tracks
    }

    let id: String
    let side: Side
    let direction: Direction
    private let frames: [Sample]
    private let contactFrame: Float
    private let route: [Vec]
    private var next = 0
    private(set) var progress: Float?
    private(set) var sample: Sample?
    private var duration: Float { Float(frames.count-1)/15 }
    var stance: Vec { (direction == .entry ? frames.first! : frames.last!).offset }

    /// Both clips advance on a forward clock, with opposite seat travel.
    var onSeat: Bool {
        let t = progress ?? 0
        let entryProgress = direction == .entry ? t : 1-t
        return entryProgress >= contactFrame/Float(frames.count-1)
    }

    /// Keep the car in the solver after lift-off so its springs can settle.
    var needsSuspension: Bool { direction == .entry ? onSeat : progress != 1 }

    init(entering id: String, route: [Vec], tracks: Tracks) {
        side = tracks.side
        direction = .entry
        frames = tracks.entry
        contactFrame = tracks.contactFrame
        self.id = id
        self.route = route
    }

    init(exiting id: String, tracks: Tracks) {
        side = tracks.side
        direction = .exit
        self.id = id
        route = []
        frames = Array(tracks.entry.reversed())
        contactFrame = tracks.contactFrame
        progress = 0
        sample = tracks.seat
    }

    mutating func step(_ player: inout Pedestrian, car: Car, dt: Float) {
        guard dt > 0 else { return }
        if next < route.count {
            let delta = route[next]-player.position
            let remaining = length(delta)
            if remaining > 0.001 {
                let yaw = bearing(delta)
                player.turn(toward:yaw,dt:dt)
                player.speed = min(remaining/dt,4.4*max(0,cos(yaw-player.yaw)))
                player.position += delta*(player.speed*dt/remaining)
                return
            }
            next += 1
            if next < route.count { player.speed = 0; return }
        }
        player.speed = 0
        let facing = shortAngle(car.yaw + side.facing)
        if direction == .entry {
            player.turn(toward:facing,dt:dt)
            guard abs(shortAngle(facing-player.yaw)) < 0.001 else { return }
        } else {
            player.yaw = facing
        }
        let t = min(1,(progress ?? 0)+dt/duration)
        progress = t
        let frame = t*Float(frames.count-1)
        let i = min(Int(frame),frames.count-2)
        let a = frames[i], b = frames[i+1], f = frame-Float(i)
        let offset = a.offset+(b.offset-a.offset)*f
        sample = Sample(offset:offset,opening:a.opening+(b.opening-a.opening)*f,lift:a.lift+(b.lift-a.lift)*f)
        player.position = car.worldPoint(offset)
    }
}
