import Foundation
import simd

/// Walking, swimming and the visible sand all use the same height field.
enum Coast {
    static let seaLevel: Float = -1.15
    static let islandCenterX: Float = 179
    static let islandHalfWidth: Float = 9.5
    static let islandHalfLength: Float = 64
    static let eastlandWest: Float = 265
    struct Beach {
        let center: Vec
        let yaw: Float
        var picnic = false
        var loungers = true
    }

    static let beaches: [Beach] = [
        .init(center:[-48,-138],yaw:0,picnic:true), .init(center:[0,-138],yaw:0),
        .init(center:[48,-138],yaw:0), .init(center:[138,-56],yaw:.pi/2,picnic:true),
        .init(center:[247,-72],yaw:-.pi/2),
        .init(center:[247,88],yaw:-.pi/2,loungers:false)
    ]

    /// The same horizontal frame orients a cooked prop on the sand and
    /// keeps its footprint fixed when the visible detail level changes.
    struct Furnishing {
        enum Kind: String, CaseIterable {
            case lounger, loungerRaised, picnicTable, lifeRing, pierBench, pierLight

            var half: Vec {
                switch self {
                case .lounger,.loungerRaised: return [0.33,0.98]
                case .picnicTable: return [0.96,0.83]
                case .lifeRing: return [0.39,0.13]
                case .pierBench: return [0.92,0.31]
                case .pierLight: return [0.11,0.11]
                }
            }
        }
        let kind: Kind
        let center, front: Vec

        func blocks(_ point: Vec, radius: Float) -> Bool {
            let offset = point-center
            let side = Vec(-front.y,front.x)
            // The ring hangs in front of the upright post.
            let local = Vec(simd_dot(offset,side),simd_dot(offset,front)-(kind == .lifeRing ? 0.08 : 0))
            let outside = simd_max(simd_abs(local)-kind.half,.zero)
            return simd_length_squared(outside) <= radius*radius
        }
    }

    struct Umbrella {
        let center: Vec
        var seats: [Furnishing] = []
    }

    /// The small western beach keeps its towels. The other five each
    /// have a pair facing the sea, with a clear lane down the street axis.
    static let umbrellas = beaches.flatMap { beach -> [Umbrella] in
        let p = beach.center, sea = forward(beach.yaw), along = Vec(-sea.y,sea.x)
        let shade = p-along*6-sea*5
        let seats: [Furnishing] = beach.loungers ? [
            .init(kind:.lounger,center:shade-along*0.9+sea*0.24,front:sea),
            .init(kind:.loungerRaised,center:shade+along*0.9+sea*0.24,front:sea)
        ] : []
        return [.init(center:p-along*12-sea*8),.init(center:shade,seats:seats),
                .init(center:p+along*6-sea*8),.init(center:p+along*13-sea*6)]
    }

    static let furnishings: [Furnishing] = {
        var items = umbrellas.flatMap(\.seats)
        // Short runs on the dry sand leave an aisle behind each bench
        // and a gap where the street meets the water.
        for beach in beaches where beach.picnic {
            let sea = forward(beach.yaw), along = Vec(-sea.y,sea.x)
            for offset: Vec in [[-12,14],[-8,13.3],[-4,14]] {
                let p = beach.center+along*offset.x-sea*offset.y
                items.append(.init(kind:.picnicTable,center:p,front:sea))
            }
        }
        // Two shaded stops on the island, set back from the parkway.
        items.append(.init(kind:.picnicTable,center:[171.5,-32],front:[-1,0]))
        items.append(.init(kind:.picnicTable,center:[186.5,31],front:[1,0]))
        for pier in Marina.piers {
            let p = pier.center + Vec(pier.half.x+0.95,pier.half.y+1.9)
            items.append(.init(kind:.lifeRing,center:p,front:-pier.ahead))
        }
        // Keep the launch's port-side berth and the liner's end berth open.
        // Stations run seaward from the shore end, between the capped piles.
        for (name,pier) in Marina.landings {
            func place(_ kind: Furnishing.Kind, side: Float, at station: Float) {
                let lateral = side * (pier.half.x - kind.half.y - 0.21)
                let center = pier.center + pier.across*lateral + pier.ahead*(station-pier.half.y)
                items.append(.init(kind:kind,center:center,front:-pier.across*side))
            }
            place(.pierLight,side:-1,at:3)
            place(.pierBench,side:1,at:9)
            place(.lifeRing,side:1,at:2*pier.half.y-5)
            place(.pierLight,side:1,at:2*pier.half.y-2)
            if name == "linerPier" {
                place(.pierLight,side:1,at:14)
                place(.pierBench,side:-1,at:20)
            }
        }
        return items
    }()

    /// Alternate a pair and a loose grove behind the parasols. Leave the
    /// street axes and the two approaches to the piers open.
    static let palms: [Vec] = beaches.enumerated().flatMap { index, beach -> [Vec] in
        let sea = forward(beach.yaw), along = Vec(-sea.y,sea.x)
        let group: [Vec] = index.isMultiple(of:2)
            ? [[-19,9],[-15,13],[8,12],[18,10],[21,14]]
            : [[-20,13],[-16,9],[7,13],[11,10]]
        return group.map { beach.center + along*$0.x - sea*$0.y }
    }



