// Manual body review. Use the same materials, articulation and tires as traffic.
import AppKit
import Metal
import SceneKit

private struct Example: Decodable {
    let id, name, type, paint: String
    struct Profile: Decodable { let doors: Int?, body: String? }
    let profile: Profile
    var doors: Int { profile.doors ?? 4 }
    static let traffic = Example(id:"harbor-panel-sedan",name:"Traffic sedan",type:"In game",
                                 paint:"488D9B",profile:Profile(doors:4,body:"sedan"))
}

private struct Finish: Encodable {
    let id, model, name, type, paint: String
    let disc: Int
    let logo: Int?
    let wear: Int
}

private struct Review: Encodable {
    let finish: Finish
    let wheelbase, radius: Float
    let doors: Int
    let costs: [String:VehicleBudget]
}

private enum Inspection: String, CaseIterable {
    case clay, wire, normals

    // Give each triangle its own corner coordinates in the inspection
    // copy. Solid faces hide edges on the far side of the car, and the
    // screen-space derivatives keep lines legible at varying distances.
    private func wireframe(_ source: SCNGeometry, material: SCNMaterial) -> SCNGeometry {
        let vertices = source.sources(for:.vertex)[0]
        let bytes = vertices.data
        var positions = Data()
        var uv = [CGPoint]()
        let corners = [CGPoint.zero,CGPoint(x:1,y:0),CGPoint(x:0,y:1)]
        for element in source.elements {
            precondition(element.primitiveType == .triangles && element.bytesPerIndex == 2)
            element.data.withUnsafeBytes { indices in
                for i in 0..<(element.primitiveCount*3) {
                    let index = Int(indices.loadUnaligned(fromByteOffset:i*2,as:UInt16.self))
                    let start = vertices.dataOffset + vertices.dataStride*index
                    positions.append(bytes[start..<(start+vertices.bytesPerComponent*3)])
                    uv.append(corners[i%3])
                }
            }
        }
        let points = SCNGeometrySource(data:positions,semantic:.vertex,vectorCount:uv.count,
            usesFloatComponents:true,componentsPerVector:3,bytesPerComponent:vertices.bytesPerComponent,
            dataOffset:0,dataStride:vertices.bytesPerComponent*3)
        let triangles = SCNGeometryElement(indices:(0..<uv.count).map(UInt16.init),primitiveType:.triangles)
        let geometry = SCNGeometry(sources:[points,SCNGeometrySource(textureCoordinates:uv)],elements:[triangles])
        material.lightingModel = .constant
        material.shaderModifiers = [.fragment:"""
            #pragma body
            float2 uv = _surface.diffuseTexcoord;
            float3 bary = float3(uv,1.0-uv.x-uv.y);
            float3 pixels = bary/max(fwidth(bary),float3(0.00001));
            float fill = smoothstep(0.0,0.88,min(pixels.x,min(pixels.y,pixels.z)));
            _output.color = float4(mix(float3(0.40,0.78,0.91),float3(0.014,0.046,0.068),fill),1.0);
            """]
        geometry.firstMaterial = material
        return geometry
    }

    func apply(to root: SCNNode) {
        root.enumerateChildNodes { node,_ in
            guard let geometry = node.geometry else { return }
            let copy = SCNGeometry(sources:geometry.sources,elements:geometry.elements)
            copy.name = geometry.name
            let material = SCNMaterial()
            material.isDoubleSided = true
            switch self {
            case .clay:
                material.diffuse.contents = NSColor(white:0.68,alpha:1)
            case .wire:
                node.geometry = wireframe(geometry,material:material)
                return
            case .normals:
                material.shaderModifiers = [.fragment:"""
                    #pragma body
                    _output.color = float4(normalize(_surface.normal)*0.5+0.5,1.0);
                    """]
            }
            copy.firstMaterial = material
            node.geometry = copy
        }
    }
}

