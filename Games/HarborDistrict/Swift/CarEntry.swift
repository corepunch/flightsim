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
struct CarEntry {
    struct Sample: Decodable {
        let offset: Vec
        let opening: Float
    }
    static let track = Result<[Sample],Error> {
        let url = try HarborData.dataDirectory().appendingPathComponent("People/car-entry.json")
        let frames = try JSONDecoder().decode([Sample].self,from:Data(contentsOf:url))
        guard frames.count == 36, frames.first?.opening == 0, frames.last?.opening == 0,
              frames.allSatisfy({ (0...1).contains($0.opening) && length($0.offset)<2.5 })
        else { throw CocoaError(.fileReadCorruptFile) }
        return frames
    }

    let id: String
    private let route: [Vec]
    private var next = 0
    private(set) var progress: Float?
    private(set) var sample: Sample?
    private static let duration: Float = 35/15

    /// The hips reach the cushion at sample 21, before the door shuts.
    var onSeat: Bool { (progress ?? 0) >= 21.0/35 }

    /// Begin pulling back to chase distance once the driver is inside.
    var chaseBlend: Float {
        let t = clamp(((progress ?? 0)-0.66)/0.34,0,1)
        return t*t*(3-2*t)
    }

    init(id: String, route: [Vec]) {
        self.id = id
        self.route = route
    }

    mutating func step(_ player: inout Pedestrian, car: Car, frames: [Sample], dt: Float) {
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
        player.turn(toward:facing,dt:dt)
        guard abs(shortAngle(facing-player.yaw)) < 0.001 else { return }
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
