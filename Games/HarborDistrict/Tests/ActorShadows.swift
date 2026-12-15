import Foundation
import SceneKit
import Metal
import AppKit

@main struct ReviewActorShadows {
    static func main() throws {
        let out = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let w = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let v = CityRenderer(world:w)
        let r = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
        r.scene=v.scene
        r.pointOfView=v.camera
        w.npcs.removeAll()
        w.cars.removeSubrange(1..<w.cars.count)
        w.cars[0].position=Vec(-2406,394.5)
        w.cars[0].yaw = .pi/2
        w.player.position=Vec(-2404.2,396.3)
        w.photoMode=false
        v.update(world:w,dt:0)
        let eye=SIMD3<Float>(-2404,2.4,401.1), focus=SIMD3<Float>(-2406.4,0.82,394.5)
        v.camera.simdPosition=eye
        v.camera.simdLook(at:focus,up:[0,1,0],localFront:[0,0,-1])
        v.camera.camera?.fieldOfView=47
        let scene=v.scene.rootNode
        let person=scene.childNode(withName:"Harbor:character",recursively:true)!
        let vehicle=scene.childNode(withName:"Vehicle:near",recursively:true)!.parent!
        precondition(person.parent!.childNodes.count == 1, "Extra geometry under a pedestrian")
        precondition(!vehicle.childNodes.contains { $0.name?.contains("contact")==true || $0.geometry is SCNPlane })
        precondition(scene.childNodes(passingTest: {n,_ in n.light?.type == .directional && n.light?.castsShadow == true }).count == 1)
        let rig=person.childNode(withName:"Armature",recursively:true)!
        let hand=rig.childNode(withName:"LeftHand",recursively:true)!
        let shoulder=rig.childNode(withName:"LeftArm",recursively:true)!
        for root in [person,vehicle] {
            let casters=root.childNodes(passingTest:{n,_ in n.geometry != nil && n.castsShadow})
            precondition(!casters.isEmpty, "Missing a real character or vehicle shadow caster")
        }
        r.sceneTime=0
        r.update(atTime:0)
        _=r.snapshot(atTime:0,with:CGSize(width:1170,height:670),antialiasingMode:.multisampling4X)
        r.update(atTime:0.65)
        let frame=r.snapshot(atTime:0.65,with:CGSize(width:1170,height:670),antialiasingMode:.multisampling4X)
        precondition(shoulder.presentation.simdWorldPosition.y-hand.presentation.simdWorldPosition.y>0.1)
        guard let tiff=frame.tiffRepresentation,let bmp=NSBitmapImageRep(data:tiff),
              let data=bmp.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to:out.appendingPathComponent("Harbor-No-Blob-Shadows.png"))
        print("PASS: character and car retain mesh casters without any blob geometry.")
    }
}
