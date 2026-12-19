import Foundation

/// A full photograph spans one uninterrupted face. Its marks, including
/// the irregular spaces between windows, belong to the photograph.
struct PhotoElevation {
    struct Source {
        let record: LCPhotoRecord
        let levels: Int
        let slot: Int
    }

    private static let records: [LCPhotoRecord] = {
        let path = LCBuildingResources.directory.deletingLastPathComponent().appendingPathComponent("Facades")
        return LCPhotoRecord.records(in:path.path)
    }()
    static let walls = records.filter { $0.role == .wall }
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
            sources.append(Source(record:record,levels:levels,slot:CityMesh.elevationStart+sources.count))
        }
        precondition(!sources.isEmpty && !walls.isEmpty,"No upper elevations in the Buildings catalogue")
        return sources
    }()

    let area: FacadeRect
    let source: Source
    let lining: Int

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
        lining = CityMesh.sidePhotoStart+(seed >> 8)%Self.walls.count
        area = face
    }

    func plate(_ detail: BuildingDetail = .close) -> LCPlate {
        if detail == .skyline { return LCPlate(photo:.init(slot:source.slot)) }
        return source.record.plate(in:area,slot:source.slot,lining:lining)
    }
}
