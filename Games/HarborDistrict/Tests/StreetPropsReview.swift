import Foundation
import SceneKit
import Metal
import AppKit

@main struct ReviewStreetProps {
    static func main() throws {
        let w = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let v = CityRenderer(world:w)
        let r = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
        r.scene=v.scene
        r.pointOfView=v.camera
        w.npcs.removeAll(); w.cars.removeAll(); w.photoMode=true
        let output = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "/tmp",isDirectory:true)
        let expected = HarborStreetFurnishing.Kind.allCases.map { "Street:"+$0.rawValue }
        func checkPropTransforms(_ detail: String) {
            var nodes = [SCNNode]()
            v.scene.rootNode.enumerateChildNodes { node,_ in
                if node.name?.hasPrefix("Street:") == true { nodes.append(node) }
            }
            func matches(_ actual: Float, _ expected: Float) -> Bool {
                actual.isFinite && abs(actual-expected) <= 1e-4
            }
            for prop in w.furnishings {
                let expectedY = HarborPavement.slab+prop.lift
                guard let index = nodes.firstIndex(where: { node in
                    guard node.name == "Street:\(prop.kind.rawValue)" else { return false }
                    let position = node.simdWorldPosition
                    let transform = node.simdWorldTransform
                    let axis = transform.columns.2
                    let yaw = atan2(axis.x,axis.z)
                    return matches(position.x,prop.center.x) && matches(position.y,expectedY)
                        && matches(position.z,prop.center.y) && abs(shortAngle(yaw-prop.yaw)) <= 1e-4
                }) else { fatalError("No \(detail) rendered transform matches \(prop.kind) at \(prop.center)") }
                nodes.remove(at:index)
            }
            precondition(nodes.isEmpty,"Unmatched rendered street-prop nodes at \(detail)")
        }
        let mercerLoop = HarborDistrictDefinition.loop(column:1,row:1,pedestrian:true)
        for prop in w.furnishings where prop.lift == 0 {
            precondition(!w.clear(prop.center,radius:0.25),"Prop lacks collision: \(prop.kind)")
        }
        for i in mercerLoop.indices {
            let a=mercerLoop[i], b=mercerLoop[(i+1)%mercerLoop.count]
            for t in 0...200 {
                let p=a+(b-a)*Float(t)/200
                precondition(!w.furnishings.contains { $0.blocks(p,radius:0.34) },"Prop blocks the patrol")
            }
        }
        for name in expected {
            guard let node=v.scene.rootNode.childNode(withName:name,recursively:true) else { fatalError("Missing \(name)") }
            // The lamp's child lens has its own bounds. Check the packed body directly.
            guard let bounds = node.geometry?.boundingBox else { fatalError("Missing mesh for \(name)") }
            precondition(Float(bounds.max.y-bounds.min.y) >= 0.1,"Missing \(name) geometry")
        }
        // Check the original seven Mercer placements against their own budget.
        w.player.position=Vec(-18,-9)
        v.update(world:w,dt:0)
        v.camera.simdPosition = [-18,2,-9]
        v.worldScene.update(forCamera:v.camera,viewport:.zero,time:0)
        checkPropTransforms("near")
        var triangles = 0, propNodes = 0
        v.scene.rootNode.enumerateChildNodes { node,_ in
            guard node.name?.hasPrefix("Street:") == true, let geometry=node.geometry else { return }
            let p = node.simdWorldPosition
            guard w.city.district.furnishings.contains(where: {
                distance($0.center,Vec(p.x,p.z)) < 0.001 && abs(p.y-HarborPavement.slab-$0.lift)<0.001
            }) else { return }
            propNodes += 1
            triangles += geometry.elements.reduce(0) { $0 + $1.primitiveCount }
        }
        precondition(propNodes == 7 && triangles <= 9_000,"Street foreground budget exceeded: \(triangles)")
        print("Street kit: \(propNodes) placements / \(triangles) near triangles.")
        var finishes = [String:SCNMaterial]()
        func total(_ mesh: SCNGeometry) -> Int {
            mesh.elements.reduce(0) { $0 + $1.primitiveCount }
        }
        func checkBake(_ geometry: SCNGeometry, _ far: SCNGeometry?) {
            for level in [geometry,far].compactMap({$0}) {
                precondition(level.materials.count == level.elements.count)
                precondition(Set(level.materials.map { $0.name! }).count == level.elements.count)
                for m in level.materials {
                    let name = m.name!
                    if let seen = finishes[name] { precondition(seen === m) }
                    finishes[name] = m
                    let image = m.diffuse.contents as! CGImage
                    let tiled = name != "books" && name != "signs"
                    let small = ["black","brass","cream","pierLens","glass","post"].contains(name)
                    let edge = !tiled || name == "fabric" ? 256 : (small ? 64 : 128)
                    precondition(image.width == edge && image.height == edge)
                    precondition((m.diffuse.wrapS == .repeat) == tiled && (m.diffuse.wrapT == .repeat) == tiled)
                }
                let uv = level.sources(for:.texcoord)[0]
                let colors = level.sources(for:.color)
                precondition(colors.count == 1 && colors[0].vectorCount == uv.vectorCount)
                let ao = colors[0]
                precondition(ao.componentsPerVector == 4 && ao.bytesPerComponent == 4 && ao.usesFloatComponents)
                ao.data.withUnsafeBytes { bytes in
                    var low: Float = 1, high: Float = 0
                    for i in 0..<ao.vectorCount {
                        let v = bytes.loadUnaligned(fromByteOffset:ao.dataOffset+i*ao.dataStride,as:SIMD4<Float>.self)
                        precondition(v.x == v.y && v.y == v.z && v.w == 1 && (0...1).contains(v.x))
                        low = min(low,v.x)
                        high = max(high,v.x)
                    }
                    precondition(low < high,"Missing vertex occlusion")
                }
                for (element,m) in zip(level.elements,level.materials) {
                    let tiled = m.diffuse.wrapS == .repeat
                    element.data.withUnsafeBytes { indices in
                        uv.data.withUnsafeBytes { bytes in
                            for k in 0..<(3*element.primitiveCount) {
                                let i = Int(indices.loadUnaligned(fromByteOffset:2*k,as:UInt16.self))
                                precondition(i < uv.vectorCount)
                                for j in 0..<2 {
                                    let t = bytes.loadUnaligned(fromByteOffset:uv.dataOffset+i*uv.dataStride+4*j,as:Float.self)
                                    precondition(t.isFinite && (tiled || (t >= 3.0/256 && t <= 253.0/256)))
                                }
                            }
                        }
                    }
                }
            }
        }
        for kind in HarborStreetFurnishing.Kind.allCases {
            let mesh = StreetPropRenderer.Mesh(kind.rawValue)
            checkBake(mesh.near,mesh.far)
        }
        let bench = v.scene.rootNode.childNode(withName:"Street:bench",recursively:true)!
        let nearCount = total(bench.geometry!)
        var fixtures = 0
        for room in w.city.interiors {
            let root = v.scene.rootNode.childNode(withName:"Interior:"+room.lot.placementID,recursively:true)!
            let pieces = root.childNodes.filter { $0.name?.hasPrefix("Fixture:") == true }
            for item in room.fixtures {
                let matches = pieces.filter { part in
                    let pos = part.simdPosition
                    let delta = simd_abs(Vec(pos.x,pos.z)-item.center)
                    let bounds = part.geometry!.boundingBox
                    let low = pos.y + Float(bounds.min.y)*part.simdScale.y
                    let high = pos.y + Float(bounds.max.y)*part.simdScale.y
                    return part.name == "Fixture:"+item.kind.rawValue &&
                        delta.x < item.size.x/2 && delta.y < item.size.y/2 &&
                        abs(low-GroundFloor.floor) < 0.001 && abs(high-low-item.height) < 0.001
                }
                precondition(!matches.isEmpty,"Missing \(item.kind) in \(room.lot.placementID)")
            }
            for part in pieces {
                let model = part.geometry!, lod = model.levelsOfDetail!.first!.geometry!
                precondition(total(lod) < total(model))
                checkBake(model,lod)
                fixtures += 1
            }
        }
        precondition(finishes.count == 20)
        let cabinet = StreetPropRenderer.Mesh("cabinet").near
        for mesh in [bench.geometry!,cabinet] {
            precondition(mesh.materials.contains { $0 === finishes["wood2"] })
        }
        print("Checked \(fixtures) furniture meshes across \(w.city.interiors.count) walk-in interiors.")
        w.player.position = Vec(500,500)
        v.update(world:w,dt:0)
        checkPropTransforms("far")
        precondition(bench.isHidden && total(bench.geometry!) < nearCount)
        func shot(_ name:String,_ eye:SIMD3<Float>,_ target:SIMD3<Float>,_ fov:CGFloat,
                  override: (SCNNode, SCNGeometry)? = nil) throws {
            w.player.position=Vec(eye.x,eye.z)
            let delta=target-eye
            w.cameraYaw=bearing(Vec(delta.x,delta.z))
            v.update(world:w,dt:0)
            if name == "Network" {
                v.scene.fogStartDistance = 570
                v.scene.fogEndDistance = 680
            }
            v.camera.simdPosition=eye
            v.camera.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
            v.worldScene.update(forCamera:v.camera,viewport:.zero,time:0)
            v.camera.camera?.fieldOfView=fov
            // Hold the camera fixed across detail levels and lighting passes.
            let selected = override?.0.geometry
            if let (node,model) = override { node.geometry = model }
            defer { override?.0.geometry = selected }
            let image=r.snapshot(atTime:0,with:CGSize(width:1360,height:768),antialiasingMode:.multisampling4X)
            guard let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),
                  let data=rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to:output.appendingPathComponent("Harbor-\(name).png"))
        }
        let decks = try Marina.Decks.packaged.get()
        for (name,pier) in Marina.landings {
            let node = v.scene.rootNode.childNode(withName:name,recursively:true)!
            precondition(node.simdWorldPosition == SIMD3<Float>(vec(pier.center,Marina.level)))
            let mesh = node.geometry!, far = mesh.levelsOfDetail!.first!.geometry!
            precondition(total(mesh) <= 270 && total(far) <= 140 && total(far) < total(mesh))
            precondition(mesh.elements[0].primitiveCount <= 52 && far.elements[0].primitiveCount <= 20)
            for geometry in [mesh,far] {
                precondition(geometry.materials.count == 3 && geometry.materials[0] === mesh.materials[0])
                let bounds = geometry.boundingBox
                for corner in [bounds.min,bounds.max] {
                    let extent = simd_abs(Vec(Float(corner.x),Float(corner.z)))
                    precondition(distance(extent,pier.half)<0.001,"Deck edges must stay flush")
                }
            }
            // Sample both halves of the diagonal splits and the uninterrupted edges.
            for i in 0..<32 {
                let z = pier.half.y*((Float(i)+0.5)/16-1)
                for x in [-pier.half.x+0.01,0,pier.half.x-0.01] {
                    let hit = node.hitTestWithSegment(from:SCNVector3(x,0.1,z),to:SCNVector3(x,-0.1,z)).first!
                    let height = decks.height(at:pier.center+Vec(x,z))!
                    precondition(abs(Float(hit.worldCoordinates.y)-height)<0.001,"Walking height diverges from \(name)")
                }
            }
            print("\(name): \(total(mesh))/\(total(far)) triangles.")
        }
        try shot("Bridges",[286,215,5],[90,0,0],74)
        try shot("Breakwater",[177,5.1,81],[166,1.5,126],54)
        try shot("Island",[179,2.4,-59],[180,0.94,-29],53)
        try shot("Headland",[103,3.8,-118],[110,0.8,-150],55)
        let startFog = v.scene.fogStartDistance, endFog = v.scene.fogEndDistance
        try shot("Network",[12,362,0.1],[12,0,0],56)
        v.scene.fogStartDistance = startFog
        v.scene.fogEndDistance = endFog
        try shot("Pier-Boarding",[-10,1.22,-139],[-9,-0.05,-150],49)
        try shot("Pier-Promenade",[85,1.28,-143],[86,0,-154],51)
        try shot("Pier-Launch",[-6.3,1.05,-153],[-8.35,-0.5,-157.3],43)
        try shot("Pier-Liner",[89.3,1.12,-150],[87.1,-0.5,-154.9],42)
        try shot("Pier-Launch-Far",[24,12,-123],[-9,-0.5,-151],18)
        try shot("Pier-Liner-Far",[126,12,-131],[86,-0.5,-154],20)
        let shades = v.scene.rootNode.childNodes(passingTest: { node,_ in node.name == "Beach parasol" })
        precondition(shades.count == 24 && shades.count == Coast.umbrellas.count)
        precondition(Set(shades.map { ObjectIdentifier($0.geometry!) }).count == 2)
        for (i,shade) in Coast.umbrellas.enumerated() {
            let item = shades.first { $0.simdWorldPosition == SIMD3<Float>(vec(shade.center,Coast.bed(shade.center))) }!
            let near = item.geometry!, far = near.levelsOfDetail!.first!.geometry!
            precondition(item.castsShadow && !Coast.open(shade.center))
            precondition(total(near) == 72 && total(far) == 32)
            for g in [near,far] {
                precondition(g.elements.count == 2 && g.materials[0] === ArchitecturePhotos.steel)
                let cloth = g.materials[1]
                precondition(cloth === near.materials[1] && cloth.isDoubleSided)
                precondition((cloth.shaderModifiers?[.surface] != nil) == ((i+i/3)%2 == 1))
                precondition(!g.sources(for:.normal).isEmpty && !g.sources(for:.color).isEmpty)
                let bounds = g.boundingBox
                precondition(abs(bounds.max.y-2.49)<0.001 && abs(bounds.max.x-1.66)<0.001)
            }
        }
        try shot("Parasol-Top",[-1.2,4.1,-130],[-6,0.93,-133],35)
        try shot("Parasol-Under",[-5.65,0.75,-132.3],[-6.3,1.63,-133.7],67)
        let beachNodes = v.scene.rootNode.childNodes(passingTest: { node,_ in node.name?.hasPrefix("Beach:") == true || node.name?.hasPrefix("Pier:") == true })
        for prop in Coast.furnishings {
            let item = beachNodes.first { node in
                let pos = node.simdWorldPosition
                return node.name == (Marina.onPier(prop.center) ? "Pier:" : "Beach:")+prop.kind.rawValue && distance(Vec(pos.x,pos.z),prop.center) < 0.001
            }!
            let model = item.geometry!, lod = model.levelsOfDetail!.first!.geometry!
            checkBake(model,lod)
            precondition(total(lod) < total(model))
            let contact: Vec
            switch prop.kind {
            case .lounger,.loungerRaised: contact = [0.30,0.75]
            case .picnicTable: contact = [0.65,0.51]
            case .lifeRing: contact = [0.045,0.04]
            case .pierBench: contact = [0.63,0.19]
            case .pierLight:
                contact = [0.11,0.11]
                for tier in [model,lod] {
                    precondition(tier.materials.contains { $0.name == "pierLens" && $0.emission.contents != nil })
                }
            }
            for x in [-contact.x,contact.x] {
                for z in [-contact.y,contact.y] {
                    let foot = item.simdConvertPosition([x,0,z],to:nil)
                    let p = Vec(foot.x,foot.z)
                    let surface = decks.height(at:p) ?? Coast.bed(p)
                    precondition(foot.y <= surface && foot.y > surface-0.03)
                }
            }
        }
        try shot("Picnic-North",[-53.8,1.3,-122.1],[-56,0.35,-124.7],37)
        try shot("Picnic-East",[121.2,1.35,-10.4],[124.7,0.43,-8],37)
        try shot("Picnic-North-Far",[-28,2.4,-121.4],[-56,0.2,-124.7],11)
        try shot("Picnic-East-Far",[121.6,2.4,19],[124.7,0.2,-8],11)
        try shot("Life-Ring",[90.5,0.58,-134.5],[88.95,0.12,-137.1],40)
        try shot("Life-Ring-West",[-5.5,0.53,-134.1],[-6.45,0.12,-137.1],40)
        try shot("Life-Ring-Far",[111,1.4,-125],[88.95,0.12,-137.1],11)
        try shot("Life-Ring-West-Far",[-27,1.4,-123],[-6.45,0.12,-137.1],11)
        try shot("Beach-Loungers",[-3.1,1.08,-136.95],[-6,0.59,-133.2],40)
        try shot("Beach-Loungers-Far",[18,2.1,-142],[-6,0.32,-133.2],12)
        try shot("Beach-East",[136.9,1.35,-8.9],[133.2,0.57,-6],45)
        try shot("Beach-East-Far",[143,2.8,18],[133.2,0.43,-6],12)
        func withoutAO(_ model: SCNGeometry) -> SCNGeometry {
            let plain = SCNGeometry(sources:model.sources.filter { $0.semantic != .color },
                                    elements:model.elements)
            plain.materials = model.materials
            return plain
        }
        var bins = [(SCNNode,SCNGeometry)]()
        var seats = [(SCNNode,SCNGeometry)]()
        v.scene.rootNode.enumerateChildNodes { node,_ in
            if node.name == "Street:bin" || node.name == "Street:pierBin" {
                bins.append((node,node.geometry!))
            }
            if node.name == "Street:pierBench" || node.name == "Street:transitBench" {
                seats.append((node,node.geometry!))
            }
        }
        // Anchor comparisons to the sites even when the bin model changes.
        let mercerBin = w.city.district.furnishings.first { $0.kind == .bin }!.center
        let pierSeats = w.furnishings.filter { $0.kind == .pierBench }
        for (i,(bin,far)) in bins.enumerated() {
            let p = bin.simdWorldPosition
            let center = Vec(p.x,p.z)
            let pier = pierSeats.contains { distance($0.center,center)<2 }
            let mercer = distance(mercerBin,center)<0.001
            let name = mercer ? "Bin-Mercer" : "Bin-\(i)"
            let eye = bin.simdConvertPosition([0.89,1.21,1.52],to:nil)
            let target = bin.simdConvertPosition([0,0.5,0],to:nil)
            try shot(name,eye,target,36)
            precondition(total(bin.geometry!)>total(far))
            try shot(name+"-LOD",eye,target,36,override:(bin,far))
            if mercer || pier {
                let above = bin.simdConvertPosition([-0.25,1.91,0.64],to:nil)
                try shot(name+"-Opening",above,bin.simdConvertPosition([0,0.82,0],to:nil),38)
            }
        }
        for (i,(seat,far)) in seats.enumerated() {
            let name = String(seat.name!.dropFirst(7))+"-\(i)"
            let target = seat.simdConvertPosition([0,seat.name == "Street:pierBench" ? 0.26 : 0.44,0],to:nil)
            let eye = seat.simdConvertPosition([-1.38,1.43,2.52],to:nil)
            try shot(name,eye,target,28)
            precondition(total(seat.geometry!)>total(far))
            try shot(name+"-LOD",eye,target,28,override:(seat,far))
        }
        let benchTarget = bench.simdConvertPosition([0,0.44,0],to:nil)
        let benchEye = bench.simdConvertPosition([-1.28,1.56,2.92],to:nil)
        let distantBench = bench.geometry!
        try shot("Bench",benchEye,benchTarget,28)
        precondition(total(bench.geometry!) == nearCount)
        try shot("Bench-LOD",benchEye,benchTarget,28,override:(bench,distantBench))
        let closeEye = bench.simdConvertPosition([-0.53,1.22,0.86],to:nil)
        let slats = bench.simdConvertPosition([0,0.48,0.01],to:nil)
        try shot("Bench-Slats",closeEye,slats,38)
        try shot("Bench-Slats-NoAO",closeEye,slats,38,override:(bench,withoutAO(bench.geometry!)))
        try shot("Mercer-Transit",[-2.15,1.85,-17],[-7.1,1.0,-11.85],52)
        try shot("Mercer-Distant",[0.5,2.4,14],[-6.4,1.15,-11.85],33)
        try shot("Mercer-Service",[-23,2.2,-0.05],[-24.7,1.15,-8.0],62)
        try shot("Mercer-Street-Props",[-1.05,3,1.1],[-13.0,2.4,-12.1],61)
        try shot("Avenue",[1.5,1.52,18.3],[6,1.04,22],48)
        try shot("Crossing",[1,2.1,5.7],[6,2.18,10],48)
        try shot("Avenue-Distant",[-3,2.4,-5.7],[5.9,1.2,21.5],36)
        try shot("Phone",[8.0,1.68,-19.8],[5.98,1.07,-20.9],54)
        try shot("News",[8.0,1.35,27.9],[5.99,0.78,27.1],44)
        try shot("Meter",[23.2,1.55,7.44],[24,0.94,5.92],49)
        try shot("Hydrant",[11,1.05,44.1],[12.10,0.65,42.02],44)
        let home = w.city.interiors.first { $0.lot.placementID == "r3c2.house-0-2" }!
        for item in home.fixtures where item.kind == .sofa || item.kind == .cabinet {
            let eye = vec(home.world([0,item.center.y+1.6]),1.55)
            let target = vec(home.world(item.center),item.height/2+0.12)
            try shot(item.kind.rawValue,SIMD3<Float>(eye),SIMD3<Float>(target),57)
        }
        let suites: [(GroundFloor.Fixture,GroundFloor.Fixture,String)] = [
            (.sofa,.armchair,"Velvet"),(.clubSofa,.clubChair,"Club"),(.loungeSofa,.loungeChair,"Lounge")]
        func reviewSeating(_ room: GroundFloor, _ sofa: GroundFloor.Fixture,
                           _ chair: GroundFloor.Fixture, _ style: String) throws {
            let item = room.fixtures.first { $0.kind == sofa }!
            let side: Float = item.center.x < 0 ? 1 : -1
            let eye = SIMD3<Float>(vec(room.world(item.center+Vec(side*4.05,2.15)),1.57))
            let at = SIMD3<Float>(vec(room.world(item.center+Vec(side*0.8,-0.54)),0.64))
            let root = v.scene.rootNode.childNode(withName:"Interior:"+room.lot.placementID,recursively:true)!
            let table = room.fixtures.first { [.table,.tulipTable,.ovalTable,.sledTable].contains($0.kind) }!
            let group = [sofa,chair,table.kind].map { kind in
                root.childNodes.first { $0.name == "Fixture:"+kind.rawValue }!
            }
            let models = group.map { $0.geometry! }
            let reach: Float = table.kind == .table ? 2.2 : 1.7
            let close = SIMD3<Float>(vec(room.world(table.center+Vec(side*reach,1.03)),1.18))
            let top = SIMD3<Float>(vec(room.world(table.center),0.44))
            try shot("Table-"+style,close,top,37)
            if table.kind == .tulipTable {
                let node = group[2], model = models[2]
                try shot("Table-"+style+"-NoAO",close,top,37,override:(node,withoutAO(model)))
                // The seat-level shot exposes downward-facing brass and the foot.
                let low = SIMD3<Float>(vec(room.world(table.center+Vec(side*1.25,0.65)),0.34))
                let foot = SIMD3<Float>(vec(room.world(table.center),0.35))
                try shot("Pedestal-"+style,low,foot,35)
                try shot("Pedestal-"+style+"-NoAO",low,foot,35,override:(node,withoutAO(model)))
            }
            try shot("Seating-"+style,eye,at,43)
            for (node,model) in zip(group,models) { node.geometry = model.levelsOfDetail!.first!.geometry! }
            defer { for (node,model) in zip(group,models) { node.geometry = model } }
            try shot("Table-"+style+"-LOD",close,top,37)
            try shot("Seating-"+style+"-LOD",eye,at,43)
        }
        for (sofa,chair,style) in suites {
            let places = w.city.interiors.filter { room in
                room.fixtures.contains { $0.kind == chair } && !room.fixtures.contains { $0.kind == .table }
            }
            let home = places.first { $0.lot.business == nil }!
            let other = places.first { $0.lot.business != nil } ?? places.last!
            precondition(other.lot.placementID != home.lot.placementID)
            try reviewSeating(home,sofa,chair,style)
            try reviewSeating(other,sofa,chair,style+"-Second")
        }
        let wide = w.city.interiors.first { $0.fixtures.contains { $0.kind == .table } }!
        let original = suites.first { suite in wide.fixtures.contains { $0.kind == suite.1 } }!
        try reviewSeating(wide,original.0,original.1,"Shelf")
        // Review the distant silhouette at the same angle without a wall obscuring it.
        let hotel = w.city.interiors.first { $0.lot.business?.sign == .palmCourt }!
        let office = w.city.interiors.first { $0.lot.business?.sign?.use == .agency }!
        let views: [(GroundFloor, GroundFloor.Fixture, String)] = [
            (home,.sofa,"Apartment-Sofa"),(hotel,.sofa,"Lobby-Sofa"),
            (home,.cabinet,"Apartment-Bookcase"),(office,.cabinet,"Office-Bookcase")]
        for (room,kind,name) in views {
            let item = room.fixtures.first { $0.kind == kind }!
            let interior = v.scene.rootNode.childNode(withName:"Interior:"+room.lot.placementID,recursively:true)!
            let node = interior.childNodes.first { $0.name == "Fixture:"+kind.rawValue }!
            let model = node.geometry!
            let far = model.levelsOfDetail!.first!.geometry!
            let side: Float = item.center.x < 0 ? 1 : -1
            let offset = kind == .cabinet ? Vec(side*3.25,0.65) : Vec(side*2.85,1.3)
            let eye = SIMD3<Float>(vec(room.world(item.center+offset),kind == .cabinet ? 1.94 : 1.35))
            let target = SIMD3<Float>(vec(room.world(item.center),kind == .cabinet ? 1.29 : 0.66))
            try shot(name,eye,target,48)
            if room.lot.placementID == home.lot.placementID {
                // Hold material and camera fixed to isolate vertex visibility.
                node.geometry = withoutAO(model)
                try shot(name+"-NoAO",eye,target,48)
                node.geometry = model
            }
            if kind == .cabinet {
                let shelf = item.center+Vec(0,side*1.24)
                let close = vec(room.world(shelf+Vec(side*1.22,-side*0.08)),1.28)
                let spines = vec(room.world(shelf),1.14)
                try shot(name+"-Titles",SIMD3<Float>(close),SIMD3<Float>(spines),40)
            }
            node.geometry = far
            defer { node.geometry = model }
            try shot(name+"-LOD",eye,target,48)
        }
        for room in w.city.interiors {
            guard let name = room.lot.business?.sign?.rawValue ?? (room.bank ? "bank" : nil) else { continue }
            let eye = vec(room.world([0,room.half.y-0.8]),1.62)
            let at = vec(room.world([0,0]),1.05)
            try shot(name,SIMD3<Float>(eye),SIMD3<Float>(at),66)
        }
        print("PASS: rendered \(w.furnishings.count) street placements across \(expected.count) kinds")
    }
}
