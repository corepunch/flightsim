import Foundation

/// A host bundles just the catalogues it uses. Command-line checks read
/// the same relative path from the source checkout.
enum LCBuildingResources {
    static let textures = "plugins/buildings/textures"
    static let directory = architecture(containing:"catalog.json")

    static func architecture(containing file: String) -> URL {
        let files = FileManager.default
        let cwd = URL(fileURLWithPath:files.currentDirectoryPath)
        let roots = [Bundle.main.resourceURL?.appendingPathComponent(textures),
                     cwd.appendingPathComponent(textures),cwd.appendingPathComponent("textures")]
        for root in roots {
            if let url = root?.appendingPathComponent("architecture",isDirectory:true),
               files.fileExists(atPath:url.appendingPathComponent(file).path) {
                return url
            }
        }
        fatalError("Missing \(file) in \(textures)/architecture")
    }
}
