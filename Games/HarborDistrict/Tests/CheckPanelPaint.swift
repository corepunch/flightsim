import SceneKit
import CoreGraphics

@main struct CheckPanelPaint {
    static func main() throws {
        let fleet = VehicleArt.Library()
        let p = fleet.required(.sedan)
        precondition(abs(p.floorPan.center.y-0.262)<0.001)
        precondition(abs(p.floorPan.extent.x-0.934)<0.001 && abs(p.floorPan.extent.y-2.309)<0.001)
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
        precondition(body(red.near).sources(for:.texcoord).count == 1)
        let ao = body(teal.near).sources(for:.color).first!
        precondition(ao.data == body(red.near).sources(for:.color).first!.data)
        for lod in [red.near,red.far,blue.near,blue.far] {
            let paint = body(lod).firstMaterial!
            let faces = paint.reflective.contents as! [CGImage]
            precondition(faces.count == 6 && faces.allSatisfy { $0.width == 64 && $0.height == 64 })
            precondition(paint.reflective.intensity > 0 && paint.shaderModifiers?[.fragment] != nil)
        }
        p.repaint(blue,to:0x6C7541)
        precondition(paint(body(blue.near)).components! == rgb(0x6C7541))
        precondition(paint(body(blue.far)).components! == rgb(0x6C7541))
        precondition(paint(body(red.near)).components! == rgb(0x8B303A))
        let closed = [blue.near,blue.far].map { $0.childNodes.count }
        for panel in VehicleArt.Panel.allCases {
            p.setOpening(0.75,for:panel,on:blue)
            for root in [blue.near,blue.far] {
                precondition(root.childNodes.contains { $0.simdOrientation.angle > 0.1 })
            }
            p.setOpening(0,for:panel,on:blue)
            precondition([blue.near,blue.far].map { $0.childNodes.count } == closed)
        }
        for root in [blue.near,blue.far] {
            for (name,width,height) in [("rubber",32,4),("engine",256,256),("underbody",128,256),("interior",128,128)] {
                let section = root.childNodes.first { $0.geometry?.name == "Vehicle:\(name)" }!.geometry!
                precondition(!section.sources(for:.texcoord).isEmpty)
                let map = section.firstMaterial!.diffuse.contents as! CGImage
                precondition(map.width == width && map.height == height)
                let other = red.near.childNodes.first { $0.geometry?.name == section.name }!
                precondition(other.geometry?.firstMaterial === section.firstMaterial)
            }
        }
        func wheel(_ node: SCNNode) -> SCNGeometry {
            node.childNodes[0].geometry!
        }
        func positions(_ geometry: SCNGeometry) -> [SIMD3<Float>] {
            let wheelSource = geometry.sources(for:.vertex)[0]
            return wheelSource.data.withUnsafeBytes { bytes in
                (0..<wheelSource.vectorCount).map { i -> SIMD3<Float> in
                    let base = wheelSource.dataOffset + i*wheelSource.dataStride
                    func component(_ offset: Int) -> Float {
                        let index = base + offset*wheelSource.bytesPerComponent
                        if wheelSource.bytesPerComponent == 8 {
                            return Float(bytes.loadUnaligned(fromByteOffset:index,as:Double.self))
                        }
                        return bytes.loadUnaligned(fromByteOffset:index,as:Float.self)
                    }
                    return [component(0),component(1),component(2)]
                }
            }
        }
        // A parked twin must retain the shared factory mesh. A remount
        // from the word alone must reproduce the live wreck at both LODs.
        func glass(_ root: SCNNode) -> SCNGeometry {
            root.childNodes.first { $0.geometry?.name == "Vehicle:window" }!.geometry!
        }
        func detail(_ root: SCNNode) -> CGImage {
            let map = body(root).firstMaterial!.value(forKey:"panelDetail") as! SCNMaterialProperty
            precondition(map.mipFilter == .linear)
            return map.contents as! CGImage
        }
        func pixels(_ image: CGImage) -> Data { image.dataProvider!.data! as Data }
        let factory = detail(teal.near)
        let wreck = p.mount(on:SCNNode())
        let restored = p.mount(on:SCNNode())
        var damage = CarDamage()
        damage.strike(at:[0,-2.4],normal:[0,1],deltaSpeed:8,model:.sedan)
        p.setDamage(damage,model:.sedan,on:wreck)
        for (root,original) in [(wreck.near,teal.near),(wreck.far,teal.far)] {
            precondition(root.childNodes.contains { $0.simdOrientation.angle > 0.1 })
            precondition(positions(body(root)) != positions(body(original)))
            precondition(glass(root).sources(for:.texcoord).count == 1)
            let map = detail(root)
            precondition(map === detail(wreck.near) && map.width == 256 && map.height == 512)
            let pane = glass(root).firstMaterial!.diffuse.contents as! CGImage
            precondition(pane === (glass(wreck.near).firstMaterial!.diffuse.contents as! CGImage))
            let glassPixels = pixels(pane)
            precondition(glassPixels.prefix(glassPixels.count/2) != glassPixels.suffix(glassPixels.count/2))
            for (hit,clean) in [(body(root),body(original)),(glass(root),glass(original))] {
                precondition(hit.firstMaterial!.shaderModifiers?[.fragment] == clean.firstMaterial!.shaderModifiers?[.fragment])
            }
            precondition(detail(original) === factory && factory.height == 256)
        }
        damage.strike(at:[0,-2.4],normal:[0,1],deltaSpeed:6,model:.sedan)
        p.setDamage(damage,model:.sedan,on:wreck) { _,_ in preconditionFailure("Hood detached on a minor follow-up") }
        damage.strike(at:[0,-2.4],normal:[0,1],deltaSpeed:12,model:.sedan)
        damage.strike(at:[-1,-0.4],normal:[1,0],deltaSpeed:12,model:.sedan)
        var lost = [VehicleArt.Panel]()
        for _ in 0..<2 {
            p.setDamage(damage,model:.sedan,on:wreck) { panel,piece in
                precondition(VehicleBudget(piece).body > 0)
                lost.append(panel)
            }
        }
        precondition(lost.count == 2 && Set(lost) == [.hood,.frontLeft])
        p.setDamage(CarDamage(rawValue:damage.rawValue),model:.sedan,on:restored)
        let damaged = detail(wreck.near)
        p.repaint(wreck,to:0x344D86)
        precondition(detail(wreck.near) === damaged)
        precondition(pixels(damaged) == pixels(detail(restored.near)))
        p.setOpening(1,for:.frontLeft,on:wreck)
        p.setOpening(1,for:.rearRight,on:wreck)
        p.setOpening(0,for:.rearRight,on:wreck)
        for (root,copy,original) in [(wreck.near,restored.near,teal.near),(wreck.far,restored.far,teal.far)] {
            root.isHidden = false
            copy.isHidden = false
            original.isHidden = false
            precondition(positions(body(root)) == positions(body(copy)))
            precondition(body(root).firstMaterial!.shaderModifiers?[.fragment] == body(copy).firstMaterial!.shaderModifiers?[.fragment])
            precondition(VehicleBudget(root).body == VehicleBudget(copy).body)
            precondition(VehicleBudget(root).body < VehicleBudget(original).body)
            precondition(VehicleBudget(root).moving == 0)
            precondition(root.childNodes.contains { !$0.isHidden && $0.geometry?.name == "Vehicle:engine" })
        }
        teal.far.isHidden = true
        p.setDamage(CarDamage(),model:.sedan,on:restored)
        precondition(positions(body(restored.near)) == positions(body(teal.near)))
        precondition(glass(restored.near).firstMaterial === glass(teal.near).firstMaterial)
        precondition(detail(restored.near) === factory)
        // The two doors share paint UVs. Only the struck half should change.
        p.setDamage(CarDamage(rawValue:5 << CarDamage.Zone.frontLeftDoor.rawValue),model:.sedan,on:restored)
        func sides(_ root: SCNNode) -> (left: Data, right: Data) {
            let map = detail(root), stride = map.bytesPerRow
            let bytes = pixels(map)
            return (bytes.subdata(in:0..<96*stride),bytes.subdata(in:256*stride..<352*stride))
        }
        let leftHit = sides(restored.near)
        p.setDamage(CarDamage(rawValue:5 << CarDamage.Zone.frontRightDoor.rawValue),model:.sedan,on:restored)
        let rightHit = sides(restored.near)
        precondition(leftHit.left != leftHit.right && rightHit.left != rightHit.right)
        precondition(leftHit.right == rightHit.left)
        precondition(glass(restored.near).firstMaterial === glass(teal.near).firstMaterial)
        var roof = CarDamage()
        roof.strikeRoof(deltaSpeed:10)
        p.setDamage(roof,model:.sedan,on:restored)
        for (root,original) in [(restored.near,teal.near),(restored.far,teal.far)] {
            precondition(body(root).boundingBox.max.y < body(original).boundingBox.max.y-0.1)
            precondition(body(root).boundingBox.min.y == body(original).boundingBox.min.y)
        }

        func checkSilhouette(_ mounted: VehicleArt.Mounted, radius: Float) {
            let near = wheel(mounted.wheels[0])
            let far = near.levelsOfDetail!.first!.geometry!
            for geometry in [near,far] {
                let tread = Set(positions(geometry).map { SIMD2<Float>($0.y,$0.z) }
                    .filter { abs(simd_length($0)-radius) < 0.00001 })
                let bottom = tread.map(\.x).min()!
                let contact = tread.filter { abs($0.x-bottom)<0.00001 }
                precondition(contact.count == 2 && abs(contact.map(\.y).reduce(0,+))<0.00001)
                precondition(radius+bottom <= (geometry === near ? 0.00551 : 0.01701))
                precondition(geometry.elements.count == 1)
                precondition(geometry.elements[0].primitiveCount == tread.count * (geometry === near ? 10 : 4))
            }
        }
        let styles = (0..<VehicleArt.discCount).map { disc in
            let mounted = p.mount(on:SCNNode(),disc:disc)
            let geo = wheel(mounted.wheels[0])
            precondition(mounted.wheels.allSatisfy { wheel($0) === geo })
            let face = geo.materials.last!.diffuse.contents as! CGImage
            let far = geo.levelsOfDetail!.first!.geometry!
            precondition(face.width == 128 && face.height == 128)
            precondition(far.materials.last === geo.materials.last)
            precondition(geo.elements.count == 1 && far.elements.count == 1)
            precondition(geo.elements[0].primitiveCount == 180 && far.elements[0].primitiveCount == 40)
            precondition(geo.firstMaterial?.shaderModifiers?[.surface]?.contains("wheelAtlas") == false)
            return geo
        }
        precondition(Set(styles.map { ObjectIdentifier($0.materials.last!) }).count == 10)
        // Probe the mounted profile. The outer rubber must slope inward
        // before it meets the smaller, recessed metal disc.
        let vertices = positions(styles[0])
        let hub = vertices.first { $0.x > 0 && $0.y == 0 && $0.z == 0 }!
        let face = vertices.filter { $0.x == hub.x && $0 != hub }
        let outer = vertices.map(\.x).max()!
        precondition(outer-hub.x > 0.02 && Set(face.map { SIMD2<Float>($0.y,$0.z) }).count == 18)
        func radius(_ point: SIMD3<Float>) -> Float {
            simd_length(SIMD2<Float>(point.y,point.z))
        }
        let bead = vertices.filter { $0.x == outer }.map(radius).min()!
        let run = bead - radius(face[0])
        precondition((0.7...1.5).contains(run/(outer-hub.x)))
        let testRoot = SCNNode()
        let sedan = p.mount(on:testRoot)
        func checkBudget(_ car: VehicleArt.Mounted, _ root: SCNNode) {
            let wheels = car.wheels.map { $0.childNodes[0] }
            let originals = wheels.map { $0.geometry! }
            for far in [false,true] {
                car.near.isHidden = far
                car.far.isHidden = !far
                for (wheel,geo) in zip(wheels,originals) {
                    wheel.geometry = far ? geo.levelsOfDetail!.first!.geometry : geo
                }
                let cost = VehicleBudget(root,trim:far ? p.farTrim : p.nearTrim)
                print("Closed",car.livery as Any,far,cost.total,cost.sections)
                precondition(cost.wheels == (far ? 160 : 720))
                precondition(cost.base <= (far ? 800 : 1500))
                precondition(cost.trim == (far ? 0 : 32) + (car.livery == .police ? 30 : 0))
                precondition(cost.sections <= VehicleBudget.sectionLimit)
            }
            car.near.isHidden = false
            car.far.isHidden = true
            for (wheel,geo) in zip(wheels,originals) { wheel.geometry = geo }
        }
        checkBudget(sedan,testRoot)
        let cost = VehicleBudget(testRoot)
        p.setOpening(0.7,for:.frontLeft,on:sedan)
        let open = VehicleBudget(testRoot)
        precondition(open.total == cost.total && open.sections <= cost.sections+6)
        precondition((1...137).contains(open.moving))
        p.setOpening(0.8,for:.hood,on:sedan)
        precondition(VehicleBudget(testRoot).total == cost.total+18)
        p.setOpening(0,for:.frontLeft,on:sedan)
        precondition(sedan.near.childNodes.contains { $0.simdOrientation.angle > 0.1 })
        p.setOpening(0,for:.hood,on:sedan)
        precondition(VehicleBudget(testRoot).sections == cost.sections)
        let block = (0..<8).map { i in
            VehicleArt.Finish(car:Car(id:"parked-\(i)",position:.zero,style:i+2))
        }
        precondition(block.filter { $0.livery != nil }.count==3)
        precondition(block.filter { $0.wear == .rusty }.count==2)
        precondition(block.contains { $0.wear == .rusty && $0.livery != nil })
        precondition(block.contains { $0.wear == .clean && $0.livery != nil })
        precondition(Set(block.map(\.wear)) == Set(VehicleArt.Wear.allCases))
        let liveries = VehicleArt.Livery.allCases
        precondition(liveries.count == 16 && Set(liveries.map(\.paint)).count == liveries.count)
        for livery in liveries {
            let root = SCNNode()
            let marked = p.mount(on:root,paint:0,livery:livery,wear:.rusty)
            let beacon = root.childNode(withName:"Vehicle:beacon",recursively:false)
            precondition((beacon != nil) == (livery == .police))
            let clean = [VehicleArt.Livery.police,.taxi,.hotel,.shuttle].contains(livery)
            precondition(marked.wear == (clean ? .clean : .rusty))
            p.repaint(marked,to:0xFFFFFF)
            for group in [marked.near,marked.far] {
                precondition(paint(body(group)).components! == rgb(livery.paint))
                let geometry = body(group)
                precondition(geometry.materials.count == (livery == .police ? 2 : 1))
                let panel = geometry.materials.last!
                let shader = panel.shaderModifiers![.surface]!
                precondition(shader.contains("roadGrain") == !clean)
                let sign = panel.value(forKey:"companySign") as! SCNMaterialProperty
                let cell = sign.contents as! CGImage
                precondition(cell.width==256 && cell.height==128)
            }
            if livery == .police {
                checkBudget(marked,root)
                precondition(abs(beacon!.simdPosition.y-1.44055)<0.01)
                for hinge in VehicleArt.Panel.allCases {
                    p.setOpening(0.7,for:hinge,on:marked)
                    for group in [marked.near,marked.far] {
                        let piece = group.childNodes.first { $0.geometry?.name == "Vehicle:body" && $0.simdOrientation.angle>0.1 }!
                        precondition(paint(piece.geometry!).components! == rgb(hinge == .hood ? livery.paint : 0xF5F6F5))
                    }
                    p.setOpening(0,for:hinge,on:marked)
                }
            }
        }
        let trimColors: [UInt32] = [0x070709,0x303134,0x545557,0x737475]
        for wear in VehicleArt.Wear.allCases {
            let model = p.mount(on:SCNNode(),wear:wear)
            p.repaint(model,to:0xAF5432)
            for group in [model.near,model.far] {
                let trim = group.childNodes.first { $0.geometry?.name == "Vehicle:molding" }!.geometry!
                precondition(paint(trim).components! == rgb(trimColors[wear.rawValue]))
                let mesh = body(group)
                precondition(mesh.sources(for:.texcoord).count == 1)
                precondition(mesh.firstMaterial!.shaderModifiers![.surface]!.contains("roadGrain") == (wear != .clean))
            }
        }
        let base = "Games/HarborDistrict/Data/"
        let files = ["harbor-panel-sedan.json","harbor-panel-sedan-shade.png","harbor-panel-sedan-detail.png","harbor-panel-sedan.jpg","harbor-car-reflection.jpg"]
        let shared = ["impact.png","window-trim.png","engine-bay.jpg","underbody.jpg","upholstery.jpg","Logos.png"]
        let rail = ["loop-coach.json","loop-coach.png"]
        let source = URL(fileURLWithPath:base + "Vehicles")
        for path in [source.path] + CommandLine.arguments.dropFirst() {
            let directory = URL(fileURLWithPath:path)
            let names = try FileManager.default.contentsOfDirectory(atPath:path)
            precondition(Set(names) == Set(files + ["Shared","Lineup","Rail"]), "Unexpected vehicle resources in \(path): \(names)")
            let railFolder = directory.appendingPathComponent("Rail")
            let railFiles = try FileManager.default.contentsOfDirectory(atPath:railFolder.path)
            precondition(Set(railFiles) == Set(rail))
            let profiles = try CarModel.lineup(in:directory)
            precondition(profiles.count == 11)
            let buses = try CarModel.buses(in:directory)
            let lineup = (profiles.dropLast() + buses).map { $0.id+".json" } + ["fleet.json","buses.json"]
                + profiles.dropLast().flatMap { [$0.id+"-shade.png",$0.id+"-detail.png"] }
            let resources = try FileManager.default.contentsOfDirectory(atPath:directory.appendingPathComponent("Lineup").path)
            precondition(Set(resources) == Set(lineup))
            let maps = try FileManager.default.contentsOfDirectory(atPath:directory.appendingPathComponent("Shared").path)
            precondition(Set(maps) == Set(shared + ["Wheels"]))
            let discs = (0..<VehicleArt.discCount).map { "Wheels/\($0).png" }
            let faces = try FileManager.default.contentsOfDirectory(atPath:directory.appendingPathComponent("Shared/Wheels").path)
            precondition(Set(faces.map { "Wheels/" + $0 }) == Set(discs))
            for name in files + lineup.map({ "Lineup/" + $0 }) + (shared + discs).map({ "Shared/" + $0 }) + rail.map({ "Rail/" + $0 }) {
                let built = try Data(contentsOf:directory.appendingPathComponent(name))
                let original = try Data(contentsOf:source.appendingPathComponent(name))
                precondition(built == original, "Stale vehicle resource: \(name)")
            }
            let library = VehicleArt.Library()
            for model in buses {
                let art = try VehicleArt(directory:directory,profile:model,library:library)
                let mounted = art.mount(on:SCNNode())
                checkSilhouette(mounted,radius:art.radius)
                art.setOpening(1,for:.frontRight,on:mounted)
                for group in [mounted.near,mounted.far] {
                    precondition(group.childNodes.contains { $0.geometry?.name == "Vehicle:amber" })
                    precondition(group.childNodes.contains { abs($0.simdOrientation.angle)>1 })
                }
                art.setDamage(damage,model:model,on:mounted)
                precondition(detail(mounted.near) === detail(mounted.far))
                let strip = mounted.near.childNodes.first { $0.geometry?.name == "Vehicle:fascia" }!
                let lamps = strip.geometry!.firstMaterial!.diffuse.contents as! CGImage
                precondition(lamps.width == 248 && lamps.height == 40)
            }
            for model in profiles {
                let art = try VehicleArt(directory:directory,profile:model,library:library)
                let mounted = art.mount(on:SCNNode(),livery:.plumbing,wear:.rusty)
                checkSilhouette(mounted,radius:art.radius)
                art.setOpening(1,for:.frontLeft,on:mounted)
                for group in [mounted.near,mounted.far] {
                    let shader = body(group).firstMaterial!.shaderModifiers![.surface]!
                    for key in ["panelShade","panelDetail"] {
                        let property = body(group).firstMaterial!.value(forKey:key) as! SCNMaterialProperty
                        let image = property.contents as! CGImage
                        precondition(image.width == 256 && image.height == 256 && shader.contains(key+".sample"))
                    }
                    precondition(shader.contains("ink.a*printOpacity") && shader.contains("corrosion = edge*"))
                    precondition(group.childNodes.contains { $0.simdOrientation.angle>0.1 })
                }
            }
        }

        // Raised left, raised right and a single wheel crossing a curb.
        let parked = Car(id:"curb",position:[34,-37],yaw:1.22,style:0)
        let nose = forward(parked.yaw)
        for side: Float in [-1,1] {
            for diagonal in [false,true] {
                func height(_ p: Vec) -> Float {
                    let delta = p-parked.position
                    let raised = side*dot(delta,Vec(-nose.y,nose.x))>0.4 && (!diagonal || dot(delta,nose)>0)
                    return raised ? 1.13 : 1
                }
                let road = CarGround(parked,wheelWidth:p.wheelWidth,surface:height)
                precondition(road.pose.columns.0.y*side>0.035)
                for (i,wheel) in parked.model.centers.enumerated() {
                    let contact = road.pose * SIMD4<Float>(wheel.x,road.travel[i],wheel.z,1)
                    precondition(abs(contact.y-height(Vec(contact.x,contact.z)))<0.001)
                }
            }
        }

        let world = try World(content: Data(contentsOf:URL(fileURLWithPath:base + "missions.json")))
        let renderer = CityRenderer(world:world)
        world.photoMode = true
        renderer.update(world:world,dt:0)
        let roots = renderer.scene.rootNode.childNodes(passingTest: { node,_ in
            node.name == "Vehicle:near"
        }).compactMap { $0.parent }
        let routes = world.city.routes
        precondition(roots.count == world.cars.count && roots.count == World.questCarIDs.count + routes.drives.count + routes.parked.count + world.city.buses.count)
        // The scene and vehicle nodes are mounted. Moving the test
        // camera between spawns only needs the dynamic vehicle pass.
        renderer.worldScene.renderer = nil
        for car in world.cars {
            let root = roots.first {
                Vec($0.simdPosition.x,$0.simdPosition.z) == car.position
            }!
            let road = CarGround(car,wheelWidth:fleet.required(car.model).wheelWidth) { world.city.surface($0,from:car.travelHeight) }
            precondition(simd_distance(root.simdTransform.columns.3,road.pose.columns.3)<0.001)
            precondition(simd_distance(root.simdTransform.columns.0,road.pose.columns.0)<0.001)
            let near = root.childNode(withName:"Vehicle:near",recursively:false)!
            let far = root.childNode(withName:"Vehicle:far",recursively:false)!
            let wheels = root.childNodes(passingTest: { node,_ in node.geometry?.name == "Vehicle:wheel" })
            precondition(wheels.count == teal.wheels.count)
            for (i,wheel) in wheels.enumerated() {
                let hub = car.model.centers[i] + SIMD3<Float>(0,road.travel[i],0)
                precondition(simd_distance(wheel.parent!.simdPosition,hub)<0.001)
            }
            precondition(wheels.allSatisfy { $0.geometry?.levelsOfDetail?.count == 1 })
            precondition(root.childNode(withName:"Vehicle:contact:road",recursively:false) == nil)
            let finish = VehicleArt.Finish(car:car)
            let face = wheels[0].geometry!.materials.last!.diffuse.contents as! CGImage
            let expected = styles[finish.disc].materials.last!.diffuse.contents as! CGImage
            precondition(wheels.allSatisfy { $0.geometry === wheels[0].geometry })
            precondition((face.dataProvider!.data! as Data) == (expected.dataProvider!.data! as Data))
            for (lod,offset) in [(near,Float(5)),(far,Float(50))] {
                world.player.position = car.position + Vec(0,offset)
                renderer.update(world:world,dt:0)
                precondition(!lod.isHidden && near.isHidden != far.isHidden)
                let mesh = body(lod)
                precondition(paint(mesh).components! == rgb(finish.paint))
                precondition(mesh.sources(for:.texcoord).count == 1)
                precondition(!mesh.sources(for:.color).isEmpty)
                precondition(lod.childNodes.contains { $0.geometry?.name == "Vehicle:interior" })
                let glass = lod.childNodes.first { $0.geometry?.name == "Vehicle:window" }!
                precondition(glass.geometry!.firstMaterial!.transparency < 1)
            }
            print("PASS: \(car.id) style \(car.style) near/far, paint, AO, glass, wheel pivots and no blob shadow.")
        }
        print("PASS: Solid paint, fixed liveries and wear verified on both LODs with unchanged baked AO.")
    }
}
