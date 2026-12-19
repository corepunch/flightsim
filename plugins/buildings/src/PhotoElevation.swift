import Foundation

/// Each plate is used once, at its pixel aspect, before the next plate in
/// the same series. A series is one finish: `facade_office_b` joins
/// `facade_office`. When those plates change the bay spacing, the wall uses
/// them instead of copying the full source grid. A photograph with no such
/// plates stands alone. A short remainder is cropped. A wall narrower than
/// one photograph keeps that crop over the windows. Marks stay in the
/// photograph's frame.
struct PhotoElevation {
    struct Source {
        let record: LCPhotoRecord
        let levels: Int
        let slot: Int
        /// Pixel width divided by pixel height.
        let aspect: Float
    }

    struct Tile {
        let source: Source
        let area: FacadeRect
        let coverage: Float
        /// Texture u at the wall-left edge. A full plate starts at 1. A lone
        /// crop slides so the visible span still covers a window.
        let anchor: Float
    }

    private static let records: [LCPhotoRecord] = {
        let path = LCBuildingResources.directory.deletingLastPathComponent().appendingPathComponent("facades")
        return LCPhotoRecord.records(in:path.path)
    }()
    static let catalog: [Source] = {
        var sources = [Source]()
        for record in records where record.role == .upper || record.role == .office || record.role == .strip {
            // Count disjoint rows of glass, allowing for uneven sills.
            let windows = (0..<record.featureCount).map { record.feature(at:$0) }
                .filter { $0.kind == LCFeatureKind.window.rawValue }.sorted { $0.v0<$1.v0 }
            var top: Float = -1, levels = 0
            for window in windows {
                if window.v0>=top { levels += 1 }
                top = max(top,window.v1)
            }
            guard levels>0, record.rows==1 else { continue }
            let pixels = Self.pixelSize(record.path)
            sources.append(Source(record:record,levels:levels,slot:CityMesh.elevationStart+sources.count,
                                  aspect:Float(pixels.0)/Float(pixels.1)))
        }
        precondition(!sources.isEmpty,"No upper elevations in the Buildings catalogue")
        return sources
    }()

    let area: FacadeRect
    /// Plates of one finish that can share this wall.
    let choices: [Source]
    private let mix: UInt32

    /// The plate at the wall's left. Callers that draw use each tile's source.
    var source: Source { tiles[0].source }

    init(_ plan: RegionalBuilding, run: RegionalBuilding.Run, floors: Range<Int>) {
        let face = FacadeRect(l:run.left,r:run.right,b:plan.floorBase(floors.lowerBound),
                              t:plan.floorBase(floors.upperBound))
        // Fixed footprints use one complete front. Prefer a portrait plate
        // on a tower and keep low buildings close to the measured row count.
        let candidates = Self.catalog
        let role: LCTextureRole
        if floors.count>=8 && face.height>face.width { role = .strip }
        else if plan.style == .office || (plan.style == .modern && face.width>=face.height) { role = .office }
        else { role = .upper }
        let preferred = candidates.filter { $0.record.role==role }
        let pool = preferred.isEmpty ? candidates : preferred
        let best = pool.map { abs($0.levels-floors.count) }.min()!
        let matched = pool.filter { abs($0.levels-floors.count)<=best+1 }
        let mixed = FacadeImage.mix(plan.seed)
        let primary = matched[Int(mixed)%matched.count]
        let series = Self.series(primary.record.name)
        let siblings = matched.filter { Self.series($0.record.name)==series }
        choices = Self.rhythm(siblings.isEmpty ? [primary] : siblings)
        mix = mixed == 0 ? 1 : mixed
        area = face
    }

    /// `facade_office_b` is another plate of `facade_office`. Anything else
    /// is its own series, so brick and stucco are not mixed along one wall.
    static func series(_ name: String) -> String {
        guard let suffix = name.range(of:#"_[a-z]$"#,options:.regularExpression) else { return name }
        return String(name[..<suffix.lowerBound])
    }

    /// Bay gaps as a fraction of plate height, from the fullest window row.
    /// A crop of one photograph keeps its pixel gap. A widened pier does not.
    static func columnGaps(_ source: Source) -> [Float] {
        var rows = [[(u0: Float, u1: Float, v0: Float)]]()
        let record = source.record
        for index in 0..<record.featureCount {
            let mark = record.feature(at:index)
            guard mark.kind == LCFeatureKind.window.rawValue else { continue }
            let window = (u0:mark.u0, u1:mark.u1, v0:mark.v0)
            if let row = rows.firstIndex(where: { abs($0[0].v0-mark.v0)<0.04 }) {
                rows[row].append(window)
            } else {
                rows.append([window])
            }
        }
        guard let row = rows.max(by: { $0.count<$1.count }) else { return [] }
        let ordered = row.sorted { $0.u0<$1.u0 }
        return zip(ordered, ordered.dropFirst()).map { left, right in (right.u0-left.u1)*source.aspect }
    }

    /// Plates whose bays are spaced differently from the source photograph.
    /// A crop that keeps the photographed gap stays with that photograph.
    static func rhythm(_ family: [Source]) -> [Source] {
        guard let donor = family.first(where: { series($0.record.name)==$0.record.name }) else { return family }
        let donorGaps = columnGaps(donor)
        guard let donorPitch = median(donorGaps), donorPitch>0 else { return family }
        let limit = max(0.012, donorPitch*0.2)
        let varied = family.filter { source in
            guard source.record.name != donor.record.name else { return false }
            let gaps = columnGaps(source)
            guard let lo = gaps.min(), let hi = gaps.max() else { return false }
            return hi-donorPitch>limit || donorPitch-lo>limit
        }
        return varied.isEmpty ? family : varied
    }

    private static func median(_ values: [Float]) -> Float? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count/2
        if sorted.count%2==1 { return sorted[mid] }
        return (sorted[mid-1]+sorted[mid])/2
    }

