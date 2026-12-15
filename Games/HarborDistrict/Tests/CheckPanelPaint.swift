import SceneKit
import CoreGraphics

@main struct CheckPanelPaint {
    static func main() throws {
        let p = VehicleArt.requiredSedan()
        let teal = p.mount(on:SCNNode())
        let blue = p.mount(on:SCNNode(),paint:0x344D86)
        let red = p.mount(on:SCNNode(),paint:0x8B303A)
        func body(_ group: SCNNode?) -> SCNGeometry {
            group!.childNodes.first { $0.geometry?.name == "Vehicle:body" }!.geometry!
        }
        func paint(_ body: SCNGeometry) -> CGColor {
            body.firstMaterial!.diffuse.contents as! CGColor
        }
        func rgb(_ value: UInt32) -> [CGFloat] {
            VehicleArt.Paint.color(value).components!
        }
        precondition(paint(body(teal.near)).components! == rgb(VehicleArt.Paint.defaultColor))
        precondition(paint(body(blue.near)).components! == rgb(0x344D86))
        precondition(paint(body(red.far)).components! == rgb(0x8B303A))
        precondition(body(red.near).sources(for:.texcoord).isEmpty)
        let ao = body(teal.near).sources(for:.color).first!
        precondition(ao.data == body(red.near).sources(for:.color).first!.data)
        precondition(body(red.near).firstMaterial!.reflective.intensity > 0)
        p.repaint(blue,to:0x6C7541)
        precondition(paint(body(blue.near)).components! == rgb(0x6C7541))
        precondition(paint(body(blue.far)).components! == rgb(0x6C7541))
        precondition(paint(body(red.near)).components! == rgb(0x8B303A))
        let base = "Games/HarborDistrict/Data/"
        let expected = Set(["harbor-panel-sedan.json","harbor-panel-sedan.jpg","harbor-car-reflection.jpg"])
        let source = URL(fileURLWithPath:base + "Vehicles")
        for path in [source.path] + CommandLine.arguments.dropFirst() {
            let directory = URL(fileURLWithPath:path)
            let names = try FileManager.default.contentsOfDirectory(atPath:path)
            precondition(Set(names) == expected, "Unexpected vehicle resources in \(path): \(names)")
            for name in expected {
                let built = try Data(contentsOf:directory.appendingPathComponent(name))
                let original = try Data(contentsOf:source.appendingPathComponent(name))
                precondition(built == original, "Stale vehicle resource: \(name)")
            }
            _ = try VehicleArt(directory:directory)
        }

        let world = try World(content: Data(contentsOf:URL(fileURLWithPath:base + "missions.json")))
        let renderer = CityRenderer(world:world)
        world.photoMode = true
        renderer.update(world:world,dt:0)
        let roots = renderer.scene.rootNode.childNodes(passingTest: { node,_ in
            node.name == "Vehicle:near"
        }).compactMap { $0.parent }
        let parked = world.lots.compactMap(\.parking).count
        precondition(roots.count == world.cars.count && roots.count == World.questCarIDs.count + world.roads.circuits.count + parked)
        for car in world.cars {
            let root = roots.first {
                Vec($0.simdPosition.x,$0.simdPosition.z) == car.position
            }!
            let nose = forward(car.yaw)*(Car.wheelbase/2)
            let front = world.roads.surface(at:car.position+nose)?.height ?? world.roads.sidewalkHeight(car.position+nose)
            let rear = world.roads.surface(at:car.position-nose)?.height ?? world.roads.sidewalkHeight(car.position-nose)
            precondition(abs(root.simdPosition.y-(front+rear)/2) < 0.02)
            let near = root.childNode(withName:"Vehicle:near",recursively:false)!
            let far = root.childNode(withName:"Vehicle:far",recursively:false)!
            let wheels = root.childNodes(passingTest: { node,_ in node.geometry?.name == "Vehicle:wheel" })
            precondition(wheels.map { $0.parent!.simdPosition } == teal.wheels.map { $0.steer.simdPosition })
            precondition(wheels.allSatisfy { $0.geometry?.levelsOfDetail?.count == 1 })
            precondition(root.childNode(withName:"Vehicle:contact:road",recursively:false) == nil)
            for (lod,offset) in [(near,Float(5)),(far,Float(50))] {
                world.player.position = car.position + Vec(0,offset)
                renderer.update(world:world,dt:0)
                precondition(!lod.isHidden && near.isHidden != far.isHidden)
                let mesh = body(lod)
                precondition(paint(mesh).components! == rgb(VehicleArt.Paint.trafficColor(style:car.style)))
                precondition(mesh.sources(for:.texcoord).isEmpty && !mesh.sources(for:.color).isEmpty)
                precondition(lod.childNodes.contains { $0.geometry?.name == "Vehicle:interior" })
                let glass = lod.childNodes.first { $0.geometry?.name == "Vehicle:window" }!
                precondition(glass.geometry!.firstMaterial!.transparency < 1)
            }
            print("PASS: \(car.id) style \(car.style) near/far, paint, AO, glass, wheel pivots and no blob shadow.")
        }
        print("PASS: body has no texture UVs; two LODs repaint independently with unchanged baked AO.")
    }
}
