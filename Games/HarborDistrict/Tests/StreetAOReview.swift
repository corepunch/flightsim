import Foundation
import SceneKit
import Metal
import AppKit

@main struct ReviewStreetAO {
    static func main() throws {
        let w = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let v = CityRenderer(world:w)
        let r = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
        r.scene=v.scene
        r.pointOfView=v.camera
        let output = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "/tmp",isDirectory:true)
        let open = SIMD3<Float>(-23,0.104,-1)
        let alley = SIMD3<Float>(-23,0.104,-17)
        let visibility = HarborVertexAO.field(for:w.lots)
        precondition(visibility(open) > 0.96, "Open road darkened: \(visibility(open))")
        precondition(visibility(alley) < 0.63, "Alley should see less sky: \(visibility(alley))")
        precondition(visibility([-23,31,-17]) == 1, "AO should respect the top of each building")
        let west = w.lots.first { distance($0.center,Vec(-32,-17.8)) < 0.02 }!
        precondition(HarborVertexAO.field(for:w.lots,excluding:west)(alley) > visibility(alley)+0.1)
        print("Visibility: open \(visibility(open)), alley \(visibility(alley)).")
        let court = SIMD3<Float>(19.5,HarborPavement.slab,-61)
        let mouth = visibility([19.5,HarborPavement.slab,-56.6])
        let deep = visibility(court)
        precondition(deep < 0.30 && mouth > deep+0.20)
        let wing = w.lots.first { $0.placementID == "r0c2.court-east" }!
        let single = HarborVertexAO.field(for:w.lots,excluding:wing)(court)
        precondition(single > deep+0.25)
        precondition(abs(HarborVertexAO.field(for:w.lots+w.lots)(court)-deep) < 0.00001)
        print("Courtyard ground visibility: deep \(deep), mouth \(mouth), single wall \(single).")
        let mercer = w.lots.first { distance($0.center,Vec(-14.8,-14.8)) < 0.02 }!
        let eastWall = HarborVertexAO.wallField(for:w.lots,owner:west)
        let westWall = HarborVertexAO.wallField(for:w.lots,owner:mercer)
        let facingLeft = eastWall([-24.6,1.9,-15],[1,0])
        let facingRight = westWall([-21.4,1.9,-15],[-1,0])
        let openSide = westWall([-14.8,1.9,-8.2],[0,1])
        let opposite = westWall([-21.4,1.9,-15],[1,0])
        let above = westWall([-21.4,31,-15],[-1,0])
        precondition(max(facingLeft,facingRight) < 0.32 && openSide > 0.65 && above == 1 && opposite > 0.73,
                     "Facing walls must receive much less ambient than exposed sides: \(facingLeft), \(facingRight), \(openSide), \(opposite), \(above)")
        print("Wall sky visibility: facing \(facingLeft), \(facingRight), exposed \(openSide).")
        let aperture = HarborVertexAO.Recess(left:-2.2,right:2.2,bottom:0.105,top:2.58,depth:1.55)
        let atMouth = aperture.visibility([0,1.9,0],normal:[0,0,1])
        let recessed = aperture.visibility([0,1.9,-1.54],normal:[0,0,1])
        let backFloor = aperture.visibility([0,0.105,-1.51],normal:[0,1,0])
        precondition(atMouth == 1 && recessed < 0.65 && backFloor < 0.65,
                     "Entrance did not shade itself: \(atMouth), \(recessed), \(backFloor)")
        print("Recess visibility: mouth \(atMouth), back \(recessed), floor \(backFloor).")
        var walls = [(SCNNode, SCNGeometry)]()
        var changes = [(SCNNode, SCNGeometry)]()
        var mercerFaces = 0
        var entrances = 0
        var courtChecked = false
        v.scene.rootNode.enumerateChildNodes { node,_ in
            if node.light?.type == .directional { node.light?.castsShadow=false }
            guard let g=node.geometry else { return }
            if node.name == "Facade:entrance" {
                precondition(g.sources(for:.color).count == 1 && g.boundingBox.min.z < -1.50 &&
                             g.boundingBox.max.x >= 6.59, "Mercer entrance lost its geometry or AO")
                entrances += 1
            }
            if node.name?.hasPrefix("Photo:mercer-photo-") == true {
                // All four sides retain the overhanging two storeys and
                // cornice even when the close-up window geometry drops out.
                precondition(g.boundingBox.max.z >= 0.61, "Missing Mercer cornice silhouette")
                precondition(g.sources(for:.color).count == 1, "Missing Mercer vertex AO")
                precondition(g.sources(for:.color).first?.vectorCount == g.sources(for:.vertex).first?.vectorCount)
                mercerFaces += 1
            }
            guard let color=g.sources(for:.color).first else { return }
            precondition(color.vectorCount == g.sources(for:.vertex).first?.vectorCount)
            if node.name == "StreetBlock:paving-and-curb",g.boundingBox.min.x < 19.5,
               g.boundingBox.max.x > 19.5,g.boundingBox.min.z < -61,g.boundingBox.max.z > -61 {
                let points = g.sources(for:.vertex)[0]
                let vertices = points.data, colors = color.data
                func sample(_ i: Int) -> SIMD3<Float> {
                    let offset = points.dataOffset+i*points.dataStride
                    let x = vertices.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:offset,as:Float.self) }
                    let z = vertices.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:offset+8,as:Float.self) }
                    let value = colors.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:color.dataOffset+i*color.dataStride,as:Float.self) }
                    return [x,value,z]
                }
                let indices = g.elements[0].data.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
                var columns = Set<Float>()
                for i in stride(from:0,to:indices.count,by:3) {
                    let triangle = indices[i..<(i+3)].map { sample(Int($0)) }
                    let p = (triangle[0]+triangle[1]+triangle[2])/3
                    guard abs(p.x-19.5) < 1.2 && abs(p.z+61) < 1.5 else { continue }
                    let xs = triangle.map(\.x)
                    precondition(xs.max()!-xs.min()! <= 0.501 && p.y < 0.36)
                    columns.formUnion(xs)
                }
                precondition(columns.count >= 6,"Paving must resolve the 2.4 m passage")
                courtChecked = true
                print("PASS: \(columns.count) columns of shaded pavement vertices across the court.")
            }
            if node.parent?.name == "StreetBlock:surfaces" && node.name?.hasPrefix("StreetBlock:") == true {
                changes.append((node,g))
                return
            }
            var parent = node.parent
            while let group = parent {
                if group.name == "Facade:near" || group.name == "Facade:far" || group.name == "Facade:shared" {
                    walls.append((node,g))
                    break
                }
                parent = group.parent
            }
        }
        precondition(courtChecked,"Missing courtyard paving mesh")
        precondition(entrances == 2, "Missing entrance detail or proxy")
        precondition(mercerFaces == 8, "Missing Mercer near or far façades")
        precondition(changes.count >= 6, "Street AO missing from the authored block")
        func snap(_ name:String,_ eye:SIMD3<Float>,_ focus:SIMD3<Float>,_ fov:CGFloat,_ width:Int=1300) throws {
            w.player.position=Vec(eye.x,eye.z)
            w.photoMode=true
            w.cameraYaw=bearing(Vec(focus.x-eye.x,focus.z-eye.z))
            w.cameraPitch=atan2(focus.y-eye.y,length(Vec(focus.x-eye.x,focus.z-eye.z)))
            v.update(world:w,dt:0)
            v.camera.simdPosition=eye
            v.camera.simdLook(at:focus,up:[0,1,0],localFront:[0,0,-1])
            v.camera.camera?.fieldOfView=fov
            let shot=r.snapshot(atTime:0,with:CGSize(width:width,height:width*9/16),antialiasingMode:.multisampling4X)
            guard let tiff=shot.tiffRepresentation,let bmp=NSBitmapImageRep(data:tiff),
                  let data=bmp.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to:output.appendingPathComponent("Harbor-AO-\(name).png"))
        }
        try snap("Alley",[-23.05,2.15,-11.2],[-23.0,1.4,-27],57)
        func removeColors(_ pairs: [(SCNNode,SCNGeometry)]) {
            for (node,g) in pairs {
                let sources:[SCNGeometrySource] = [.vertex,.normal,.texcoord,.tangent].flatMap { g.sources(for:$0) }
                let uncolored=SCNGeometry(sources:sources,elements:g.elements)
                uncolored.materials=g.materials
                node.geometry=uncolored
            }
        }
        removeColors(changes)
        try snap("AlleyControl",[-23.05,2.15,-11.2],[-23.0,1.4,-27],57)
        for (node,g) in changes { node.geometry=g }
        precondition(walls.count > 30, "Missing textured and procedural wall AO")
        let sun = v.scene.rootNode.childNodes.first { $0.light?.type == .directional }!.light!
        let intensity = sun.intensity
        sun.intensity=0
        try snap("WallsAlley",[-23.05,2.15,-11.2],[-23.0,2.25,-27],57)
        try snap("WallsOpen",[-11.3,1.95,-1],[-13.4,3.8,-8],56)
        try snap("Entrance",[-14.8,1.62,-3.5],[-14.8,1.65,-9.6],59)
        removeColors(walls)
        try snap("EntranceWithout",[-14.8,1.62,-3.5],[-14.8,1.65,-9.6],59)
        try snap("WallsAlleyWithout",[-23.05,2.15,-11.2],[-23.0,2.25,-27],57)
        try snap("WallsOpenWithout",[-11.3,1.95,-1],[-13.4,3.8,-8],56)
        for (node,g) in walls { node.geometry=g }
        sun.intensity=intensity
        v.scene.rootNode.enumerateChildNodes { node,_ in
            if node.light?.type == .directional { node.light?.castsShadow=true }
        }
        try snap("DefaultAlley",[-23.05,2.15,-11.2],[-23.0,2.25,-27],57)
        try snap("MercerCorner",[-2.8,2.25,-1.7],[-10.6,4.35,-12.1],53)
        try snap("MercerAlley",[-27,2.2,-4],[-18.5,3.8,-16.3],52)
        try snap("Block",[-6,5.2,3],[-24,7.0,-21.5],61)
    }
}
