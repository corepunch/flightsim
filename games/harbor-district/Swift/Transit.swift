import Foundation
import simd

extension CarModel {
    static func buses(in directory: URL) throws -> [Self] {
        let data = try Data(contentsOf:directory.appendingPathComponent("Lineup/buses.json"))
        let models = try JSONDecoder().decode([Self].self,from:data)
        guard models.map(\.id) == ["bus1","bus2"], models.allSatisfy({ model in
            model.centers.count == 4 && model.centers.allSatisfy { $0.y == model.radius } &&
            (0.35...0.5).contains(model.radius) && (3...4.5).contains(model.wheelbase) &&
            (1...1.3).contains(model.halfSize.x) && (3...4.5).contains(model.halfSize.y) &&
            model.hinge.x == model.halfSize.x && model.hinge.y < -model.wheelbase/2
        }) else { throw CocoaError(.fileReadCorruptFile) }
        return models
    }
}

/// Distances are measured along the rear axle path. The door is several
/// metres ahead of that axle and must come level with the pole first.
struct BusRun {
    struct Stop {
        let sign, direction: Vec
        let metres: Float

        // Keep the approach clear for a full bus length plus room to merge.
        func reserves(_ pose: SIMD3<Float>) -> Bool {
            let delta = Vec(pose.x,pose.y)-sign
            guard dot(delta,delta)<17*17 else { return false }
            let curb = forward(pose.z)
            return abs(dot(delta,curb)) < 16 && abs(dot(delta,Vec(-curb.y,curb.x))) < 3.5
        }
    }
    let stops: [Stop]
    private let stations: [Float]
    private let door: Float
    private(set) var next = 0
    private(set) var dwell: Float = 0
    static let duration: Float = 5

    var opening: Float { clamp(min(dwell,Self.duration-dwell)/0.65,0,1) }

    init(route: [Vec], signs: [Vec], model: CarModel) throws {
        var lengths: [Float] = [0]
        for i in route.indices {
            let span = distance(route[i],route[(i+1)%route.count])
            guard span>0.01 else { throw CocoaError(.fileReadCorruptFile) }
            lengths.append(lengths.last!+span)
        }
        stations = lengths
        let doorDistance = model.rearOffset-model.hinge.y-0.5
        door = doorDistance
        stops = try signs.map { sign in
            var best: Stop?, nearest: Float = 6
            for i in route.indices {
                let a = route[i], b = route[(i+1)%route.count]
                let direction = simd_normalize(b-a)
                let along = clamp(dot(sign-a,direction),0,length(b-a))
                let delta = sign-(a+direction*along)
                let gap = length(delta)
                if gap < nearest && dot(delta,Vec(-direction.y,direction.x)) > model.halfSize.x {
                    nearest = gap
                    let station = lengths[i]+along-doorDistance
                    best = Stop(sign:sign,direction:direction,metres:station<0 ? station+lengths.last! : station)
                }
            }
            guard let best else { throw CocoaError(.fileReadCorruptFile) }
            return best
        }.sorted { $0.metres < $1.metres }
    }

    mutating func speedLimit(path: Patrol, rear: Vec, nose: Vec, speed: Float, dt: Float) -> Float {
        if dwell > 0 {
            dwell = max(0,dwell-dt)
            if dwell == 0 { next = (next+1)%stops.count }
            return 0
        }
        let i = path.next == 0 ? path.route.count : path.next
        let a = path.route[i-1], b = path.route[path.next]
        let along = dot(rear-a,simd_normalize(b-a))
        var remaining = stops[next].metres-stations[i-1]-along
        if remaining < -8 { remaining += stations.last! }
        // On a bend the door follows a wider arc than the rear axle.
        // Blend into the actual door alignment over the final approach.
        if remaining < 9 {
            let alignment = dot(stops[next].sign-rear,nose)-door
            remaining += clamp((9-remaining)/6,0,1)*(alignment-remaining)
        }
        if remaining <= 0.1 && speed == 0 {
            dwell = Self.duration
        }
        return sqrt(2*1.65*max(0,remaining-0.08))
    }
}
