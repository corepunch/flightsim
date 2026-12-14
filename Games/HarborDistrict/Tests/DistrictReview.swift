import Foundation
import SceneKit
import Metal
import AppKit

@main struct ReviewDistrict {
    static func main() throws {
        let w = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let v = CityRenderer(world:w)
        let r = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
        r.scene=v.scene
        r.pointOfView=v.camera
        w.npcs.removeAll(); w.cars.removeAll(); w.photoMode=true
        let output = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "/tmp",isDirectory:true)
        func shot(_ name:String,_ eye:SIMD3<Float>,_ target:SIMD3<Float>,_ fov:CGFloat) throws {
            w.player.position=Vec(eye.x,eye.z)
            let delta=target-eye
            w.cameraYaw=bearing(Vec(delta.x,delta.z))
            v.update(world:w,dt:0)
            if eye.y > 60 {
                v.scene.fogStartDistance = 570
                v.scene.fogEndDistance = 680
            }
            v.camera.simdPosition=eye
            v.camera.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
            v.worldScene.update(forCamera:v.camera,viewport:.zero,time:0)
            v.camera.camera?.fieldOfView=fov
            v.camera.camera?.zFar = 900
            let image=r.snapshot(atTime:0,with:CGSize(width:1360,height:768),antialiasingMode:.multisampling4X)
            guard let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),
                  let data=rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to:output.appendingPathComponent("Harbor-\(name).png"))
        }

        try shot("District", [8,382,16.1], [8,0,16], 56)
        try shot("Channel", [195,162,-206], [30,0,-12], 57)
        try shot("Strand", [-38,8,-114], [-6,3,-103], 59)
        try shot("Circus", [75,52,93], [45,0,43], 64)
        try shot("Market", [52,2,34], [44,3,52], 66)
        try shot("Upland", [0,104,235], [12,0,48], 55)
    }
}
