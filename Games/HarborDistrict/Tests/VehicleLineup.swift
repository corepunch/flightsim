// Manual body review. Use the same materials, articulation and tires as traffic.
import AppKit
import Metal
import SceneKit

private struct Example: Decodable {
    let id, name, type, paint: String
    struct Profile: Decodable { let doors: Int?, body: String? }
    let profile: Profile
    var doors: Int { profile.doors ?? 4 }
}

@main private struct VehicleLineup {
    static func main() throws {
        let models = URL(fileURLWithPath:CommandLine.arguments[1])
        let output = URL(fileURLWithPath:CommandLine.arguments[2])
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let base = URL(fileURLWithPath:"Games/HarborDistrict")
        let data = try Data(contentsOf:base.appendingPathComponent("Tools/VehicleSource/Lineup.json"))
        let catalog = try JSONDecoder().decode([Example].self,from:data)
        let comparison = CommandLine.arguments.contains("--wear")
        let fleet = CommandLine.arguments.contains("--fleet")
        let examples = ["muelle","muelle","pico","bahia","regent","regent","muelle","estero",
                        "coral","muelle","sierra","muelle","bahia","marlin","cayo","estero"]
        let cars: [Example]
        if comparison {
            cars = Array(repeating:catalog.first { $0.id == "muelle" }!,count:VehicleArt.Wear.allCases.count)
        } else {
            cars = fleet ? examples.map { id in catalog.first { $0.id == id }! } : catalog
        }
        let scene = SCNScene()
        let renderer = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
        renderer.scene = scene
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera!.projectionDirection = .vertical
        camera.camera!.fieldOfView = 12.5
        scene.rootNode.addChildNode(camera)
        renderer.pointOfView = camera
        let floor = SCNFloor()
        floor.reflectivity = 0
        floor.firstMaterial = SCNMaterial()
        floor.firstMaterial!.diffuse.contents = VehicleArt.Paint.color(0xDFE4E9)
        floor.firstMaterial!.specular.contents = NSColor.black
        scene.rootNode.addChildNode(SCNNode(geometry:floor))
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
        let views: [(String,SIMD3<Float>)] = fleet ? [
            ("side",[-15.7,3.05,0]),("opposite",[15.7,3.05,0]),("front",[-12.4,4.3,-9.6]),
            ("open",[-12.6,5,-8.2]),("far",[-32,6,-18])
        ] : [
            ("front",[-12.4,4.3,-9.6]),("side",[-15.7,3.05,0]),("rear",[-12.4,4.3,9.6]),
            ("open",[-12.6,5,-8.2]),("hood",[-9,12,-14]),("far",[-32,6,-18])
        ]
        // Draw without replacement so the review covers every finish.
        var paints = cars.map(\.paint)
        var discs = cars.indices.map { $0 % VehicleArt.discCount }
        if !CommandLine.arguments.contains("--catalog") {
            paints.shuffle()
            discs.shuffle()
        }
        precondition(!fleet || cars.count == VehicleArt.Livery.allCases.count)
        struct Finish: Encodable {
            let id, model, paint: String
            let disc: Int
            let logo: Int?
            let wear: Int
        }
        let finishes = cars.indices.map { i -> Finish in
            let livery = comparison ? .plumbing : fleet ? VehicleArt.Livery(rawValue:i) : nil
            let color = livery.map { String(format:"%06X",$0.paint) } ?? paints[i]
            let example: [VehicleArt.Wear] = [.worn,.rusty,.dusty,.clean,.clean,.clean,.worn,.dusty,
                                               .clean,.dusty,.rusty,.dusty,.clean,.worn,.rusty,.dusty]
            let wear = comparison ? VehicleArt.Wear.allCases[i] : fleet ? example[i] : .clean
            return Finish(id:comparison ? String(describing:wear) : livery.map { String(describing:$0) } ?? cars[i].id,model:cars[i].id,
                          paint:color,disc:comparison ? 6 : livery == .police ? 0 : discs[i],logo:livery?.rawValue,wear:wear.rawValue)
        }
        try JSONEncoder().encode(finishes).write(to:output.appendingPathComponent("finishes.json"))
        for (car,finish) in zip(cars,finishes) {
            try autoreleasepool {
                let art = try VehicleArt(model:models.appendingPathComponent(car.id+".json"),
                                         materials:base.appendingPathComponent("Data/Vehicles"))
                let root = SCNNode()
                let mounted = art.mount(on:root,paint:UInt32(finish.paint,radix:16)!,disc:finish.disc,
                                        livery:finish.logo.flatMap(VehicleArt.Livery.init(rawValue:)),
                                        wear:VehicleArt.Wear(rawValue:finish.wear)!)
                scene.rootNode.addChildNode(root)
                defer { root.removeFromParentNode() }
                for panel in VehicleArt.Panel.allCases {
                    let exists = panel == .hood ? car.profile.body != "van" : car.doors==4 || (panel != .rearLeft && panel != .rearRight)
                    art.setOpening(0.7,for:panel,on:mounted)
                    for group in [mounted.near,mounted.far] {
                        precondition(group.childNodes.contains { $0.simdOrientation.angle>0.1 } == exists)
                    }
                    art.setOpening(0,for:panel,on:mounted)
                }
                for (name,eye) in views {
                    try autoreleasepool {
                        mounted.near.isHidden = name=="far"
                        mounted.far.isHidden = name != "far"
                        art.setOpening(name=="open" ? 0.9 : 0,for:.frontLeft,on:mounted)
                        art.setOpening(name=="hood" ? 0.85 : 0,for:.hood,on:mounted)
                        camera.simdPosition = eye
                        camera.simdLook(at:[0,0.93,0],up:[0,1,0],localFront:[0,0,-1])
                        let shot = renderer.snapshot(atTime:0,with:size,antialiasingMode:.multisampling4X)
                        let image = NSBitmapImageRep(data:shot.tiffRepresentation!)!
                        try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(finish.id+"-"+name+".png"))
                    }
                }
                print("Verified",car.id,car.doors,"doors")
            }
        }
        if fleet || comparison { return }
        for (name,_) in views where name != "far" {
            let cell = Int(size.width), height = Int(size.height)
            let sheet = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:cell*cars.count,pixelsHigh:height+142,
                                         bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                                         colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:sheet)
            NSColor.white.setFill()
            NSRect(x:0,y:0,width:cell*cars.count,height:height+142).fill()
            for (i,car) in cars.enumerated() {
                let finish = finishes[i]
                let shot = NSImage(contentsOf:output.appendingPathComponent(finish.id+"-"+name+".png"))!
                shot.draw(in:NSRect(x:i*cell,y:142,width:cell,height:height))
                let text = "\(car.name)   /   \(car.type)   /   \(car.doors) doors" as NSString
                let style: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:39,weight:.medium),
                                                           .foregroundColor:NSColor(white:0.13,alpha:1)]
                let width = text.size(withAttributes:style).width
                text.draw(at:NSPoint(x:CGFloat(i*cell)+(CGFloat(cell)-width)/2,y:48),withAttributes:style)
            }
            NSGraphicsContext.restoreGraphicsState()
            try sheet.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("lineup-"+name+".png"))
        }
    }
}
