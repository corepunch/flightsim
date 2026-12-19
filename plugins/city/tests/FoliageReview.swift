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
        let w = try World(content: HarborData.missions())
        let v = HarborRenderer(world:w)
        v.update(world:w,dt:0)
        let visible = v.scene.rootNode.childNodes(passingTest:{ node,_ in node.name == "CityMap:fixtures" })
        let trees = visible.flatMap { $0.childNodes }.filter { node in
            (0..<6).contains { node.geometry === BlockPlantRenderer.streetTree($0) }
        }
        precondition(!trees.isEmpty)
        for node in trees {
            precondition(w.city.fixtures.contains { ($0.kind == .tree || $0.kind == .palm) && $0.position == node.simdPosition })
        }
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
        for i in 0..<6 {
            let g = BlockPlantRenderer.streetTree(i)
            let far = g.levelsOfDetail!.first!.geometry!
            let nearCount = validate(SCNNode(geometry:g),wood:true,palm:i>=3)
            let farCount = validate(SCNNode(geometry:far),wood:true,palm:i>=3)
            precondition(nearCount>farCount && nearCount<=130 && farCount<=82)
        }
        checkShadow(BlockPlantRenderer.streetTree(3).materials.last!)
        print("PASS: mapped plantings, six shared variants, both detail levels and cutout shadows.")
    }
}
