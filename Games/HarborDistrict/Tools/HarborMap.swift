import Foundation

/// Snapshot the same placements as the simulation, including procedural scenery.
@main struct HarborMap: Encodable {
    struct Mark: Encodable {
        let kind: String
        let center: Vec
        var half: Vec? = nil
        var outline: [Vec]? = nil
        var onDeck = false
    }

    let limit: Float
    let crop: [Float]
    let shores: [[Vec]]
    let marks: [Mark]
    let blocks: [[Vec]]
    let route: [Vec]

    static func main() throws {
        let directory = try HarborDistrictDefinition.dataDirectory()
        let world = try World(content:Data(contentsOf:directory.appendingPathComponent("missions.json")))
        var marks = world.lots.map { lot -> Mark in
            let h = lot.size/2
            let outline = [Vec(-h.x,-h.y),Vec(h.x,-h.y),Vec(h.x,h.y),Vec(-h.x,h.y)]
                .map { lot.center+lot.transform.rotate($0) }
            return Mark(kind:"building",center:lot.center,half:h,outline:outline)
        }
        marks += Marina.piers.map { Mark(kind:"pier",center:$0.center,half:$0.half) }
        func planting(_ p: HarborPlanting) -> Mark {
            Mark(kind:p.kind == .tree ? "tree" : "shrub",center:p.position)
        }
        marks += world.district.blocks.flatMap(\.plantings).map(planting)
        marks += world.roads.blocks.flatMap(\.plantings).map(planting)
        marks += world.furnishings.map { Mark(kind:$0.kind.rawValue,center:$0.center) }
        marks += Coast.umbrellas.map { Mark(kind:"parasol",center:$0.center) }
        marks += Coast.furnishings.map { Mark(kind:$0.kind.rawValue,center:$0.center,onDeck:Marina.onPier($0.center)) }
        marks += (Coast.palms+Coast.harborTrees+world.roads.verge).map { Mark(kind:"tree",center:$0) }
        marks += Coast.shrubs.map { Mark(kind:"shrub",center:$0) }
        marks += world.fleet.vessels.filter(\.anchored).map {
            let half = abs(cos($0.yaw)) < 0.5 ? Vec($0.half.y,$0.half.x) : $0.half
            return Mark(kind:"berth",center:$0.position,half:half)
        }
        marks.append(Mark(kind:"circle",center:HarborCircle.market.center,
                          half:Vec(repeating:HarborCircle.market.island)))
        let low = world.roads.low, high = world.roads.high
        let map = Self(limit:world.extent,crop:[low.x,low.y,high.x,high.y],
                       shores:Coast.shores(low:low,high:high),marks:marks,
                       blocks:world.roads.blocks.map(\.outline),
                       route:world.roads.trafficPath(from:"westGate",to:"eastGate") ?? [])
        try JSONEncoder().encode(map).write(to:URL(fileURLWithPath:CommandLine.arguments[1]),options:.atomic)
    }
}
