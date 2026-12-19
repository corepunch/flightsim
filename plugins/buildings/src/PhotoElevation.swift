import Foundation

/// A facade photograph repeats at its pixel aspect. A short remainder is
/// cropped from the same plate. A wall narrower than one photograph keeps
/// that crop over the windows. Marks stay in the photograph's frame.
struct PhotoElevation {
    struct Source {
        let record: LCPhotoRecord
        let levels: Int
        let slot: Int
        /// Pixel width divided by pixel height.
        let aspect: Float
    }

    struct Tile {
        let area: FacadeRect
        let coverage: Float
        /// Texture u at the wall-left edge. Repeats start at 1. A lone crop
        /// slides so the visible span still covers a window.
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
    let source: Source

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
        let choices = pool.filter { abs($0.levels-floors.count)<=best+1 }
        let seed = Int(FacadeImage.mix(plan.seed))
        source = choices[seed%choices.count]
        area = face
    }

    /// Full tiles are one photograph wide. The last tile shows only the
    /// fraction of the plate that fits, still at the photographed aspect.
    /// One tile shorter than the photograph moves onto the windows instead
    /// of keeping an empty edge.
    var tiles: [Tile] {
        let natural = area.height*source.aspect
        guard natural>0.05, area.width>0 else { return [Tile(area:area,coverage:1,anchor:1)] }
        if area.width+0.001<natural {
            let c = area.width/natural
            return [Tile(area:area,coverage:c,anchor:cropAnchor(c))]
        }
        var tiles = [Tile]()
        var x = area.l
        while area.r-x>0.001 {
            let w = min(natural,area.r-x)
            tiles.append(Tile(area:FacadeRect(l:x,r:x+w,b:area.b,t:area.t),coverage:w/natural,anchor:1))
            x += w
        }
        return tiles
    }

    /// Texture u at wall-left for a single crop of `coverage`. Prefer the
    /// span that covers the most window, then the span nearest the middle.
    private func cropAnchor(_ coverage: Float) -> Float {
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
        source.record.plate(in:tile.area,slot:source.slot,skyline:detail == .skyline,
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