    private func choice(_ index: Int) -> Source {
        let pool = choices
        let n = pool.count
        if n<=1 { return pool[0] }
        var order = Array(0..<n)
        var state = mix
        for i in 0..<n {
            state = state&*1103515245&+12345
            let j = i+Int(state%UInt32(n-i))
            order.swapAt(i,j)
        }
        return pool[order[index%n]]
    }

    /// Full tiles are one photograph wide. The last tile shows only the
    /// fraction of the plate that fits, still at the photographed aspect.
    /// One tile shorter than the photograph moves onto the windows instead
    /// of keeping an empty edge.
    var tiles: [Tile] {
        let first = choice(0)
        let natural = area.height*first.aspect
        guard natural>0.05, area.width>0 else {
            return [Tile(source:first,area:area,coverage:1,anchor:1)]
        }
        if area.width+0.001<natural {
            let c = area.width/natural
            return [Tile(source:first,area:area,coverage:c,anchor:cropAnchor(first,c))]
        }
        var tiles = [Tile]()
        var x = area.l
        var index = 0
        while area.r-x>0.001 {
            let plate = choice(index)
            let span = max(area.height*plate.aspect,0.05)
            let w = min(span,area.r-x)
            tiles.append(Tile(source:plate,area:FacadeRect(l:x,r:x+w,b:area.b,t:area.t),
                              coverage:w/span,anchor:1))
            x += w
            index += 1
        }
        return tiles
    }

    /// Texture u at wall-left for a single crop of `coverage`. Prefer the
    /// span that covers the most window, then the span nearest the middle.
    private func cropAnchor(_ source: Source,_ coverage: Float) -> Float {
        let c = min(1,max(coverage,0.0001))
        var windows = [(Float,Float)]()
        let record = source.record
        for i in 0..<record.featureCount {
            let mark = record.feature(at:i)
            if mark.kind == LCFeatureKind.window.rawValue { windows.append((mark.u0,mark.u1)) }
        }
        if windows.isEmpty { return (1+c)/2 }
        var candidates = [c,1,(1+c)/2]
        for (u0,u1) in windows {
            candidates.append(min(1,max(c,u1)))
            candidates.append(min(1,max(c,u0+c)))
        }
        func covered(_ anchor: Float) -> Float {
            let a = anchor-c, b = anchor
            return windows.reduce(Float(0)) { sum,w in sum+max(0,min(b,w.1)-max(a,w.0)) }
        }
        return candidates.max { lhs,rhs in
            let a = covered(lhs), b = covered(rhs)
            if abs(a-b)>0.0001 { return a<b }
            return abs(lhs-c/2-0.5)>abs(rhs-c/2-0.5)
        } ?? (1+c)/2
    }

    func plate(for tile: Tile,_ detail: BuildingDetail = .close) -> LCPlate {
        tile.source.record.plate(in:tile.area,slot:tile.source.slot,skyline:detail == .skyline,
                                 coverage:tile.coverage,anchor:tile.anchor)
    }

    /// Every tile's openings, for hit tests. Draw with `plate(for:)` so each
    /// tile keeps its own UV frame.
    func plate(_ detail: BuildingDetail = .close) -> LCPlate {
        let parts = tiles.map { plate(for:$0,detail) }
        var merged = parts[0]
        for extra in parts.dropFirst() {
            merged.openings.append(contentsOf:extra.openings)
            merged.balconies.append(contentsOf:extra.balconies)
            merged.signs.append(contentsOf:extra.signs)
        }
        return merged
    }

    /// JPEG SOF width and height. The manifest does not store pixel aspect.
    private static func pixelSize(_ path: String) -> (Int,Int) {
        guard let data = try? Data(contentsOf:URL(fileURLWithPath:path)) else {
            preconditionFailure("Missing facade \(path)")
        }
        let bytes = [UInt8](data)
        var i = 2
        while i+8<bytes.count {
            if bytes[i] != 0xFF { i += 1; continue }
            let marker = bytes[i+1]
            if marker == 0xD8 || marker == 0xD9 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) {
                i += 2
                continue
            }
            let length = Int(bytes[i+2])<<8 | Int(bytes[i+3])
            if marker == 0xC0 || marker == 0xC1 || marker == 0xC2 {
                let h = Int(bytes[i+5])<<8 | Int(bytes[i+6])
                let w = Int(bytes[i+7])<<8 | Int(bytes[i+8])
                precondition(w>0 && h>0,"Empty facade \(path)")
                return (w,h)
            }
            guard length>=2 else { break }
            i += 2+length
        }
        preconditionFailure("No JPEG size in \(path)")
    }
}
