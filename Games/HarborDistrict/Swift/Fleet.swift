import Foundation
import simd

/// A horizontal footprint, with local X to starboard and Y toward the bow.
struct WaterFootprint {
    let center, across, ahead, half: Vec

    init(_ center: Vec, yaw: Float, half: Vec) {
        self.center = center
        self.half = half
        ahead = forward(yaw)
        across = Vec(-ahead.y,ahead.x)
    }

    func nearest(_ p: Vec, inset: Float = 0) -> Vec {
        let d = p-center, reach = half-inset
        return center + across*clamp(dot(d,across),-reach.x,reach.x) + ahead*clamp(dot(d,ahead),-reach.y,reach.y)
    }

    func overlaps(_ other: WaterFootprint) -> Bool {
        let d = center-other.center
        func separate(_ axis: Vec,_ radius: Float,_ box: WaterFootprint) -> Bool {
            abs(dot(d,axis)) > radius + abs(dot(axis,box.ahead))*box.half.y + abs(dot(axis,box.across))*box.half.x
        }
        return !separate(ahead,half.y,other) && !separate(across,half.x,other)
            && !separate(other.ahead,other.half.y,self) && !separate(other.across,other.half.x,self)
    }
}

enum Marina {
    static let level = Coast.seaLevel+0.65
    static let landings: [(model:String, footprint:WaterFootprint)] = [
        ("launchPier",WaterFootprint([-9,-150],yaw:0,half:[1.6,11])),
        ("linerPier",WaterFootprint([86,-153.5],yaw:0,half:[2,14.5]))
    ]
    static let piers = landings.map(\.footprint)

    private static func landingIndex(_ p: Vec) -> Int? {
        guard p.y < -138 else { return nil }
        return piers.firstIndex { abs(p.x-$0.center.x) <= $0.half.x && abs(p.y-$0.center.y) <= $0.half.y }
    }

    static func onPier(_ p: Vec) -> Bool { landingIndex(p) != nil }

    /// The Scener cooker extracts the edges of the near deck. Foot height
    /// follows the same triangles even when the camera switches models.
    struct Decks {
        private struct Section: Decodable {
            let z,left,right: Float
        }
        private let profiles: [[Section]]

        static let packaged = Result<Self,Error> {
            let url = try HarborDistrictDefinition.dataDirectory().appendingPathComponent("Waterfront/decks.json")
            let data = try JSONDecoder().decode([String:[Section]].self,from:Data(contentsOf:url))
            return try Self(profiles:landings.map { name,pier in
                guard let rows = data[name], rows.first?.z == -pier.half.y, rows.last?.z == pier.half.y,
                      zip(rows,rows.dropFirst()).allSatisfy({ $0.z < $1.z })
                else { throw CocoaError(.fileReadCorruptFile) }
                return rows
            })
        }

        func height(at point: Vec) -> Float? {
            guard let index = landingIndex(point) else { return nil }
            let pier = piers[index], p = point-pier.center
            let u = (p.x/pier.half.x+1)*0.5
            let rows = profiles[index]
            for (a,b) in zip(rows,rows.dropFirst()) where p.y <= b.z {
                let v = (p.y-a.z)/(b.z-a.z)
                // Each diagonal joins the right end of a to the left end of b.
                if u+v <= 1 {
                    return level+a.left+u*(a.right-a.left)+v*(b.left-a.left)
                }
                return level+b.right+(1-u)*(b.left-b.right)+(1-v)*(a.right-b.right)
            }
            return nil
        }
    }
}

struct Vessel {
    enum Kind {
        case launch, liner
        var half: Vec { self == .liner ? [8.5,44] : [1.65,4.4] }
    }
    let kind: Kind
    var position: Vec
    var yaw: Float
    var speed: Float = 0
    var helm: Float = 0
    var lane: Lane?
    var large: Bool { kind == .liner }
    var half: Vec { kind.half }
    var hull: WaterFootprint { WaterFootprint(position,yaw:yaw,half:half) }
    var anchored: Bool { lane == nil && speed == 0 }

    /// The four straights and tangent quarter circles have a common distance
    /// parameter. Traffic can pause without drifting off the shipping lane.
    struct Lane {
        let radius: Float
        let cruise: Float
        var distance: Float
        var leg: Float { 240 + radius*Float.pi/2 }

        func pose() -> (Vec,Float) {
            let side = Int(distance/leg)%4
            let d = distance.truncatingRemainder(dividingBy:leg)
            let turn = max(0,d-240)/radius
            let x = -120 + min(240,d) + radius*sin(turn)
            let z = -120 - radius*cos(turn)
            let p: Vec
            switch side {
            case 0: p = [x,z]
            case 1: p = [-z,x]
            case 2: p = [-x,-z]
            default: p = [z,-x]
            }
            return (p,Float(side+1)*Float.pi/2 + turn)
        }
    }

