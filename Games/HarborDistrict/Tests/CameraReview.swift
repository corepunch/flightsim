import Foundation
import SceneKit
import simd

@main struct ReviewCamera {
    static func main() throws {
        let w = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let v = CityRenderer(world:w)
        let scenery = v.worldScene.renderer!
        let root = v.scene.rootNode
        precondition(scenery.node.parent === root)
        let deck = scenery.node.childNode(withName:"HarborRoad:asphalt",recursively:true)!
        for link in w.roads.links where link.surface == .bridge {
            for i in stride(from:0,to:link.roadway.count-1,by:4) {
                let p = (link.roadway[i].center+link.roadway[i+1].center)/2
                let h = w.roads.surface(at:p)!.height
                let hit = deck.hitTestWithSegment(from:vec(p,h+0.2),to:vec(p,h-0.2)).first!
                precondition(abs(Float(hit.worldCoordinates.y)-h) < 0.01,"Bridge deck contact diverges")
            }
        }
        let streets = scenery.node.childNode(withName:"StreetBlock:district",recursively:true)!
        let spans = w.roads.links.filter { $0.surface != .bridge }.count
        for layer in ["repair","dust","drains","yellow-markings","white-markings"] {
            let g = streets.childNode(withName:"StreetBlock:"+layer,recursively:false)!.geometry!
            precondition(g.elements[0].primitiveCount >= 2*spans && !g.sources(for:.color).isEmpty)
            precondition(g.firstMaterial?.lightingModel == .lambert && !g.firstMaterial!.writesToDepthBuffer)
            if layer == "repair" {
                let vertices = g.sources(for:.vertex)[0]
                var covered = Set<String>()
                for i in stride(from:0,to:vertices.vectorCount,by:4) {
                    let at = vertices.dataOffset+i*vertices.dataStride
                    let p = vertices.data.withUnsafeBytes { bytes in
                        func point(_ offset: Int) -> Vec {
                            Vec(bytes.loadUnaligned(fromByteOffset:offset,as:Float.self),
                                bytes.loadUnaligned(fromByteOffset:offset+8,as:Float.self))
                        }
                        return (point(at)+point(at+3*vertices.dataStride))/2
                    }
                    for link in w.roads.links where link.surface != .bridge && link.projection(p) != nil {
                        covered.insert(link.id)
                    }
                }
                precondition(covered.count == spans,"Road repairs missing outside Mercer")
            }
        }
        precondition(scenery.node.childNode(withName:"Harbor Airstrip",recursively:true) != nil)
        let near = scenery.node.childNodes(passingTest:{ n,_ in n.name == "Facade:near" })
        precondition(!near.isEmpty && near.contains { !$0.isHidden })
        v.camera.simdPosition = [0,400,0]
        v.worldScene.update(forCamera:v.camera,viewport:.zero,time:0)
        precondition(near.allSatisfy(\.isHidden))
        v.worldScene.renderer = nil
        precondition(scenery.node.parent == nil && v.camera.parent === root)
        for name in ["Civilian trainer","Harbor:character","Vehicle:near"] {
            precondition(root.childNode(withName:name,recursively:true) != nil)
        }
        v.worldScene.renderer = scenery
        v.update(world:w,dt:0)
        precondition(v.scene.fogEndDistance >= 300)
        let haze = (v.scene.fogColor as! NSColor).usingColorSpace(.sRGB)!
        precondition(haze.redComponent < 0.6 && haze.greenComponent < 0.6 && haze.blueComponent < 0.68)
        precondition(near.contains { !$0.isHidden })
        print("PASS: swapping city scenery preserves actors and camera, and camera updates select facade LOD.")
        let dt: Float = 1/60
        let up = SIMD3<Float>(0,1,0)
        func check(_ world: World, _ label: String) {
            v.update(world:world,dt:dt)
            let m=v.camera.simdTransform
            let right=SIMD3(m.columns.0.x,m.columns.0.y,m.columns.0.z)
            let vertical=SIMD3(m.columns.1.x,m.columns.1.y,m.columns.1.z)
            precondition(abs(simd_dot(right,up))<0.0001 && simd_dot(vertical,up)>0.5,
                         "camera banked: \(label), right \(right), up \(vertical)")
        }

        let start = w.player.position
        let delta = Vec(0.39,0.22)
        _ = w.tick(Intent(lookDelta:delta),dt:dt)
        precondition(abs(w.cameraYaw-delta.x)<0.0001 && abs(w.cameraPitch-delta.y)<0.0001)
        precondition(w.player.position == start)
        let slow = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        _ = slow.tick(Intent(lookDelta:delta),dt:1/30)
        precondition(abs(w.cameraYaw-slow.cameraYaw)<0.0001 && abs(w.cameraPitch-slow.cameraPitch)<0.0001)
        _ = w.tick(Intent(),dt:dt)
        precondition(abs(w.cameraYaw-delta.x)<0.0001 && abs(w.cameraPitch-delta.y)<0.0001)

        for position in [Vec(4,10),Vec(-2.2,-4.7),Vec(-7.3,-4.3)] {
            w.player.position = position
            for heading in stride(from:Float(-3.14),to:3.14,by:0.19) {
                w.cameraYaw = heading
                for pitch: Float in [-0.75,0,0.32] {
                    w.cameraPitch = pitch
                    check(w,"on foot near \(position)")
                }
            }
        }
        w.photoMode = true
        for heading in stride(from:Float(-3.14),to:3.14,by:0.22) {
            w.cameraYaw = heading
            w.cameraPitch = 0.75
            check(w,"photo")
        }
        w.photoMode = false
        w.player.position = Vec(3,5.5)
        _ = w.tick(Intent(interact:true),dt:dt)
        precondition(w.occupiedCar=="kuruma")
        for heading in stride(from:Float(-3.14),to:3.14,by:0.25) {
            w.cameraYaw = heading
            w.cameraPitch = -0.5
            check(w,"driving")
        }
        try checkRelocation(w.district)
        print("PASS: one-shot camera deltas are frame-rate independent; walking, driving and photo views retain a level horizon.")
    }

