import Foundation
@testable import HarborSimulation

struct PlacementTests {
    static func check() throws {
        try checkLocalLayout()
        let architecture = ArchitectureCatalog.directory
        for image in FacadeImage.allCases {
            let fit = image.fit
            precondition(fit.columns>=2 && fit.rows>=4)
            precondition(fit.left>0 && fit.left<fit.right)
            precondition(fit.head>0 && fit.sill>fit.head && fit.sill<1)
            precondition(FileManager.default.fileExists(atPath:architecture.appendingPathComponent(fit.name+".jpg").path))
        }
        let street = ArchitectureCatalog.shared.bays.map(\.name)
        for photo in street + ArchitectureCatalog.shared.panels.map(\.name) {
            precondition(FileManager.default.fileExists(atPath:architecture.appendingPathComponent(photo+".jpg").path))
        }

        let map = try CityMap.packaged.get()
        let tree = map.fixtures.first { $0.kind == .tree }!
        precondition(map.blocks(tree.center,radius:0.1))
        let plans = try map.architecture.plans(56)
        for plan in plans {
            precondition(plan.low.y < plan.high.y)
            for i in stride(from:0,to:plan.roof.count,by:3) {
                let v = plan.roof[i..<i+3].map { plan.outline[Int($0)] }
                let a = v[1]-v[0], b = v[2]-v[0]
                precondition(a.y*b.x >= a.x*b.y)
            }
        }
        // A concave roof must retain its courtyard cut, in either winding.
        let l: [Vec] = [[0,0],[4,0],[4,1],[1,1],[1,3],[0,3]]
        for outline in [l,Array(l.reversed())] {
            let faces = SurfaceContour.triangles(outline)!
            var area: Float = 0
            for face in faces {
                let a = outline[face[1]]-outline[face[0]], b = outline[face[2]]-outline[face[0]]
                area += (a.y*b.x-a.x*b.y)/2
            }
            precondition(area == 6)
        }
        let root = try HarborData.dataDirectory()
        for retired in ["district.json","buildings.json","roads.json","Facades","Traffic"] {
            precondition(!FileManager.default.fileExists(atPath:root.appendingPathComponent(retired).path))
        }
        func mapPackages(in directory: URL) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
                .filter { FileManager.default.fileExists(atPath:$0.appendingPathComponent("terrain.plan").path) }
        }
        let looseMaps = try mapPackages(in:root)
        precondition(looseMaps.isEmpty)
        let maps = root.appendingPathComponent("Maps")
        let packages = try mapPackages(in:maps)
        precondition(Set(packages.map(\.lastPathComponent)) == ["Smena"])
        for package in packages {
            let files = try FileManager.default.contentsOfDirectory(atPath:package.path)
            precondition(!files.contains { $0.hasSuffix(".mesh") || $0.hasSuffix(".scn") })
        }
    }

    private static func checkLocalLayout() throws {
        let pose = #"{"position":[10,-20],"yaw":1.5}"#
        let layout = #"{"city":"Smena","credit":"Survey","player":\#(pose)}"#
        let valid = try DistrictLayout.decode(Data(layout.utf8))
        precondition(valid.player.position == Vec(10,-20))
        for (old,new) in [("Smena","unknown"),("player","unknown"),("Survey",""),("1.5","null")] {
            let invalid = Data(layout.replacingOccurrences(of:old,with:new).utf8)
            precondition((try? DistrictLayout.decode(invalid)) == nil)
        }
    }
}
