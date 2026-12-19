import Foundation
import simd

/// Local surveys supply their own starting points in the same metre frame as the terrain.
struct DistrictLayout: Decodable {
    struct Pose: Decodable {
        let position: Vec
        let yaw: Float
    }
    struct Garage: Decodable {
        let center, inward: Vec
        let width, depth, lintel: Float
        let exit: Bool?
        let maxHeight: Float?
        let access: String?
        var restricted: Bool {
            switch access {
            case "private", "customers", "permit", "no", "delivery": return true
            default: return false
            }
        }
        var across: Vec { [-inward.y,inward.x] }
    }
    let garages: [Garage]?
    let credit: String
    enum City: String, Decodable { case smena = "Smena" }
    let city: City
    let player: Pose

    static func decode(_ data: Data) throws -> Self {
        let layout = try JSONDecoder().decode(Self.self,from:data)
        for garage in layout.garages ?? [] {
            guard abs(simd_length(garage.inward)-1)<0.001, garage.width>2.5,
                  garage.depth>6, garage.lintel>2.5, (garage.maxHeight ?? 1)>0 else { throw CocoaError(.fileReadCorruptFile) }
        }
        guard !layout.credit.isEmpty, layout.player.yaw.isFinite
        else { throw CocoaError(.fileReadCorruptFile) }
        return layout
    }
}

enum HarborData {
    struct Survey {
        let directory: URL
        let layout: DistrictLayout
    }
    private static var requested: URL?
    static let survey = Result<Survey,Error> {
        let directory = try requested ?? dataDirectory().appendingPathComponent("Maps/Smena",isDirectory:true)
        let content = try Data(contentsOf:directory.appendingPathComponent("layout.json"))
        return Survey(directory:directory,layout:try DistrictLayout.decode(content))
    }

    // The survey, collision indices and shared render materials live for the process.
    static func selectMap(_ directory: URL?) throws {
        requested = directory
        let current = try survey.get()
        guard directory == nil || current.directory == directory
        else { throw CocoaError(.fileReadInvalidFileName) }
    }

    static func missions() throws -> Data {
        try Data(contentsOf:survey.get().directory.appendingPathComponent("missions.json"))
    }

    static func dataDirectory() throws -> URL {
        let relative = "Games/HarborDistrict/Data"
        let files = FileManager.default
        let roots = [Bundle.main.resourceURL,URL(fileURLWithPath:files.currentDirectoryPath)]
        guard let directory = roots.compactMap({ $0?.appendingPathComponent(relative) })
            .first(where:{ files.fileExists(atPath:$0.path) }) else { throw CocoaError(.fileNoSuchFile) }
        return directory
    }

}
