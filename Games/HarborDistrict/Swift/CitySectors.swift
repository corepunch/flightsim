import simd

/// The immutable layout assigns one slot to each placement. A slot keeps all
/// its solids together so a doorway and its overhang survive deduplication.
struct CitySectors {
    private typealias Cell = SIMD2<Int>
    private struct Entry {
        let first: Cell
        let slot: Int
    }
    private struct Sector {
        var buildings = [Entry]()
        var props = [Entry]()
    }
    private let buildings: [[BuildingSolid]]
    private var grid = [Cell:Sector]()

    private static func cell(_ p: Vec) -> Cell {
        let roads = HarborDistrictDefinition.centers
        let width = roads[1] - roads[0]
        return Cell((p / width).rounded(.down))
    }

    init(lots: [Lot], furnishings: [HarborStreetFurnishing]) {
        buildings = lots.map(\.solids)
        for (i,walls) in buildings.enumerated() {
            // Include the full canopy even where it extends beyond the lot.
            let low = walls.reduce(lots[i].lower) { simd_min($0,$1.lower) }
            let high = walls.reduce(lots[i].upper) { simd_max($0,$1.upper) }
            insert(low,high,slot:i,into:\.buildings)
        }
        for (i,item) in furnishings.enumerated() where item.lift == 0 {
            insert(item.center-item.half,item.center+item.half,slot:i,into:\.props)
        }
    }

    private mutating func insert(_ low: Vec, _ high: Vec, slot: Int, into key: WritableKeyPath<Sector,[Entry]>) {
        let first = Self.cell(low), last = Self.cell(high)
        let entry = Entry(first:first,slot:slot)
        for y in first.y...last.y {
            for x in first.x...last.x {
                grid[Cell(x,y),default:Sector()][keyPath:key].append(entry)
            }
        }
    }

    /// Visit each placement only at the first cell shared by its bounds and
    /// the query. This needs no scratch set, scan counter or mutable frame state.
    private func contains(_ low: Vec, _ high: Vec, in key: KeyPath<Sector,[Entry]>, where matches: (Int) -> Bool) -> Bool {
        let first = Self.cell(low), last = Self.cell(high)
        for y in first.y...last.y {
            for x in first.x...last.x {
                let cell = Cell(x,y)
                guard let sector = grid[cell] else { continue }
                for entry in sector[keyPath:key] {
                    guard x == max(first.x,entry.first.x), y == max(first.y,entry.first.y) else { continue }
                    if matches(entry.slot) { return true }
                }
            }
        }
        return false
    }

    func containsLot(from a: Vec, to b: Vec, margin: Float, where matches: (Int) -> Bool) -> Bool {
        contains(simd_min(a,b)-margin,simd_max(a,b)+margin,in:\.buildings,where:matches)
    }

    func containsSolid(from a: Vec, to b: Vec, margin: Float, where matches: (BuildingSolid) -> Bool) -> Bool {
        containsLot(from:a,to:b,margin:margin) { buildings[$0].contains(where:matches) }
    }

    func containsProp(near p: Vec, margin: Float, where matches: (Int) -> Bool) -> Bool {
        contains(p-margin,p+margin,in:\.props,where:matches)
    }
}

extension CityLayout {
    /// Sweep the camera boom against walls, including overhead porch slabs.
    func cameraScale(focus: SIMD3<Float>, boom: SIMD3<Float>) -> Float {
        let origin = Vec(focus.x,focus.z)
        var scale: Float = 1
        _ = sectors.containsSolid(from:origin,to:origin+Vec(boom.x,boom.z),margin:0.28) { solid in
            let low = SIMD3<Float>(solid.lower.x,solid.base,solid.lower.y)-0.28
            let high = SIMD3<Float>(solid.upper.x,solid.height,solid.upper.y)+0.28
            var enter: Float = 0, exit: Float = 1
            for axis in 0..<3 {
                if abs(boom[axis]) < 0.0001 {
                    if focus[axis] < low[axis] || focus[axis] > high[axis] { return false }
                } else {
                    let a = (low[axis]-focus[axis])/boom[axis]
                    let b = (high[axis]-focus[axis])/boom[axis]
                    enter = max(enter,min(a,b))
                    exit = min(exit,max(a,b))
                    if enter > exit { return false }
                }
            }
            scale = min(scale,max(0.1,enter-0.045))
            return scale == 0.1
        }
        return scale
    }

    func canFly(at position: Vec, height: Float) -> Bool {
        (height > 0 || Coast.outsideCity(position) == 0) &&
        !sectors.containsLot(from:position,to:position,margin:1.3) { slot in
            let lot = lots[slot]
            if let arc = lot.arc {
                let p = arc.local(lot.transform.unrotate(position-lot.center))
                if arc.outside(p,margin:1.3) { return false }
            }
            return height < lot.height + 1.8 && position.x > lot.lower.x - 1.3
                && position.x < lot.upper.x + 1.3 && position.y > lot.lower.y - 1.3
                && position.y < lot.upper.y + 1.3
        }
    }
}