    mutating func drive(_ input: Intent, dt: Float) {
        let throttle = clamp(input.gas-input.brake,-1,1)
        let target = throttle * (throttle < 0 ? (large ? 3 : 6) : (large ? 11 : 19))
        let stop = throttle == 0 || speed*throttle < 0
        let delta: Float = (large ? (stop ? 2.4 : 1.4) : (stop ? 6.5 : 5.2))*dt
        speed += clamp(target-speed,-delta,delta)
        helm += (clamp(input.move.x,-1,1)-helm)*min(1,dt*(large ? 1.3 : 4.8))
        yaw = shortAngle(yaw+helm*clamp(speed/(large ? 6 : 4),-1,1)*(large ? 0.15 : 0.97)*dt)
        position += forward(yaw)*speed*dt
    }

    var clearOfLand: Bool {
        let box = hull
        if Marina.piers.contains(where: { box.overlaps($0) }) { return false }
        if Coast.outsideCity(position) > half.y+52 { return true }
        let count = large ? 22 : 3
        for i in 0...count {
            let p = position + box.ahead*(half.y*(2*Float(i)/Float(count)-1))
            for sign: Float in [-1,1] {
                if Coast.depth(p+box.across*(sign*half.x)) < (large ? 2.2 : 0.55) { return false }
            }
        }
        return true
    }
}

final class Fleet {
    private(set) var vessels: [Vessel] = [
        Vessel(kind:.launch,position:[-13,-160],yaw:0),
        Vessel(kind:.liner,position:[72,-179],yaw:.pi/2),
        Vessel(kind:.launch,position:[161,5],yaw:.pi/2),
        Vessel(kind:.launch,position:[5,161],yaw:.pi),
        Vessel(kind:.launch,position:[-161,52],yaw:-.pi/2)
    ]

    // Separate one-way lanes never cross. Only the next hull in line can
    // block a scheduled boat, plus vessels that the player has taken off route.
    private var leader = [Int:Int]()
    private var independent = [Int]()

    init() {
        for (kind,radius,cruise,count) in [(Vessel.Kind.launch,Float(84),Float(8.5),16),(.liner,Float(145),Float(5.4),4)] {
            var lane = Vessel.Lane(radius:radius,cruise:cruise,distance:0)
            let start = vessels.count
            for i in 0..<count {
                leader[start+i] = start+(i+1)%count
                lane.distance = (Float(i)+0.4)*lane.leg*4/Float(count)
                let (p,yaw) = lane.pose()
                vessels.append(Vessel(kind:kind,position:p,yaw:yaw,speed:cruise,lane:lane))
            }
        }
    }

    func nearby(_ p: Vec) -> Int? {
        guard Coast.outsideCity(p) > 24 else { return nil }
        return vessels.indices.first { distance(vessels[$0].hull.nearest(p),p) < 3.6 }
    }

    func open(_ p: Vec) -> Bool {
        if Coast.outsideCity(p) < 24 { return true }
        return !vessels.contains { distance($0.position,p) < $0.half.y+2 && distance($0.hull.nearest(p),p) < 0.42 }
    }

    func board(_ index: Int) {
        if let following = leader.removeValue(forKey:index),
           let behind = leader.first(where:{ $0.value == index })?.key {
            leader[behind] = following
        }
        if !independent.contains(index) { independent.append(index) }
        vessels[index].lane = nil
    }

    func leave(_ index: Int) -> Vec? {
        let ship = vessels[index], box = ship.hull
        // Land both feet inside the pier and clear of the edge posts.
        let exits = Marina.piers.map { $0.nearest(ship.position,inset:0.62) }
            .filter { distance(box.nearest($0),$0) < 3.4 }
        let sides = [ship.position+box.across*(ship.half.x+1.3),ship.position-box.across*(ship.half.x+1.3)]
        guard let p = (exits+sides).first(where:open) else { return nil }
        vessels[index].speed = 0
        vessels[index].helm = 0
        return p
    }

    func update(_ input: Intent, dt: Float, captain: Int?, swimmer: Vec?) {
        for i in vessels.indices {
            var next = vessels[i]
            if i == captain {
                next.drive(input,dt:dt)
                // The rudder can still move when a quay blocks translation.
                vessels[i].helm = next.helm
                if !next.clearOfLand { vessels[i].speed = 0; continue }
            } else if var lane = next.lane {
                lane.distance = (lane.distance+lane.cruise*dt).truncatingRemainder(dividingBy:lane.leg*4)
                (next.position,next.yaw) = lane.pose()
                next.speed = lane.cruise
                next.lane = lane
                if let swimmer, distance(next.hull.nearest(swimmer),swimmer) < 1.8 {
                    vessels[i].speed = 0
                    continue
                }
            } else { continue }
            func hits(_ j: Int) -> Bool {
                if i == j { return false }
                let other = vessels[j]
                let range = other.half.y + next.half.y + 3
                return simd_length_squared(next.position-other.position) < range*range && next.hull.overlaps(other.hull)
            }
            let blocked = i == captain ? vessels.indices.contains(where:hits)
                : (leader[i].map(hits) ?? false) || independent.contains(where:hits)
            if blocked { vessels[i].speed = 0 } else { vessels[i] = next }
        }
    }
}
