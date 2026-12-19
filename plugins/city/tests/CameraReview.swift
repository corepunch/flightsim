import Foundation
import SceneKit
import simd

/// Exercise the production scene and cell eviction at street and overhead distances.
@main struct ReviewCamera {
    static func main() throws {
        let map = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath:$0,isDirectory:true) }
        if let map { try HarborData.selectMap(map) }
        let data = try HarborData.missions()
        let world = try World(content:data)
        let view = HarborRenderer(world:world)
        guard let camera = view.camera.camera else { preconditionFailure("Missing city camera") }
        precondition(camera.technique == nil, "The city camera must render without post-processing")
        if world.city.elevatedRail != nil { try checkUnderStation(world.city,view) }
        let renderer = view.worldScene.renderer!
        let root = view.scene.rootNode
        precondition(renderer.node.parent === root)
        func nodes(_ name:String) -> [SCNNode] {
            renderer.node.childNodes(passingTest:{ node,_ in node.name == name })
        }
        let start = world.player.position
        for site in [start,Vec(-410,-380),.zero,start] {
            for altitude: Float in [2,220] {
                var pose = matrix_identity_float4x4
                pose.columns.3 = [site.x,altitude,site.y,1]
                view.update(world:world,dt:1/60,viewport:CGSize(width:1280,height:720),cameraPose:pose)
                let terrain = nodes("CityMap:terrain")
                let archive = world.city.archive
                let center = archive.cell(site)
                let cells = (0..<archive.grid.rows).flatMap { z in
                    (0..<archive.grid.columns).map { x in Vec(Float(x-center.x),Float(z-center.y)) }
                }
                precondition(terrain.count == cells.filter { simd_length_squared($0)<=43 }.count)
                precondition(terrain.allSatisfy {
                    guard let geometry = $0.geometry else { return false }
                    return !geometry.sources(for:.color).isEmpty && !geometry.elements.isEmpty
                })
                precondition(nodes("CityMap:fixtures").count == cells.filter { all(simd_abs($0) .<= 2) }.count)
                if site == start {
                    precondition(!nodes("CityMap:buildings").isEmpty)
                    precondition(nodes("CityMap:fixtures").contains { !$0.childNodes.isEmpty })
                }
                precondition(nodes("StreetBlock:district").isEmpty && nodes("HarborRoad:asphalt").isEmpty)
            }
        }
        view.worldScene.renderer = nil
        precondition(renderer.node.parent == nil)
        view.worldScene.renderer = renderer
        precondition(renderer.node.parent === root)
        print("PASS: street and overhead views stream city cells through WorldScene.")
    }

    private static func checkUnderStation(_ city: CityMap,_ view: HarborRenderer) throws {
        guard let rail = city.elevatedRail, let station = rail.stations.first else {
            throw NSError(domain:"The camera check needs the playable elevated rail map",code:1)
        }
        var lowest: Float = .infinity
        for heading: Float in [-1,1] {
            let axis = station.along*heading
            let forward = SIMD3<Float>(axis.x,0,axis.y)
            var previous: Float?
            for offset in stride(from:Float(-18),through:18,by:0.25) {
                let center = station.center+axis*(offset+8.7)
                let car = SIMD3<Float>(center.x,city.bed(center),center.y)
                var rig = FollowCamera()
                rig.followCar(at:car)
                let frame = rig.frame(player:car,forward:forward,pitch:0)
                let eye = view.followEye(frame,in:city)
                let height = eye.y
                lowest = min(lowest,height)
                let underMezzanine = abs(offset)<5.25
                let outsideStation = abs(offset)>15
                guard abs(distance(eye.xz,frame.focus.xz)-8.7)<0.02,
                      !underMezzanine || height<=ElevatedRail.Station.mezzanine-0.32-RailCameraClearance.margin+0.001,
                      !outsideStation || abs(height-4.7)<0.02,
                      previous.map({ abs($0-height)<0.26 }) ?? true else {
                    throw NSError(domain:"Station chase camera clearance at \(offset) m heading \(heading), eye \(eye)",code:1)
                }
                previous = height
            }
        }
        let approach = station.center+station.along*42
        let track = rail.tracks[0].points
        let projections = zip(track,track.dropFirst()).map { a,b in
            let span = b-a
            return a+span*clamp(dot(approach-a,span)/dot(span,span),0,1)
        }
        let underTrack = projections.min { distance($0,approach)<distance($1,approach) }!
        let pitch: Float = -0.5
        let center = underTrack+station.along*(8.7*cos(pitch))
        let car = SIMD3<Float>(center.x,city.bed(center),center.y)
        var rig = FollowCamera()
        rig.followCar(at:car)
        let frame = rig.frame(player:car,forward:[station.along.x,0,station.along.y],pitch:pitch)
        let eye = view.followEye(frame,in:city)
        guard distance(eye.xz,underTrack)<0.02, eye.y<rail.height-0.60 else {
            throw NSError(domain:"High chase camera passed through the elevated deck at \(eye)",code:1)
        }
        print("PASS: elevated rail chase camera keeps its 8.7 m reach, changes height smoothly and clears the mezzanine (minimum \(lowest) m).")
    }
}
