import Foundation

extension Car {
    /// Sedan coordinates use +X to the driver's right and -Z toward the hood.
    func worldPoint(_ offset: Vec) -> Vec {
        let nose = forward(yaw)
        return position + Vec(-nose.y,nose.x)*offset.x - nose*offset.y
    }

    private func localPoint(_ point: Vec) -> Vec {
        let nose = forward(yaw), delta = point-position
        return Vec(dot(delta,Vec(-nose.y,nose.x)),-dot(delta,nose))
    }

    /// The player can use the car from either side. Try the straight approach,
    /// then the shorter clear route around either bumper.
    func approach(from start: Vec, to stance: Vec, clear: (Vec) -> Bool) -> [Vec]? {
        let origin = localPoint(start)
        let corners: [Vec] = [[1.48,-2.86],[-1.48,-2.86],[1.48,2.86],[-1.48,2.86]]
        var paths = [[stance]]
        for i in [0,2] {
            paths.append([corners[i+1],stance])
            paths.append([corners[i],corners[i+1],stance])
        }
        func lengthOfPath(_ path: [Vec]) -> Float {
            zip([origin]+path,path).reduce(0) { $0 + distance($1.0,$1.1) }
        }
        // Walking collision allows a foot position inside a bumper's
        // rectangle. In that case only allow movement out of the footprint.
        func clearance(_ p: Vec) -> Float { max(abs(p.x)-1.30,abs(p.y)-2.69) }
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

/// The paired PoliceQuest tracks share a sample number. Only horizontal
/// travel and panel opening belong here. The USDZ owns joint motion and height.
struct CarTransition {
    static let openDoor: Vec = [-1.8,-0.45]
    enum Direction { case entry, exit }
    struct Sample: Decodable, Equatable {
        let offset: Vec
        let opening: Float
    }
    struct Pose {
        let id: String
        let direction: Direction
        let sample: Sample
        let progress: Float
    }

    struct Tracks {
        let entry, exit: [Sample]
        var seat: Sample { exit[0] }
        var stance: Vec { entry[0].offset }
    }

    static let tracks = Result<Tracks,Error> {
        let directory = try HarborData.dataDirectory().appendingPathComponent("People")
        func load(_ take: MotionLibrary.Take) throws -> [Sample] {
            let url = directory.appendingPathComponent(take.rawValue+".json")
            let frames = try JSONDecoder().decode([Sample].self,from:Data(contentsOf:url))
            guard frames.count == 36, frames.first?.opening == 0, frames.last?.opening == 0,
                  frames.allSatisfy({ (0...1).contains($0.opening) && length($0.offset)<2.5 })
            else { throw CocoaError(.fileReadCorruptFile) }
            return frames
        }
        let tracks = try Tracks(entry:load(.carEntry),exit:load(.carExit))
        guard tracks.entry.last == tracks.exit.first, tracks.entry.first == tracks.exit.last
        else { throw CocoaError(.fileReadCorruptFile) }
        return tracks
    }

    let id: String
    let direction: Direction
    private let frames: [Sample]
    private let route: [Vec]
    private var next = 0
    private(set) var progress: Float?
    private(set) var sample: Sample?
    private static let duration: Float = 35/15

    /// Camera and cushion contact depend on where the driver is between
    /// the pavement and the seat. Both clips advance on a forward clock.
    var seatProgress: Float {
        let t = progress ?? 0
        return direction == .entry ? t : 1-t
    }

    var onSeat: Bool { seatProgress >= 21.0/35 }

    /// Keep the car in the solver after lift-off so its springs can settle.
    var needsSuspension: Bool { direction == .entry ? onSeat : progress != 1 }

    /// Turn from the driver's side to the road once the driver is inside.
    var headingBlend: Float {
        let t = clamp((seatProgress-0.66)/0.34,0,1)
        return t*t*(3-2*t)
    }

    init(entering id: String, route: [Vec], tracks: Tracks) {
        direction = .entry
        frames = tracks.entry
        self.id = id
        self.route = route
    }

    init(exiting id: String, tracks: Tracks) {
        direction = .exit
        self.id = id
        route = []
        frames = tracks.exit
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
        let facing = shortAngle(car.yaw + .pi/2)
        if direction == .entry {
            player.turn(toward:facing,dt:dt)
            guard abs(shortAngle(facing-player.yaw)) < 0.001 else { return }
        } else {
            player.yaw = facing
        }
        let t = min(1,(progress ?? 0)+dt/Self.duration)
        progress = t
        let frame = t*Float(frames.count-1)
        let i = min(Int(frame),frames.count-2)
        let a = frames[i], b = frames[i+1], f = frame-Float(i)
        let offset = a.offset+(b.offset-a.offset)*f
        sample = Sample(offset:offset,opening:a.opening+(b.opening-a.opening)*f)
        player.position = car.worldPoint(offset)
    }
}
