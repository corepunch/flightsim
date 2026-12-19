import Foundation

/// A host bundles just the catalogues it uses. Command-line checks read
/// the same relative path from the source checkout.
enum LCBuildingResources {
    static let textures = "Plugins/Buildings/Textures"
    static let directory: URL = {
        let files = FileManager.default
        let roots = [Bundle.main.resourceURL,URL(fileURLWithPath:files.currentDirectoryPath)]
        for root in roots {
            if let url = root?.appendingPathComponent(textures+"/Architecture",isDirectory:true),
               files.fileExists(atPath:url.appendingPathComponent("catalog.json").path) {
                return url
            }
        }
        fatalError("Missing building catalogue in \(textures)/Architecture")
    }()
}
