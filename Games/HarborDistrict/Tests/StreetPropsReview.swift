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
        let expected = ["Street:bench","Street:bin","Street:utility","Street:crate","Street:stop"]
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
            let bounds=node.boundingBox
            precondition(Float(bounds.max.y-bounds.min.y) >= 0.1,"Missing \(name) geometry")
        }
        // Place the eye where the whole kit is in the near tier.
        w.player.position=Vec(-18,-9)
        v.update(world:w,dt:0)
        checkPropTransforms("near")
        var triangles = 0, propNodes = 0
        v.scene.rootNode.enumerateChildNodes { node,_ in
            guard node.name?.hasPrefix("Street:") == true, let geometry=node.geometry else { return }
            propNodes += 1
            triangles += geometry.elements.reduce(0) { $0 + $1.primitiveCount }
        }
        precondition(propNodes == 7 && triangles <= 9_000,"Street foreground budget exceeded: \(triangles)")
        print("Street kit: \(propNodes) placements / \(triangles) near triangles.")
        w.player.position = Vec(500,500)
        v.update(world:w,dt:0)
        checkPropTransforms("far")
        func shot(_ name:String,_ eye:SIMD3<Float>,_ target:SIMD3<Float>,_ fov:CGFloat) throws {
            w.player.position=Vec(eye.x,eye.z)
            let delta=target-eye
            w.cameraYaw=bearing(Vec(delta.x,delta.z))
            v.update(world:w,dt:0)
            v.camera.simdPosition=eye
            v.camera.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
            v.camera.camera?.fieldOfView=fov
            let image=r.snapshot(atTime:0,with:CGSize(width:1360,height:768),antialiasingMode:.multisampling4X)
            guard let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),
                  let data=rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to:output.appendingPathComponent("Harbor-\(name).png"))
        }
        try shot("Mercer-Transit",[-2.15,1.85,-17],[-7.1,1.0,-11.85],52)
        try shot("Mercer-Service",[-23,2.2,-0.05],[-24.7,1.15,-8.0],62)
        try shot("Mercer-Street-Props",[-1.05,3,1.1],[-13.0,2.4,-12.1],61)
        print("PASS: found and rendered all five Mercer street-prop groups")
    }
}
