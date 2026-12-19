import Foundation

/// Survey clients can supply a fitted facade catalogue alongside the app.
enum LCBuildingResources {
    static let directory = Bundle.main.resourceURL!.appendingPathComponent("Architecture",isDirectory:true)
}