    // Every room starts with its back quad. Check the rendered partitions,
    // including the bounds of the rooms on irregular photographic elevations.
    private static func checkRooms(_ mesh: SCNGeometry, _ codes: [Int], _ lot: Lot) -> Int {
        typealias V = SIMD3<Float>
        let vertices = mesh.sources(for:.vertex)[0]
        var bounds = [(V,V)]()
        var footprints = [[Vec]](), axes = [[Vec]]()
        let arc = lot.arc
        var aligned = 0
        var corners = 0
        vertices.data.withUnsafeBytes { bytes in
            func point(_ i: Int) -> V {
                let base = vertices.dataOffset + vertices.dataStride*i
                return V(bytes.loadUnaligned(fromByteOffset:base,as:Float.self),
                         bytes.loadUnaligned(fromByteOffset:base+4,as:Float.self),
                         bytes.loadUnaligned(fromByteOffset:base+8,as:Float.self))
            }
            var corner = false
            for (j,code) in codes.enumerated() {
                let a = point(j*4), b = point(j*4+1), c = point(j*4+2)
                let d = point(j*4+3)
                let low = simd_min(simd_min(a,c),simd_min(b,d)), high = simd_max(simd_max(a,c),simd_max(b,d))
                let n = abs(simd_normalize(simd_cross(b-a,c-a)))
                if arc == nil {
                    precondition(simd_reduce_max(n) > 0.99999,"Diagonal room wall in \(lot.placementID)")
                } else {
                    precondition(n.y < 0.0001 || n.y > 0.99999,"Tilted room surface")
                }
                if code == 0 {
                    if arc != nil {
                        // Code 2 is the floor. A curved frontage splits it
                        // into strips, while the rear remains a single plane.
                        let end = codes[(j+1)...].firstIndex(of:0) ?? codes.count
                        let floor = ((j+1)..<end).filter { codes[$0] == 2 }
                        if floor.count >= 2 && !codes[j..<end].contains(5) {
                            let left = point(floor.first!*4), right = point(floor.last!*4+1)
                            let chord = simd_normalize(right-left)
                            precondition(simd_dot(chord,simd_normalize(b-a)) > 0.9999,
                                         "Room back must face its curved frontage")
                            aligned += 1
                        }
                        precondition(simd_dot(simd_cross(b-a,c-a),point(j*4+5)-a) > 0,
                                     "Room depth inverted in \(lot.placementID)")
                    }
                    bounds.append((low,high))
                    footprints.append([])
                    axes.append([])
                    corner = false
                }
                if code == 5 && !corner { corners += 1; corner = true }
                let index = bounds.count-1
                bounds[index] = (simd_min(bounds[index].0,low),simd_max(bounds[index].1,high))
                if arc != nil {
                    footprints[index] += [a,b,c,d].map { Vec($0.x,$0.z) }
                    if n.y < 0.0001 { axes[index].append(normalize(Vec(b.z-a.z,a.x-b.x))) }
                }
            }
        }
        for (i,(a,b)) in bounds.enumerated() {
            for (j,(l,h)) in bounds.prefix(i).enumerated() {
                let overlap = simd_min(h,b)-simd_max(l,a)
                if simd_reduce_min(overlap) <= 0.001 { continue }
                // Rotated rooms can share an axis-aligned bounding box. Their
                // interiors must still be separated by a partition plane.
                let separate = (axes[i]+axes[j]).contains { normal in
                    let u = footprints[i].map { dot($0,normal) }
                    let v = footprints[j].map { dot($0,normal) }
                    return u.max()! <= v.min()!+0.001 || v.max()! <= u.min()!+0.001
                }
                precondition(separate,"Overlapping rooms in \(lot.placementID) \(i) \(j) \(a) \(b) \(l) \(h)")
            }
        }
        if arc != nil { precondition(aligned > 0,"Missing rotated rooms in \(lot.placementID)") }
        return corners
    }

