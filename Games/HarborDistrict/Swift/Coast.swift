import Foundation
import simd

/// Walking, swimming and the visible sand all use the same height field.
enum Coast {
    static let seaLevel: Float = -1.15
    struct Beach {
        let center: Vec
        let yaw: Float
        var picnic = false
        var loungers = true
    }

    static let beaches: [Beach] = [
        .init(center:[-48,-138],yaw:0,picnic:true), .init(center:[0,-138],yaw:0),
        .init(center:[48,-138],yaw:0), .init(center:[138,0],yaw:.pi/2,picnic:true),
        .init(center:[0,138],yaw:.pi), .init(center:[-138,48],yaw:-.pi/2,loungers:false)
    ]

    /// The same horizontal frame orients a cooked prop on the sand and
    /// keeps its footprint fixed when the visible detail level changes.
    struct Furnishing {
        enum Kind: String, CaseIterable {
            case lounger, loungerRaised, picnicTable, lifeRing

            var half: Vec {
                switch self {
                case .lounger,.loungerRaised: return [0.33,0.98]
                case .picnicTable: return [0.96,0.83]
                case .lifeRing: return [0.39,0.13]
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
        for pier in Marina.piers {
            let p = pier.center + Vec(pier.half.x+0.95,pier.half.y+1.9)
            items.append(.init(kind:.lifeRing,center:p,front:-pier.ahead))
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

    static let harborTrees: [Vec] = [[74,-125],[79,-129],[93,-126],[100,-124]]
    static let shrubs: [Vec] = (palms+harborTrees).enumerated().flatMap { index, trunk -> [Vec] in
        guard index.isMultiple(of:3) || index >= palms.count else { return [] }
        let inland: Vec = abs(trunk.y) > abs(trunk.x)
            ? [0,trunk.y > 0 ? -1 : 1] : [trunk.x > 0 ? -1 : 1,0]
        let along = Vec(-inland.y,inland.x)
        return [trunk+inland*0.9, trunk+inland*1.25+along*0.85, trunk+inland*0.65-along*0.93]
    }

    static func outsideCity(_ p: Vec) -> Float {
        length(simd_max(simd_abs(p)-CityLayout.limit,.zero))
    }

    static func bed(_ p: Vec) -> Float {
        let d = outsideCity(p)
        if d == 0 { return 0 }
        if d < 48 {
            let width = 26 + 3*sin(p.x*0.09+p.y*0.057) + 2*cos(p.y*0.13-p.x*0.03)
            let slope = d/width
            return max(-4,seaLevel*slope - max(0,d-width)*0.20)
        }
        return -4
    }

    static func depth(_ p: Vec) -> Float { max(0,seaLevel-bed(p)) }
    static func swimBlend(_ p: Vec) -> Float { clamp((depth(p)-0.84)/0.42,0,1) }
    static func canRest(_ p: Vec) -> Bool { outsideCity(p)>2 && bed(p)>seaLevel+0.20 }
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
