import AppKit
import Metal
import SceneKit

@main struct ReviewFoliage {
    static func main() throws {
        let w = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let v = CityRenderer(world:w)
        let roots = v.scene.rootNode.childNodes(passingTest: { node,_ in node.name == "Plantings" })
        precondition(roots.count == 1, "The whole district must share the same photo materials")
        let sites = roots[0].childNodes
        let trees = sites.filter { $0.name == "Street tree" }
        let shrubs = sites.filter { $0.name == "Planter shrub" }
        precondition(trees.count == 22 && shrubs.count == 8)
        let authored = w.district.blocks.flatMap(\.plantings)
        precondition(authored.allSatisfy { p in
            sites.filter { $0.simdPosition.x == p.x && $0.simdPosition.z == p.z }.count == 1
        })
        let avenue = trees.first { abs($0.simdPosition.x-6.19)<0.001 && abs($0.simdPosition.z-13.2)<0.001 }!
        precondition(trees.contains { abs($0.simdPosition.x-6.19)<0.001 && abs($0.simdPosition.z-19)<0.001 },
                     "Side-street planting missing")
        for site in sites {
            let near = site.childNode(withName:"Plant LOD near",recursively:false)!
            let far = site.childNode(withName:"Plant LOD far",recursively:false)!
            let tree = site.name == "Street tree"
            let triangles = [near,far].map { tier -> Int in
                precondition(tier.childNodes.count == (tree ? 2 : 1))
                return tier.childNodes.reduce(0) { count, node in
                    let g = node.geometry!
                    precondition(!(g is SCNSphere) && !g.sources(for:.texcoord).isEmpty)
                    let m = g.firstMaterial!
                    precondition(m.diffuse.contents != nil)
                    if node.name != "Tapered trunk and branch mesh" {
                        precondition(m.shaderModifiers?[.surface]?.contains("discard_fragment") == true)
                    }
                    return count + g.elements.reduce(0) { $0 + $1.primitiveCount }
                }
            }
            precondition(triangles[0] > triangles[1] && triangles[1] > 0)
        }
        let palms = v.scene.rootNode.childNode(withName:"Beach palms",recursively:true)!.childNodes
        precondition(palms.count == Coast.trees.count && !palms.isEmpty)
        for palm in palms {
            let triangles = palm.childNodes.map { tier -> Int in
                precondition(Set(tier.childNodes.compactMap(\.name)) == ["Palm trunk","Palm fronds"])
                return tier.childNodes.reduce(0) { count, node in
                    let geometry = node.geometry!
                    precondition(geometry.firstMaterial?.diffuse.contents != nil)
                    return count + geometry.elements.reduce(0) { $0 + $1.primitiveCount }
                }
            }
            precondition(triangles.count == 2 && triangles[0] > triangles[1] && triangles[1] > 0)
        }
        let r = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
        r.scene=v.scene
        r.pointOfView=v.camera
        w.npcs.removeAll(); w.cars.removeAll(); w.photoMode=true
        let output = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "/tmp",isDirectory:true)
        func shot(_ name:String,_ eye:SIMD3<Float>,_ target:SIMD3<Float>,_ fov:CGFloat,near:Bool) throws {
            w.player.position=Vec(eye.x,eye.z)
            let delta=target-eye
            w.cameraYaw=bearing(Vec(delta.x,delta.z))
            v.update(world:w,dt:0)
            precondition(avenue.childNode(withName:"Plant LOD far",recursively:false)!.isHidden == near)
            precondition(avenue.childNode(withName:"Plant LOD near",recursively:false)!.isHidden != near)
            v.camera.simdPosition=eye
            v.camera.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
            v.camera.camera?.fieldOfView=fov
            let image=r.snapshot(atTime:0,with:CGSize(width:1360,height:768),antialiasingMode:.multisampling4X)
            guard let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),
                  let data=rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to:output.appendingPathComponent("Harbor-Foliage-\(name).png"))
        }
        try shot("Avenue",[1.4,1.8,5],[6.5,2.1,16],44,near:true)
        try shot("Distant",[0.1,3.8,-39],[5.8,2.35,16],18,near:false)
        print("PASS: 22 photo trees and 8 shrubs, authored and generated, both detail tiers.")
    }
}