    private static func checkFacades(_ layout: CityLayout, _ scenery: CityScenery, _ camera: SCNNode,
                                     _ controls: [ObjectIdentifier:SCNGeometry]) {
        let tiles = ArchitecturePhotos.masonry + ArchitecturePhotos.roofs + ArchitecturePhotos.cornice
            + [ArchitecturePhotos.steel,ArchitecturePhotos.sill,ArchitecturePhotos.sash(.office)]
        func checkTile(_ material: SCNMaterial, pixels: Int = 256, metresPerUV: CGFloat = 1) {
            let image = material.diffuse.contents as! CGImage
            let matrix = material.diffuse.contentsTransform
            precondition(image.width == pixels && image.height == pixels)
            precondition(abs(matrix.m11*CGFloat(image.width)-128*metresPerUV) < 0.0001)
            precondition(abs(matrix.m22*CGFloat(image.height)-128*metresPerUV) < 0.0001)
        }
        for material in tiles { checkTile(material) }
        checkTile(StreetBlockRenderer.cityAsphalt(extent:120),metresPerUV:240)
        checkTile(StreetBlockRenderer.concrete)
        checkTile(StreetBlockRenderer.curb,pixels:128)
        for pixels in [512,1024] {
            let tile = SCNMaterial()
            tile.diffuse.contents = ArchitecturePhotos.require("Games/HarborDistrict/Data/Coast/sand.jpg",tilePixels:pixels)
            SurfaceTile.apply(to:tile)
            checkTile(tile,pixels:pixels)
        }
        let entrance = scenery.node.childNode(withName:"Facade:entrance",recursively:true)!
        let brick = entrance.geometry!.materials.first(where:SurfaceTile.isTiled)!.diffuse.contentsTransform
        precondition(abs(brick.m11*144-128) < 0.0001 && abs(brick.m22*376-128) < 0.0001)
        precondition(!SurfaceTile.isTiled(ArchitecturePhotos.glazing) && !SurfaceTile.isTiled(ArchitecturePhotos.storefrontDetail))
        precondition(ArchitecturePhotos.sill.name?.hasSuffix("/plastered_wall_02.jpg") == true
                     && ArchitecturePhotos.sill.shaderModifiers?[.surface] == nil,
                     "Sills should use the fine plaster finish without a brightness boost")
        let ledge = HarborAOBox(low:[-2,0,-0.05],high:[2,0.16,0.12])
        func under(_ distance: Float, _ solids: [HarborAOBox]) -> Float {
            solids.withUnsafeBufferPointer {
                HarborContactVisibility([0,-distance,0],[0,0,1],$0.baseAddress,Int32($0.count))
            }
        }
        let underLip = under(0.01,[ledge])
        precondition(underLip < 0.75 && under(0.4,[ledge]) > underLip && under(1,[ledge]) == 1)
        precondition(underLip == under(0.01,[ledge,ledge]))
        print("PASS: 128 texels per metre across tile sizes, ambient visibility under projecting trim \(underLip).")
        let sill = HarborVertexAO.Sill(left:-1,right:1,bottom:3,projection:0.15)
        let contact = sill.visibility(x:0,y:3), below = sill.visibility(x:0,y:2.92)
        precondition(contact < below && below < 1 && sill.visibility(x:0,y:2.7) == 1)
        precondition(sill.visibility(x:1,y:3) == 1)
        precondition(HarborVertexAO.Sill.underside(depth:0,projection:0.15) <
                     HarborVertexAO.Sill.underside(depth:0.15,projection:0.15))
        let edge = SIMD3<Float>(1,2,0.15)
        let front = SillMapping.uv(edge,normal:[0,0,1],front:0.15)
        for normal: SIMD3<Float> in [[0,1,0],[0,-1,0],[1,0,0],[-1,0,0]] {
            precondition(SillMapping.uv(edge,normal:normal,front:0.15) == front)
            let back = SillMapping.uv([1,2,0],normal:normal,front:0.15)
            precondition(abs(hypot(back.x-front.x,back.y-front.y)-0.15)<0.00001)
        }
        let groups = scenery.node.childNodes(passingTest:{ node,_ in
            ["Facade:shared","Facade:near","Facade:far"].contains(node.name ?? "")
        })
        var kinds = Set<LotKind>()
        var closeCount = 0, farCount = 0
        var panes = 0, boxes = 0, closed = 0, drapes = 0, blinds = 0
        var corners = 0
        // Each quad has four vertices. Read the actual packed material codes
        // so the check includes both measured windows and regular bays.
        func codes(_ mesh: SCNGeometry, component: Int) -> [Int] {
            let uv = mesh.sources(for:.texcoord)[0]
            precondition(uv.bytesPerComponent == 4 && uv.vectorCount % 4 == 0)
            return uv.data.withUnsafeBytes { bytes in
                stride(from:0,to:uv.vectorCount,by:4).map { vertex in
                    let offset = uv.dataOffset+vertex*uv.dataStride+component*uv.bytesPerComponent
                    return Int(bytes.loadUnaligned(fromByteOffset:offset,as:Float.self))
                }
            }
        }
        for lot in layout.lots {
            let origin = SIMD3<Float>(lot.center.x,0,lot.center.y)
            func group(_ name: String) -> SCNNode {
                groups.first { $0.simdPosition == origin && $0.name == name }!
            }
            let near = group("Facade:near"), far = group("Facade:far"), shared = group("Facade:shared")
            if let room = GroundFloor(lot) {
                let interior = shared.childNode(withName:"Interior:"+lot.placementID,recursively:false)!
                if let sign = lot.business?.sign {
                    let board = interior.childNode(withName:"Sign:"+sign.rawValue,recursively:false)!
                    let panel = board.geometry!.firstMaterial!
                    precondition(board.simdPosition.z > room.half.y && panel.name == "Waterfront:"+sign.rawValue)
                    let image = panel.diffuse.contents as! CGImage
                    precondition(image.width > 5*image.height && image.width < 7*image.height)
                }
                let mesh = interior.geometry!
                let points = mesh.sources(for:.vertex)[0], normals = mesh.sources(for:.normal)[0]
                let light = mesh.sources(for:.color)[0]
                var minimum: Float = 1, maximum: Float = 0
                func sample(_ src: SCNGeometrySource,_ i: Int,_ component: Int) -> Float {
                    let offset = src.dataOffset + src.dataStride*i + src.bytesPerComponent*component
                    return src.data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:offset,as:Float.self) }
                }
                for i in 0..<points.vectorCount {
                    let x = sample(points,i,0), z = sample(points,i,2)
                    if abs(x) > room.half.x-0.001 {
                        precondition(abs(sample(normals,i,0)) < 0.9,"Interior face on exterior side wall")
                    }
                    if z < -room.half.y+0.001 {
                        precondition(sample(normals,i,2) > -0.9,"Interior face on exterior rear wall")
                    }
                    if abs(sample(points,i,1)-0.115) < 0.001 && sample(normals,i,1) > 0.9 {
                        minimum = min(minimum,sample(light,i,0))
                        maximum = max(maximum,sample(light,i,0))
                    }
                }
                precondition(minimum < 0.7 && maximum > 0.96,"Missing generated interior AO at \(lot.placementID)")
            }
            func original(_ node:SCNNode) -> SCNGeometry? { controls[ObjectIdentifier(node)] ?? node.geometry }
            func sharedMesh(_ name: String) -> SCNGeometry {
                guard let node = shared.childNode(withName:name,recursively:false),let mesh = original(node),
                      mesh.elements.first?.primitiveCount ?? 0 > 0 else {
                    preconditionFailure("Missing \(name) on \(lot.placementID)")
                }
                return mesh
            }
            let glass = sharedMesh("Facade:glass"), rooms = sharedMesh("Facade:rooms")
            precondition(glass.firstMaterial === WindowGlass.material)
            precondition(rooms.sources(for:.color)[0].vectorCount == rooms.sources(for:.vertex)[0].vectorCount)
            panes += glass.elements[0].primitiveCount/2
            let roomCodes = codes(rooms,component:1)
            let paired = checkRooms(rooms,roomCodes,lot)
            corners += paired
            if lot.placementID == "r0c0.street-office" { precondition(paired == 16) }
            if lot.placementID == "r1c1.corner" { precondition(paired >= 8) }
            let backs = roomCodes.filter { $0 == 0 }.count
            precondition(backs > 0,lot.placementID)
            boxes += backs
            if let node = shared.childNode(withName:"Facade:coverings",recursively:false), let mesh = original(node) {
                precondition(mesh.sources(for:.color)[0].vectorCount == mesh.sources(for:.vertex)[0].vectorCount)
                for code in codes(mesh,component:0) {
                    switch code {
                    case 0...2: closed += 1
                    case 4: drapes += 1
                    case 5: blinds += 1
                    default: preconditionFailure("Invalid window treatment")
                    }
                }
            }
            if lot.placementID == "r1c1.south-shop" {
                let coverings = sharedMesh("Facade:coverings")
                precondition(codes(coverings,component:0).contains(5),"Missing raised blinds on Cooper Brick")
            }
            for (range,close) in [(50,false),(40,false),(37,true),(45,true),(47,false)] {
                camera.simdPosition = origin + [0,min(9,lot.height*0.5),Float(range)]
                scenery.update(forCamera:camera,viewport:.zero,time:0)
                precondition(near.isHidden != close && far.isHidden == close && !shared.isHidden,lot.placementID)
            }
            if lot.business?.cinema == true {
                let signs = shared.childNodes.filter { $0.name == "Facade:signs" }
                precondition(signs.count == lot.business?.signSides.count)
                for sign in signs {
                    let letters = sign.childNodes(passingTest:{ n,_ in n.geometry is SCNText })
                    precondition(!letters.isEmpty && letters.allSatisfy { $0.simdWorldPosition.y > 2 })
                }
            }
            if lot.placementID == "r2c3.corner" {
                precondition(shared.childNode(withName:"Photo:steelwork",recursively:true) != nil)
                let photo = near.childNode(withName:"Photo:freight-brick-return.jpg",recursively:true)!
                precondition(photo.geometry?.materials.count == 1, "WindowShell owns the sills on photo walls too")
            }
            func openings(_ group: SCNNode) -> SCNGeometry? {
                group.childNode(withName:"Facade:openings",recursively:false)?.geometry
            }
            guard let detailed = openings(near) else { preconditionFailure("Missing openings at \(lot.placementID)") }
            guard let flat = openings(far) else { preconditionFailure("Missing far openings at \(lot.placementID)") }
            // The very same vertices and wall triangles define every cutout, including stepped floors.
            precondition(detailed.sources(for:.vertex).first === flat.sources(for:.vertex).first)
            precondition(detailed.elements[0] === flat.elements[0])
            precondition(detailed.sources(for:.color).first === flat.sources(for:.color).first)
            if lot.placementID == "r0c2.court-west" || lot.placementID == "r2c1.east-office" {
                let plan = BuildingPlan(lot,catalog:[])
                let row = plan.floors(side:2,span:lot.size,low:plan.groundTop,upper:plan.podium,
                                      ground:false,shop:false,includeUpper:true,sky:{ _,_ in 1 })[0]
                let wear = (detailed.materials[0].value(forKey:"wear") as! NSNumber).floatValue
                precondition(!row.windows.isEmpty)
                if lot.placementID == "r2c1.east-office" {
                    precondition(wear > 1 && row.skin > 0.30 && row.windows.allSatisfy { $0.half < 0.72 })
                } else {
                    precondition(wear < 1 && row.skin < 0.25 && row.windows.allSatisfy { $0.half > 0.8 })
                }
            }
            if lot.placementID == "r0c2.court-east" {
                // Compare the actual masonry on opposite sides of the same wing.
                let colors = detailed.sources(for:.color)[0], normals = detailed.sources(for:.normal)[0]
                var alley = [Float](), street = [Float]()
                let indices = detailed.elements[0].data
                for i in indices.withUnsafeBytes({ Array($0.bindMemory(to:UInt32.self)) }) {
                    let n = normals.dataOffset+Int(i)*normals.dataStride
                    let c = colors.dataOffset+Int(i)*colors.dataStride
                    let x = normals.data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:n,as:Float.self) }
                    let level = colors.data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:c,as:Float.self) }
                    if x < -0.9 { alley.append(level) }
                    if x > 0.9 { street.append(level) }
                }
                let dark = alley.reduce(0,+)/Float(alley.count), open = street.reduce(0,+)/Float(street.count)
                precondition(dark < 0.55*open,"Missing AO on the courtyard wall")
                print("Courtyard wall visibility \(dark), exposed wall \(open)")
            }
            for mesh in [detailed,flat] {
                precondition(mesh.sources(for:.color)[0].vectorCount == mesh.sources(for:.vertex)[0].vectorCount)
                precondition(mesh.materials[0] === ArchitecturePhotos.wall(for:lot))
                precondition(mesh.materials[1] === ArchitecturePhotos.sash(lot.kind))
                precondition(mesh.materials.count == 3 && mesh.materials[2] === ArchitecturePhotos.sill)
                precondition(mesh.elements[2].primitiveCount > 0)
            }
            // Both levels retain the sill top all the way to the recessed pane.
            let controlNear = original(near.childNode(withName:"Facade:openings",recursively:false)!)!
            let controlFar = original(far.childNode(withName:"Facade:openings",recursively:false)!)!
            precondition(controlNear.elements[2].primitiveCount * 2 == 5 * controlFar.elements[2].primitiveCount)
            if let arc = lot.arc {
                precondition(detailed !== controlNear && flat !== controlFar)
                // Check the actual panes, including the separately built walk-in front.
                // No pane may cross either line where the masonry changes direction.
                let panes = glass.sources(for:.vertex)[0]
                panes.data.withUnsafeBytes { bytes in
                    func local(_ i: Int) -> Vec {
                        let at = panes.dataOffset+i*panes.dataStride
                        return arc.local([bytes.loadUnaligned(fromByteOffset:at,as:Float.self),
                                          bytes.loadUnaligned(fromByteOffset:at+8,as:Float.self)])
                    }
                    for i in stride(from:0,to:panes.vectorCount,by:4) {
                        let a = local(i), b = local(i+1)
                        let across = abs(a.x-b.x) > abs(a.y-b.y) ? 0 : 1
                        guard a[1-across] > 0 else { continue }
                        let gap = max(min(a[across],b[across]),-max(a[across],b[across]))
                        precondition(gap >= 0.39,"Glass at corner of \(lot.placementID)")
                    }
                }
                for name in ["Facade:glass","Facade:rooms"] {
                    let node = shared.childNode(withName:name,recursively:false)!
                    let rendered = node.geometry!
                    if name == "Facade:glass" { precondition(rendered !== original(node)) }
                    let positions = rendered.sources(for:.vertex)[0]
                    var curved = 0
                    positions.data.withUnsafeBytes { bytes in
                        for k in 0..<positions.vectorCount {
                            let at = positions.dataOffset+k*positions.dataStride
                            let p = Vec(bytes.loadUnaligned(fromByteOffset:at,as:Float.self),
                                        bytes.loadUnaligned(fromByteOffset:at+8,as:Float.self))
                            let q = arc.local(p)
                            precondition(!arc.outside(q,margin:0.01))
                            if min(q.x,q.y) > 0.1 { curved += 1 }
                        }
                    }
                    precondition(curved > 20)
                }
            }
            let close = detailed.elements[1].primitiveCount + detailed.elements[2].primitiveCount
            let distant = flat.elements[1].primitiveCount + flat.elements[2].primitiveCount
            precondition(distant > 0 && distant < close,lot.placementID)
            closeCount += close
            farCount += distant
            kinds.insert(lot.kind)
        }
        precondition(kinds == Set(LotKind.allCases))
        print("Shared corner rooms \(corners)")
        precondition(closed > 0 && boxes+closed <= panes && blinds > 0 && drapes > 0 && drapes%2 == 0)
        print("PASS: \(boxes) room shells, \(closed) covered, \(drapes/2+blinds) partly open and \(panes-closed-drapes/2-blinds) clear windows.")
        print("PASS: \(layout.lots.count) buildings share rooms and \(panes) reflective panes across both LODs.")
        print("PASS: \(layout.lots.count) lots keep their walls through both LOD transitions. Window triangles \(closeCount) near, \(farCount) far.")
    }

    private static func checkRelocation(_ source: HarborDistrictDefinition) throws {
        let cases = ["r1c1.corner":"mercer-photo-0.jpg","r2c3.corner":"freight-fire-escape.jpg"]
        let placements = source.lots.map { lot in
            let item = lot.transform
            guard cases[item.placementID] != nil else { return item }
            return HarborPlacementTransform(placementID:item.placementID,definitionID:item.definitionID,
                                            x:item.x+0.5,z:item.z+0.3,yaw:lot.southPorch == nil ? -.pi/2 : .pi/2,seed:item.seed)
        }
        let district = try source.replacingPlacements(placements)
        let layout = CityLayout(district:district)
        var controls = [ObjectIdentifier:SCNGeometry]()
        let scenery = CityScenery(layout) { node in controls[ObjectIdentifier(node)] = node.geometry }
        let camera = SCNNode()
        checkFacades(layout,scenery,camera,controls)
        for (id,file) in cases {
            let lot = layout.lots.first { $0.placementID == id }!
            let photos = scenery.node.childNodes(passingTest:{ n,_ in n.name == "Photo:" + file })
            precondition(photos.count == 2,"Both detail levels need the relocated photo")
            for range: Float in [6,80,6] {
                camera.simdPosition = [lot.center.x,4,lot.center.y+range]
                scenery.update(forCamera:camera,viewport:.zero,time:0)
                for photo in photos {
                    let facade = photo.parent!
                    precondition(facade.simdPosition == SIMD3<Float>(lot.center.x,0,lot.center.y))
                    let front = facade.simdConvertVector([0,0,1],to:nil)
                    let expected: Float = lot.southPorch == nil ? -1 : 1
                    precondition(simd_distance(front,[expected,0,0]) < 0.0001)
                    precondition(facade.isHidden == ((facade.name == "Facade:near") != (range < 38)))
                    if lot.southPorch != nil {
                        let door = facade.childNode(withName:"Facade:entrance",recursively:true)!
                        let expected = SIMD3<Float>(lot.center.x+lot.size.y/2,0,lot.center.y)
                        precondition(simd_distance(door.simdWorldPosition,expected) < 0.0001)
                    }
                }
            }
        }
        print("PASS: Mercer and East Port photos follow their placements at both detail levels.")
    }
}