    static let harborTrees: [Vec] = [
        [74,-125],[79,-129],[93,-126],[96,-122.8],
        [171,-51],[170.8,-35],[170.5,-26],[170,48],
        [187.8,-43],[188,-18],[187.8,27],[186.8,39]
    ]
    static let shrubs: [Vec] = (palms+harborTrees).enumerated().flatMap { index, trunk -> [Vec] in
        guard index.isMultiple(of:3) || index >= palms.count else { return [] }
        let inland: Vec = trunk.x > 165 ? Vec(trunk.x < 179 ? -1 : 1,0) : abs(trunk.y) > abs(trunk.x)
            ? [0,trunk.y > 0 ? -1 : 1] : [trunk.x > 0 ? -1 : 1,0]
        let along = Vec(-inland.y,inland.x)
        return [trunk+inland*0.9, trunk+inland*1.25+along*0.85, trunk+inland*0.65-along*0.93]
    }

    static func outsideCity(_ p: Vec) -> Float {
        length(simd_max(Vec(p.x-120,-p.y-120),.zero))
    }

    /// Distance from the channel and north edge of the mainland beyond it.
    static func outsideEastland(_ p: Vec) -> Float {
        length(simd_max(Vec(eastlandWest-p.x,-p.y-120),.zero))
    }

    /// Horizontal distance outside the island's flat capsule-shaped crown.
    static func islandDistance(_ p: Vec) -> Float {
        let closestZ = clamp(p.y,-islandHalfLength,islandHalfLength)
        let offset = Vec(p.x-islandCenterX,p.y-closestZ)
        return max(0,length(offset)-islandHalfWidth)
    }

    private static func shoreline(_ d: Float, at p: Vec) -> Float {
        if d == 0 { return 0 }
        if d < 48 {
            let width = 26 + 3*sin(p.x*0.09+p.y*0.057) + 2*cos(p.y*0.13-p.x*0.03)
            let slope = d/width
            return max(-4,seaLevel*slope - max(0,d-width)*0.20)
        }
        return -4
    }

    private static func islandBed(_ p: Vec) -> Float? {
        let distance = islandDistance(p)
        guard distance < 8 else { return nil }
        if distance == 0 { return 0 }

        // A smooth drop reaches the surrounding seabed by eight metres, with
        // a small contour drift so the shoreline does not read as a capsule.
        let contour = distance+0.18*sin(p.y*0.12+p.x*0.03)
        let u = clamp(contour/8,0,1)
        let eased = u*u*(3-2*u)
        return -4*eased
    }

    static func bed(_ p: Vec) -> Float {
        let main = shoreline(outsideCity(p),at:p)
        let east = shoreline(outsideEastland(p),at:p)
        return max(main,max(east,islandBed(p) ?? -4))
    }

    /// Map and HUD share the waterline. Trace the straight banks and rounded
    /// headlands separately so a long island cannot occlude the opposite bank.
    static func shores(low: Vec, high: Vec) -> [[Vec]] {
        func crossing(_ start: Vec, _ direction: Vec, _ reach: Float = 40) -> Vec {
            var a: Float = 0, b = reach
            for _ in 0..<16 {
                let t = (a+b)/2
                if depth(start+direction*t) > 0.001 { b = t } else { a = t }
            }
            return start+direction*a
        }
        func mainland(outer: Float, bank: Float, sign: Float) -> [Vec] {
            let cape = Vec(bank,-CityLayout.limit)
            var points = [Vec(outer,high.y)]
            for i in 0...96 {
                let z = high.y+(cape.y-high.y)*(Float(i)/96)
                points.append(crossing([bank,z],[sign,0]))
            }
            for i in 1...24 {
                let angle = Float(i)*Float.pi/48
                points.append(crossing(cape,[sign*cos(angle),-sin(angle)]))
            }
            for i in 1...128 {
                let x = bank+(outer-bank)*(Float(i)/128)
                points.append(crossing([x,cape.y],[0,-1]))
            }
            return points
        }
        let island = (0..<160).map { i in
            let ray = forward(Float(i)*Float.pi/80)
            // Stop the search in the channel before reaching the next beach.
            let reach = min(islandHalfLength+16,(islandHalfWidth+9)/max(0.01,abs(ray.x)))
            return crossing([islandCenterX,0],ray,reach)
        }
        return [mainland(outer:low.x,bank:CityLayout.limit,sign:1),island,
                mainland(outer:high.x,bank:eastlandWest,sign:-1)]
    }

    static func depth(_ p: Vec) -> Float { max(0,seaLevel-bed(p)) }
    static func swimBlend(_ p: Vec) -> Float { clamp((depth(p)-0.84)/0.42,0,1) }
    static func canRest(_ p: Vec) -> Bool {
        outsideCity(p)>2 && outsideEastland(p)>2 && bed(p)>seaLevel+0.20
    }
    static func open(_ p: Vec, radius: Float = 0.38) -> Bool {
        !palms.contains { simd_length_squared(p-$0)<0.6*0.6 } &&
        !harborTrees.contains { simd_length_squared(p-$0)<0.6*0.6 } &&
        !umbrellas.contains { simd_length_squared(p-$0.center)<0.40*0.40 } &&
        !furnishings.contains { $0.blocks(p,radius:radius) }
    }

    /// Keep a clear path along the tideline, below the umbrellas.
    static func visitors() -> [Pedestrian] {
        let cast: [Appearance] = [.woman,.street,.local,.woman]
        var result: [Pedestrian] = []
        for beach in beaches {
            let start = beach.center, yaw = beach.yaw
            let sea = forward(yaw), along = Vec(-sea.y,sea.x)
            for i in cast.indices {
                let p = start + along*Float(7*i-11) - sea*Float(i%3)
                var person = Pedestrian(id:"beach-\(result.count)",position:p,yaw:yaw,appearance:cast[i])
                if i.isMultiple(of:2) {
                    let route = [p,p+along*9,p+along*9+sea*2,p+sea*2]
                    person.patrol(Patrol(route:route,speed:1.04+Float(i)*0.09,next:1))
                }
                result.append(person)
            }
        }
        return result
    }
}
