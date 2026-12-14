import AppKit
import Metal
import SceneKit

@main struct ReviewFoliage {
    // A tilted sun projects the frond to the right of the card. Check the
    // receiving surface so a surface-only discard or missing caster fails.
    static func checkShadow(_ material: SCNMaterial) {
        let scene = SCNScene()
        func add(_ geometry: SCNGeometry? = nil) -> SCNNode {
            let node = SCNNode(geometry:geometry)
            scene.rootNode.addChildNode(node)
            return node
        }
        let receiver = add(SCNPlane(width:6,height:6))
        receiver.geometry!.firstMaterial!.lightingModel = .lambert
        let card = add(SCNPlane(width:1.6,height:3))
        card.geometry!.firstMaterial = material
        card.simdPosition = [-1,0,2]
        let sun = add()
        sun.light = SCNLight()
        sun.light!.type = .directional
        sun.light!.castsShadow = true
        sun.light!.shadowColor = NSColor.black
        sun.light!.orthographicScale = 5
        sun.light!.maximumShadowDistance = 20
        sun.simdEulerAngles = [0,-.pi/4,0]
        let camera = add()
        camera.camera = SCNCamera()
        camera.camera!.usesOrthographicProjection = true
        camera.camera!.orthographicScale = 2
        camera.simdPosition = [0,0,8]
        let renderer = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        let image = renderer.snapshot(atTime:0,with:CGSize(width:256,height:256),antialiasingMode:.none)
        let pixels = NSBitmapImageRep(data:image.tiffRepresentation!)!
        func light(_ x: Int,_ y: Int) -> CGFloat {
            pixels.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!.redComponent
        }
        let clear = light(128,128)
        precondition(clear > 0.4 && light(192,128) < clear*0.6, "Missing frond shadow")
        precondition(light(151,46) > clear*0.9 && light(233,210) > clear*0.9, "Solid card shadow")
    }

    static func main() throws {
        let w = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let v = CityRenderer(world:w)
        let roots = v.scene.rootNode.childNodes(passingTest: { node,_ in node.name == "Plantings" })
        precondition(roots.count == 1, "The whole district must share the same photo materials")
        let sites = roots[0].childNodes
        let trees = sites.filter { $0.name == "Street tree" }
        let shrubs = sites.filter { $0.name == "Planter shrub" }
        let authored = BlockPlantRenderer.sites(district:w.district)
        precondition(trees.count == authored.filter { $0.kind == .tree }.count)
        precondition(shrubs.count == authored.filter { $0.kind == .bush }.count)
        precondition(authored.allSatisfy { p in
            sites.filter { $0.simdPosition.x == p.x && $0.simdPosition.z == p.z }.count == 1
        })
        let avenue = trees.first { length($0.simdPosition-[7.56,0,18.57])<0.2 }!
        precondition(w.roads.blocks.allSatisfy { block in
            !block.plantings.isEmpty || block.height(at:[-24,-24]) > 0
        },"Side-street planting missing")
        let harbor = sites.filter { $0.name == "Harbor tree" }
        let coastal = sites.filter { $0.name == "Coastal shrub" }
        precondition(harbor.count == Coast.harborTrees.count && coastal.count == Coast.shrubs.count)
        precondition(sites.filter { $0.name == "Market Circle" }.count == 1)
        func validate(_ tier: SCNNode, wood: Bool, palm: Bool = false) -> Int {
            let g = tier.geometry!
            precondition(tier.castsShadow && g.elements.count == (wood ? 2 : 1))
            precondition(!g.sources(for:.texcoord).isEmpty && !g.sources(for:.color).isEmpty)
            precondition(g.materials.allSatisfy { $0.diffuse.contents != nil })
            let m = g.materials.last!
            precondition(m.isDoubleSided && m.writesToDepthBuffer)
            precondition(m.shaderModifiers?[.fragment]?.contains("discard_fragment") == true)
            precondition(m.shaderModifiers?[.geometry] != nil && m.shaderModifiers?[.lightingModel] != nil)
            if palm {
                let map = m.diffuse.contents as! CGImage
                precondition(map.width == 128 && map.height == 256)
            }
            return g.elements.reduce(0) { $0 + $1.primitiveCount }
        }
        for site in trees + shrubs + harbor + coastal {
            let near = site.childNode(withName:"Plant LOD near",recursively:false)!
            let far = site.childNode(withName:"Plant LOD far",recursively:false)!
            let tree = site.name == "Street tree" || site.name == "Harbor tree"
            let triangles = [near,far].map { validate($0,wood:tree) }
            precondition(triangles == (tree ? [116,40] : [20,8]))
        }
        let palms = v.scene.rootNode.childNode(withName:"Beach palms",recursively:true)!.childNodes
        precondition(palms.count == Coast.palms.count && !palms.isEmpty)
        for (index,palm) in palms.enumerated() {
            let p = Coast.palms[index]
            precondition(palm.simdPosition == SIMD3<Float>(p.x,Coast.bed(p)-0.07,p.y))
            let triangles = palm.childNodes.map { validate($0,wood:true,palm:true) }
            precondition(triangles == [124,80])
        }
        checkShadow(palms[0].childNodes[0].geometry!.materials.last!)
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
        try shot("Shrubs",[45,1.15,27],[41.81,0.5,30],37,near:false)
        try shot("Beach",[3,1.7,-138],[10,3.8,-126],53,near:false)
        try shot("Promenade",[-41,2.2,-142],[12,3.7,-126],23,near:false)
        try shot("Harbor",[86,1.7,-139],[78,2.3,-127],45,near:false)
        try shot("Reverse",[72,1.8,-119],[77,2.4,-128],50,near:false)
        try shot("HarborDistant",[147,4,-138],[88,2.4,-126],16,near:false)
        try shot("Shade",[83,9,-137],[81,0,-126],44,near:false)
        print("PASS: street and shore foliage, both detail tiers.")
    }
}
