import Foundation
import simd

/// Local surveys supply their own starting points in the same metre frame as the terrain.
struct DistrictLayout: Decodable {
    struct Pose: Decodable {
        let position: Vec
        let yaw: Float
    }
    typealias Garage = LCGarage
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
        let layout = try DistrictLayout.decode(content)
        try CityResources(directory:directory,dataDirectories:dataDirectories,garages:layout.garages ?? []).select()
        return Survey(directory:directory,layout:layout)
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

    // Bundles use the game ID. Headless tools read from the source checkout.
    static let dataDirectories = [
        Bundle.main.resourceURL?.appendingPathComponent("Games/HarborDistrict/Data"),
        URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("games/harbor-district/Data")
    ].compactMap { $0 }

    static func dataDirectory() throws -> URL {
        guard let directory = dataDirectories.first(where:{ FileManager.default.fileExists(atPath:$0.path) })
        else { throw CocoaError(.fileNoSuchFile) }
        return directory
    }

}

extension LCGarage {
    var restricted: Bool {
        switch access {
        case "private", "customers", "permit", "no", "delivery": return true
        default: return false
        }
    }
}
