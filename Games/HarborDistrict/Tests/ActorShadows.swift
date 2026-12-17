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
        w.cars[0].position=Vec(588.6,651.5)
        w.cars[0].yaw = .pi/2
        w.player.position=Vec(590.4,653.3)
        w.photoMode=false
        v.update(world:w,dt:0)
        let eye=SIMD3<Float>(590.6,5.9,658.1), focus=SIMD3<Float>(588.2,4.32,651.5)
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
        try checkRoad(w,v,r,vehicle)
        print("PASS: character and car retain mesh casters without any blob geometry.")
    }

    static func checkRoad(_ world: World,_ view: CityRenderer,_ renderer: SCNRenderer,_ vehicle: SCNNode) throws {
        // Expose the road under the fifth car without changing its floor pan.
        // Compare the same pixel after removing the car from the simulation.
        vehicle.isHidden = true
        let target = vehicle.simdWorldPosition
        for i in 1...4 {
            world.cars.append(Car(id:"closer-\(i)",position:world.cars[0].position+Vec(6,Float(i*6)),yaw:0,style:0))
        }
        view.camera.simdPosition = target + SIMD3(0,48,36)
        view.camera.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
        let pose = view.camera.simdTransform
        func road() throws -> CGFloat {
            view.update(world:world,dt:0,cameraPose:pose)
            let frame = renderer.snapshot(atTime:1,with:CGSize(width:256,height:256),antialiasingMode:.none)
            guard let tiff = frame.tiffRepresentation, let bmp = NSBitmapImageRep(data:tiff),
                  let pixel = bmp.colorAt(x:128,y:128) else { throw CocoaError(.fileReadUnknown) }
            return pixel.greenComponent
        }
        let shaded = try road()
        world.cars.removeFirst()
        let clear = try road()
        precondition(shaded < clear*0.65,"Missing floor pan shade beyond four cars and 42 m")
    }
}
