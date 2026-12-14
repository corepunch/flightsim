import Foundation
import SceneKit
import Metal
import AppKit

@main struct ReviewStreetProps {
    static func main() throws {
        let w = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let v = CityRenderer(world:w)
        let r = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
        r.scene=v.scene
        r.pointOfView=v.camera
        w.npcs.removeAll(); w.cars.removeAll(); w.photoMode=true
        let output = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "/tmp",isDirectory:true)
        let expected = HarborStreetFurnishing.Kind.allCases.map { "Street:"+$0.rawValue }
        func checkPropTransforms(_ detail: String) {
            var nodes = [SCNNode]()
            v.scene.rootNode.enumerateChildNodes { node,_ in
                if node.name?.hasPrefix("Street:") == true { nodes.append(node) }
            }
            func matches(_ actual: Float, _ expected: Float) -> Bool {
                actual.isFinite && abs(actual-expected) <= 1e-4
            }
            for prop in w.furnishings {
                let expectedY = HarborPavement.slab+prop.lift
                guard let index = nodes.firstIndex(where: { node in
                    guard node.name == "Street:\(prop.kind.rawValue)" else { return false }
                    let position = node.simdWorldPosition
                    let transform = node.simdWorldTransform
                    let axis = transform.columns.2
                    let yaw = atan2(axis.x,axis.z)
                    return matches(position.x,prop.center.x) && matches(position.y,expectedY)
                        && matches(position.z,prop.center.y) && abs(shortAngle(yaw-prop.yaw)) <= 1e-4
                }) else { fatalError("No \(detail) rendered transform matches \(prop.kind) at \(prop.center)") }
                nodes.remove(at:index)
            }
            precondition(nodes.isEmpty,"Unmatched rendered street-prop nodes at \(detail)")
        }
        let mercerLoop = HarborDistrictDefinition.loop(column:1,row:1,pedestrian:true)
        for prop in w.furnishings where prop.lift == 0 {
            precondition(!w.clear(prop.center,radius:0.25),"Prop lacks collision: \(prop.kind)")
        }
        for i in mercerLoop.indices {
            let a=mercerLoop[i], b=mercerLoop[(i+1)%mercerLoop.count]
            for t in 0...200 {
                let p=a+(b-a)*Float(t)/200
                precondition(!w.furnishings.contains { $0.blocks(p,radius:0.34) },"Prop blocks the patrol")
            }
        }
        for name in expected {
            guard let node=v.scene.rootNode.childNode(withName:name,recursively:true) else { fatalError("Missing \(name)") }
            // The lamp's child lens has its own bounds. Check the packed body directly.
            guard let bounds = node.geometry?.boundingBox else { fatalError("Missing mesh for \(name)") }
            precondition(Float(bounds.max.y-bounds.min.y) >= 0.1,"Missing \(name) geometry")
        }
        // Check the original seven Mercer placements against their own budget.
        w.player.position=Vec(-18,-9)
        v.update(world:w,dt:0)
        v.camera.simdPosition = [-18,2,-9]
        v.worldScene.update(forCamera:v.camera,viewport:.zero,time:0)
        checkPropTransforms("near")
        var triangles = 0, propNodes = 0
        v.scene.rootNode.enumerateChildNodes { node,_ in
            guard node.name?.hasPrefix("Street:") == true, let geometry=node.geometry else { return }
            let p = node.simdWorldPosition
            guard w.city.district.furnishings.contains(where: {
                distance($0.center,Vec(p.x,p.z)) < 0.001 && abs(p.y-HarborPavement.slab-$0.lift)<0.001
            }) else { return }
            propNodes += 1
            triangles += geometry.elements.reduce(0) { $0 + $1.primitiveCount }
        }
        precondition(propNodes == 7 && triangles <= 9_000,"Street foreground budget exceeded: \(triangles)")
        print("Street kit: \(propNodes) placements / \(triangles) near triangles.")
        func checkBake(_ geometry: SCNGeometry, _ far: SCNGeometry?) {
            let material = geometry.firstMaterial!
            let atlas = material.diffuse.contents as! CGImage
            precondition(atlas.width == atlas.height && [256,512].contains(atlas.width))
            let inset: Float = 3 / Float(atlas.width)
            if let far { precondition(far.firstMaterial === material) }
            for level in [geometry,far].compactMap({$0}) {
                let uv = level.sources(for:.texcoord)[0]
                precondition(level.sources(for:.color).isEmpty,"AO and material color belong in the bake")
                uv.data.withUnsafeBytes { bytes in
                    for i in 0..<uv.vectorCount {
                        for j in 0..<2 {
                            let t = bytes.loadUnaligned(fromByteOffset:uv.dataOffset+i*uv.dataStride+4*j,as:Float.self)
                            precondition(t >= inset && t <= 1-inset,"UV outside material bounds")
                        }
                    }
                }
            }
        }
        for kind in HarborStreetFurnishing.Kind.allCases {
            let mesh = StreetPropRenderer.Mesh(kind.rawValue)
            checkBake(mesh.near,mesh.far)
        }
        let bench = v.scene.rootNode.childNode(withName:"Street:bench",recursively:true)!
        let nearCount = bench.geometry!.elements[0].primitiveCount
        var fixtures = 0
        for room in w.city.interiors {
            let root = v.scene.rootNode.childNode(withName:"Interior:"+room.lot.placementID,recursively:true)!
            let pieces = root.childNodes.filter { $0.name?.hasPrefix("Fixture:") == true }
            for item in room.fixtures {
                let matches = pieces.filter { part in
                    let pos = part.simdPosition
                    let delta = simd_abs(Vec(pos.x,pos.z)-item.center)
                    let bounds = part.geometry!.boundingBox
                    let low = pos.y + Float(bounds.min.y)*part.simdScale.y
                    let high = pos.y + Float(bounds.max.y)*part.simdScale.y
                    return part.name == "Fixture:"+item.kind.rawValue &&
                        delta.x < item.size.x/2 && delta.y < item.size.y/2 &&
                        abs(low-GroundFloor.floor) < 0.001 && abs(high-low-item.height) < 0.001
                }
                precondition(!matches.isEmpty,"Missing \(item.kind) in \(room.lot.placementID)")
            }
            for part in pieces {
                let model = part.geometry!, lod = model.levelsOfDetail!.first!.geometry!
                precondition(lod.elements[0].primitiveCount < model.elements[0].primitiveCount)
                checkBake(model,lod)
                fixtures += 1
            }
        }
        print("Checked \(fixtures) furniture meshes across \(w.city.interiors.count) walk-in interiors.")
        w.player.position = Vec(500,500)
        v.update(world:w,dt:0)
        checkPropTransforms("far")
        precondition(bench.isHidden && bench.geometry!.elements[0].primitiveCount < nearCount)
        func shot(_ name:String,_ eye:SIMD3<Float>,_ target:SIMD3<Float>,_ fov:CGFloat) throws {
            w.player.position=Vec(eye.x,eye.z)
            let delta=target-eye
            w.cameraYaw=bearing(Vec(delta.x,delta.z))
            v.update(world:w,dt:0)
            v.camera.simdPosition=eye
            v.camera.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
            v.worldScene.update(forCamera:v.camera,viewport:.zero,time:0)
            v.camera.camera?.fieldOfView=fov
            let image=r.snapshot(atTime:0,with:CGSize(width:1360,height:768),antialiasingMode:.multisampling4X)
            guard let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),
                  let data=rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to:output.appendingPathComponent("Harbor-\(name).png"))
        }
        try shot("Mercer-Transit",[-2.15,1.85,-17],[-7.1,1.0,-11.85],52)
        try shot("Mercer-Distant",[0.5,2.4,14],[-6.4,1.15,-11.85],33)
        try shot("Mercer-Service",[-23,2.2,-0.05],[-24.7,1.15,-8.0],62)
        try shot("Mercer-Street-Props",[-1.05,3,1.1],[-13.0,2.4,-12.1],61)
        try shot("Avenue",[1.5,1.52,18.3],[6,1.04,22],48)
        try shot("Crossing",[1,2.1,5.7],[6,2.18,10],48)
        try shot("Avenue-Distant",[-3,2.4,-5.7],[5.9,1.2,21.5],36)
        try shot("Phone",[8.0,1.68,-19.8],[5.98,1.07,-20.9],54)
        try shot("News",[8.0,1.35,27.9],[5.99,0.78,27.1],44)
        try shot("Meter",[23.2,1.55,7.44],[24,0.94,5.92],49)
        try shot("Hydrant",[11,1.05,44.1],[12.10,0.65,42.02],44)
        let home = w.city.interiors.first { $0.lot.placementID == "r3c2.house-0-2" }!
        for item in home.fixtures where item.kind == .sofa || item.kind == .cabinet {
            let eye = vec(home.world([0,item.center.y+1.6]),1.55)
            let target = vec(home.world(item.center),item.height/2+0.12)
            try shot(item.kind.rawValue,SIMD3<Float>(eye),SIMD3<Float>(target),57)
        }
        // Review the distant silhouette at the same angle without a wall obscuring it.
        let hotel = w.city.interiors.first { $0.lot.business?.sign?.use == .hotel }!
        let office = w.city.interiors.first { $0.lot.business?.sign?.use == .agency }!
        let views: [(GroundFloor, GroundFloor.Fixture, String)] = [
            (home,.sofa,"Apartment-Sofa"),(hotel,.sofa,"Lobby-Sofa"),
            (home,.cabinet,"Apartment-Bookcase"),(office,.cabinet,"Office-Bookcase")]
        for (room,kind,name) in views {
            let item = room.fixtures.first { $0.kind == kind }!
            let interior = v.scene.rootNode.childNode(withName:"Interior:"+room.lot.placementID,recursively:true)!
            let node = interior.childNodes.first { $0.name == "Fixture:"+kind.rawValue }!
            let model = node.geometry!
            let far = model.levelsOfDetail!.first!.geometry!
            let side: Float = item.center.x < 0 ? 1 : -1
            let offset = kind == .cabinet ? Vec(side*3.25,0.65) : Vec(side*2.85,1.3)
            let eye = SIMD3<Float>(vec(room.world(item.center+offset),kind == .cabinet ? 1.94 : 1.35))
            let target = SIMD3<Float>(vec(room.world(item.center),kind == .cabinet ? 1.29 : 0.66))
            try shot(name,eye,target,48)
            if kind == .cabinet {
                let shelf = item.center+Vec(0,side*1.24)
                let close = vec(room.world(shelf+Vec(side*1.22,-side*0.08)),1.28)
                let spines = vec(room.world(shelf),1.14)
                try shot(name+"-Titles",SIMD3<Float>(close),SIMD3<Float>(spines),40)
            }
            node.geometry = far
            defer { node.geometry = model }
            try shot(name+"-LOD",eye,target,48)
        }
        for room in w.city.interiors {
            guard let name = room.lot.business?.sign?.rawValue ?? (room.bank ? "bank" : nil) else { continue }
            let eye = vec(room.world([0,room.half.y-0.8]),1.62)
            let at = vec(room.world([0,0]),1.05)
            try shot(name,SIMD3<Float>(eye),SIMD3<Float>(at),66)
        }
        print("PASS: rendered \(w.furnishings.count) street placements across \(expected.count) kinds")
    }
}
