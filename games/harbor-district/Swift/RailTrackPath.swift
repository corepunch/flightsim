import simd

/// Track geometry and rolling stock use the same two piecewise-linear rail heads.
struct RailTrackPath {
    struct Pose {
        let center, travel: Vec
        var yaw: Float { atan2(travel.x,-travel.y) }
    }

    let stations: [Float]
    let points: [Vec]
    private let heads: [[Vec]]
    var length: Float { stations.last! }

    init(_ points: [Vec],halfGauge: Float) {
        var distances: [Float] = [0]
        for (p,q) in zip(points,points.dropFirst()) { distances.append(distances.last!+distance(p,q)) }
        stations = distances
        self.points = points
        let normals = distances.map { station in
            let a = Self.sample(points,distances,station-0.4), b = Self.sample(points,distances,station+0.4)
            let u = simd_normalize(b-a)
            return Vec(-u.y,u.x)
        }
        heads = [-halfGauge,halfGauge].map { side in zip(points,normals).map { $0+$1*side } }
    }

    private static func sample(_ points: [Vec],_ stations: [Float],_ station: Float) -> Vec {
        var a = 0, b = stations.count-1
        while b-a>1 {
            let m = (a+b)/2
            if stations[m]<=station { a=m } else { b=m }
        }
        let t = (station-stations[a])/(stations[b]-stations[a])
        return points[a]+(points[b]-points[a])*t
    }

    func point(_ station: Float) -> Vec { Self.sample(points,stations,station) }
    func head(_ station: Float,side: Int) -> Vec { Self.sample(heads[side],stations,station) }

    func truck(_ station: Float,axleSpacing: Float) -> Pose {
        func betweenRails(_ at: Float) -> Vec { (head(at,side:0)+head(at,side:1))/2 }
        let a = betweenRails(station-axleSpacing/2), b = betweenRails(station+axleSpacing/2)
        return Pose(center:(a+b)/2,travel:simd_normalize(b-a))
    }
}