@main private struct VehicleLineup {
    static func main() throws {
        let args = CommandLine.arguments
        let modes = ["--fleet","--wear","--catalog","--shuffle","--buses"]
        let damage = args.count == 5 && args[3] == "--damage" ? UInt32(args[4]).map(CarDamage.init(rawValue:)) : nil
        guard damage != nil || (args.count == 3 || (args.count == 4 && modes.contains(args[3]))) else {
            throw NSError(domain:"VehicleLineup",code:1,userInfo:[NSLocalizedDescriptionKey:
                "Usage: review Models Views [--fleet | --wear | --catalog | --shuffle | --buses | --damage UInt32]"])
        }
        let models = URL(fileURLWithPath:args[1])
        let output = URL(fileURLWithPath:args[2])
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let base = URL(fileURLWithPath:"games/harbor-district")
        let materials = base.appendingPathComponent("Data/Vehicles")
        let data = try Data(contentsOf:base.appendingPathComponent("Tools/Vehicles/VehicleSource/Lineup.json"))
        let catalog = try JSONDecoder().decode([Example].self,from:data)
        let comparison = args.contains("--wear"), fleet = args.contains("--fleet")
        let examples = ["muelle","muelle","pico","bahia","regent","regent","muelle","estero",
                        "coral","muelle","sierra","muelle","bahia","marlin","cayo","estero"]
        func example(_ id: String) throws -> Example {
            guard let car = catalog.first(where: { $0.id == id }) else {
                throw NSError(domain:"VehicleLineup",code:2,userInfo:[NSLocalizedDescriptionKey:"Missing model \(id)"])
            }
            return car
        }
        let buses = args.contains("--buses")
        let cars: [Example]
        if damage != nil {
            cars = [.traffic]
        } else if buses {
            cars = try CarModel.buses(in:models.deletingLastPathComponent()).map {
                Example(id:$0.id,name:$0.id,type:"Bus",paint:$0.id=="bus1" ? "008C94" : "D54D2C",
                        profile:Example.Profile(doors:1,body:"bus"))
            }
        } else if comparison {
            cars = Array(repeating:try example("muelle"),count:VehicleArt.Wear.allCases.count)
        } else {
            cars = try fleet ? examples.map(example) : [.traffic] + catalog
        }
        let scene = SCNScene()
        let renderer = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
        renderer.scene = scene
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera!.projectionDirection = .vertical
        camera.camera!.fieldOfView = buses ? 21 : 12.5
        scene.rootNode.addChildNode(camera)
        renderer.pointOfView = camera
        let floor = SCNFloor()
        floor.reflectivity = 0
        floor.firstMaterial = SCNMaterial()
        floor.firstMaterial!.diffuse.contents = VehicleArt.Paint.color(0xDFE4E9)
        floor.firstMaterial!.specular.contents = NSColor.black
        let floorNode = SCNNode(geometry:floor)
        scene.rootNode.addChildNode(floorNode)
        scene.background.contents = VehicleArt.Paint.color(0xDFE4E9)
        func light(_ type: SCNLight.LightType,_ rgb: UInt32,_ intensity: CGFloat) -> SCNNode {
            let node = SCNNode()
            node.light = SCNLight()
            node.light!.type = type
            node.light!.color = VehicleArt.Paint.color(rgb)
            node.light!.intensity = intensity
            scene.rootNode.addChildNode(node)
            return node
        }
        _ = light(.ambient,0xE5F0FF,490)
        let sun = light(.directional,0xFFF2E5,850)
        sun.light!.castsShadow = true
        sun.light!.shadowMapSize = CGSize(width:2048,height:2048)
        sun.light!.shadowRadius = 8
        sun.light!.shadowSampleCount = 16
        sun.light!.orthographicScale = 4
        sun.light!.shadowColor = NSColor(white:0,alpha:0.87)
        sun.simdPosition = [-4,9,-3]
        sun.simdLook(at:.zero)
        let size = CGSize(width:1100,height:620)
        let views: [(String,SIMD3<Float>)] = [
            ("side",[-15.7,3.05,0]),("front",[-12.4,4.3,-9.6]),("rear",[-12.4,4.3,9.6]),
            ("open",[buses ? 12.6 : -12.6,5,-8.2]),("hood",[-9,12,-14]),("opposite",[15.7,3.05,0]),
            ("underbody",[-1,-23,-0.5]),("street",[-32,6,-18]),("windshield",[0,3,-12]),("backlight",[0,3,12])
        ]
        let matched = args.count == 3
        var paints = cars.map(\.paint)
        var discs = cars.indices.map { max(0,$0 - (fleet ? 0 : 1)) % VehicleArt.discCount }
        if args.contains("--shuffle") {
            paints.shuffle()
            discs.shuffle()
        }
        precondition(!fleet || cars.count == VehicleArt.Livery.allCases.count)
        let finishes = cars.indices.map { i -> Finish in
            let livery = comparison ? .plumbing : fleet ? VehicleArt.Livery(rawValue:i) : nil
            let color = livery.map { String(format:"%06X",$0.paint) } ?? (matched ? Example.traffic.paint : paints[i])
            let example: [VehicleArt.Wear] = [.worn,.rusty,.dusty,.clean,.clean,.clean,.worn,.dusty,
                                               .clean,.dusty,.rusty,.dusty,.clean,.worn,.rusty,.dusty]
            let wear = comparison ? VehicleArt.Wear.allCases[i] : fleet ? example[i] : .clean
            let id = comparison ? String(describing:wear) : livery.map { String(describing:$0) } ?? cars[i].id
            return Finish(id:id,model:cars[i].id,name:fleet || comparison ? id.capitalized : cars[i].name,
                          type:fleet || comparison ? cars[i].name : cars[i].type,paint:color,
                          disc:comparison || buses ? 6 : matched || livery == .police ? 0 : discs[i],
                          logo:livery?.rawValue,wear:wear.rawValue)
        }
        var reviews = [Review]()
        for (car,finish) in zip(cars,finishes) {
            try autoreleasepool {
                let folder = car.id == Example.traffic.id ? materials : models
                let art = try VehicleArt(model:folder.appendingPathComponent(car.id+".json"),materials:materials)
                let root = SCNNode()
                let mounted = art.mount(on:root,paint:UInt32(finish.paint,radix:16)!,disc:finish.disc,
                                        livery:finish.logo.flatMap(VehicleArt.Livery.init(rawValue:)),
                                        wear:VehicleArt.Wear(rawValue:finish.wear)!)
                scene.rootNode.addChildNode(root)
                defer { root.removeFromParentNode() }
                for panel in VehicleArt.Panel.allCases {
                    let exists = buses ? panel == .frontRight : panel == .hood ? car.profile.body != "van" : car.doors==4 || (panel != .rearLeft && panel != .rearRight)
                    art.setOpening(0.7,for:panel,on:mounted)
                    for group in [mounted.near,mounted.far] {
                        precondition(group.childNodes.contains { $0.simdOrientation.angle>0.1 } == exists)
                    }
                    art.setOpening(0,for:panel,on:mounted)
                }
                let wheels = mounted.wheels.map { $0.childNodes[0] }
                let near = wheels.map { $0.geometry! }
                let far = near.map { $0.levelsOfDetail!.first!.geometry! }
                var costs = [String:VehicleBudget]()
                func snapshot(_ name: String,_ eye: SIMD3<Float>,target: SIMD3<Float> = [0,0.93,0]) throws {
                    try autoreleasepool {
                        camera.simdPosition = eye
                        camera.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
                        let shot = renderer.snapshot(atTime:0,with:size,antialiasingMode:.multisampling4X)
                        guard let raw = shot.tiffRepresentation, let image = NSBitmapImageRep(data:raw),
                              let png = image.representation(using:.png,properties:[:]) else {
                            throw NSError(domain:"VehicleLineup",code:3,userInfo:[NSLocalizedDescriptionKey:"No Metal snapshot for \(name)"])
                        }
                        try png.write(to:output.appendingPathComponent(finish.id+"-"+name+".png"))
                    }
                }
                if let damage {
                    art.setDamage(damage,model:.sedan,on:mounted)
                }
                for distant in [false,true] {
                    let trim = distant ? art.farTrim : art.nearTrim
                    let suffix = distant ? "-far" : "-near"
                    mounted.near.isHidden = distant
                    mounted.far.isHidden = !distant
                    for (node,geo) in zip(wheels,distant ? far : near) {
                        node.geometry = SCNGeometry(sources:geo.sources,elements:geo.elements)
                        node.geometry?.materials = geo.materials
                        node.geometry?.name = geo.name
                    }
                    if damage != nil {
                        let eye = SIMD3<Float>(-8.2,5.75,-12.7) * (distant ? 2.2 : 1)
                        for (name,position) in [("front",eye),("rear",eye * [1,1,-1])] {
                            try snapshot(name+suffix,position)
                            print(name+suffix,VehicleBudget(root,trim:trim).total)
                        }
                        continue
                    }
                    for (name,eye) in views {
                        if name == "hood" && (buses || car.profile.body == "van") { continue }
                        floorNode.isHidden = name == "underbody"
                        art.setOpening(name=="open" ? 0.9 : 0,for:buses ? .frontRight : .frontLeft,on:mounted)
                        art.setOpening(name=="hood" ? 0.85 : 0,for:.hood,on:mounted)
                        costs[name+suffix] = VehicleBudget(root,trim:trim)
                        try snapshot(name+suffix,eye)
                    }
                    if matched {
                        let hub = mounted.wheels[0].simdPosition
                        costs["wheel"+suffix] = VehicleBudget(root,trim:trim)
                        try snapshot("wheel"+suffix,hub+[-3.65,0.67,-2.36],target:hub)
                        costs["roof"+suffix] = VehicleBudget(root,trim:trim)
                        try snapshot("roof"+suffix,[0,22,10])
                        for mode in Inspection.allCases {
                            costs[mode.rawValue+suffix] = VehicleBudget(root,trim:trim)
                            let clone = root.clone()
                            mode.apply(to:clone)
                            root.isHidden = true
                            scene.rootNode.addChildNode(clone)
                            defer { clone.removeFromParentNode(); root.isHidden = false }
                            try snapshot(mode.rawValue+suffix,views[1].1)
                            if mode == .normals {
                                costs["rearNormals"+suffix] = costs["normals"+suffix]
                                try snapshot("rearNormals"+suffix,views[2].1)
                            }
                            if mode == .clay {
                                costs["overhead"+suffix] = costs["clay"+suffix]
                                try snapshot("overhead"+suffix,[0,22,10])
                            }
                            if mode == .wire {
                                costs["profile"+suffix] = costs["wire"+suffix]
                                try snapshot("profile"+suffix,views[0].1)
                            }
                        }
                    }
                }
                if damage != nil { return }
                reviews.append(Review(finish:finish,wheelbase:art.wheelbase,radius:art.radius,doors:car.doors,costs:costs))
                print(finish.id,costs["side-near"]!.total,costs["side-far"]!.total)
            }
        }
        if damage != nil { return }
        let encoder = JSONEncoder()
        try encoder.encode(finishes).write(to:output.appendingPathComponent("finishes.json"))
        let report = try encoder.encode(reviews)
        try report.write(to:output.appendingPathComponent("review.json"))
        var collections = [String:String]()
        for folder in ["Before","Catalog","Fleet","Wear","Buses"] {
            let path = output.appendingPathComponent(folder+"/review.json")
            if FileManager.default.fileExists(atPath:path.path) {
                collections[folder] = try String(contentsOf:path,encoding:.utf8)
            }
        }
        let sets = collections.sorted { $0.key < $1.key }.map { $0.key+":"+$0.value }.joined(separator:",")
        let template = try String(contentsOf:base.appendingPathComponent("Tests/VehicleReview.html"),encoding:.utf8)
        let page = template.replacingOccurrences(of:"__REVIEWS__",with:String(decoding:report,as:UTF8.self))
            .replacingOccurrences(of:"__COLLECTIONS__",with:"{"+sets+"}")
            .replacingOccurrences(of:"__LIMITS__",with:"[\(VehicleBudget.nearTarget),\(VehicleBudget.farTarget),\(VehicleBudget.sectionLimit)]")
        try page.write(to:output.appendingPathComponent("index.html"),atomically:true,encoding:.utf8)
    }
}
