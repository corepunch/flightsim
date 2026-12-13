import Foundation
import SceneKit
import ImageIO
import simd

/// One rectified image covers one face of a podium. Sides run +Z,+X,-Z,-X.
/// The same top-left normalized photo coordinates drive the mesh and the UVs.
struct PhotoFacade {
    enum Span: String, Decodable { case upper, ground, full }
    struct Detail: Decodable {
        let rect: [Float]  // left, top, right, bottom
        let depth: Float   // metres, negative for inset glazing
        let sill: Float?   // optional outward projection in metres
        var door: Bool? = nil
        var projection: Float {
            if let sill, sill > 0 { return sill }
            return WindowBay.projection
        }
        var isWindow: Bool { depth < 0 && door != true }
        var valid: Bool {
            rect.count == 4 && rect.allSatisfy { (0...1).contains($0) } &&
            rect[0] < rect[2] && rect[1] < rect[3] && abs(depth) <= 1 && depth != 0 &&
            (0...0.5).contains(sill ?? 0)
        }
    }
    struct Metalwork: Decodable {
        let landings: [[Float]] // left, y, right in normalized photo space
        let flights: [[Float]]  // x1, y1, x2, y2 in normalized photo space
        let projection: Float
        var valid: Bool {
            let inImage = { (v: Float) in (0...1).contains(v) }
            return (0.25...1.5).contains(projection) && landings.count <= 8 && flights.count <= 8 &&
                landings.allSatisfy { $0.count == 3 && $0.allSatisfy(inImage) && $0[0] < $0[2] } &&
                flights.allSatisfy { $0.count == 4 && $0.allSatisfy(inImage) && abs($0[0]-$0[2]) > 0.02 }
        }
    }
    /// One profile per lot: every side must share the same miter and base.
    /// A course replaces a strip of the photo wall; there is no wall behind it.
    struct UpperProfile: Decodable {
        struct Course: Decodable {
            let top, bottom, projection: Float
        }
        let overhang: Float
        let returnV: [Float]  // plain material strip for horizontal faces
        let courses: [Course]

        func fits(_ faces: [PhotoFacade], height: Float) -> Bool {
            guard faces.count == 4, faces.allSatisfy({ $0.entry.span == .upper && $0.entry.metalwork == nil }),
                  (0...0.8).contains(overhang), height > 0, courses.count <= 16,
                  returnV.count == 2, 0 <= returnV[0], returnV[0] < returnV[1], returnV[1] <= 1
            else { return false }
            var last: Float = 0
            for course in courses {
                guard last <= course.top, course.top < course.bottom, course.bottom <= 1,
                      course.projection > 0, course.projection <= 0.6 else { return false }
                for face in faces {
                    for d in face.entry.details {
                        let end = d.rect[3] + ((d.sill ?? 0) > 0 ? 0.065/height : 0)
                        if d.rect[1] < course.bottom && end > course.top { return false }
                    }
                }
                last = course.bottom
            }
            return true
        }
    }

    static func profile(for faces: [PhotoFacade], height: Float) -> UpperProfile? {
        let profiles = faces.compactMap { $0.entry.upperProfile }
        guard let profile = profiles.first else { return nil }
        guard profiles.count == 1, profile.fits(faces,height:height) else {
            NSLog("Incomplete or conflicting upper profile; using plain walls")
            return nil
        }
        return profile
    }

    struct Entry: Decodable {
        let file: String
        let placementID: String
        let side: Int
        let span: Span
        let details: [Detail]
        let metalwork: Metalwork?
        let upperProfile: UpperProfile?
        var validDetails: Bool {
            guard details.allSatisfy(\.valid) else { return false }
            for (i,panel) in details.enumerated() {
                let r = panel.rect
                for other in details.dropFirst(i+1) {
                    let s = other.rect
                    if r[0] < s[2] && s[0] < r[2] && r[1] < s[3] && s[1] < r[3] { return false }
                }
            }
            return true
        }
    }
    let entry: Entry
    let material: SCNMaterial
    var upper: Bool { entry.span != .ground }
    var ground: Bool { entry.span != .upper }

    static func matching(_ catalog: [PhotoFacade], lot: Lot, podium: Float, low: Float) -> [PhotoFacade] {
        var occupied = Set<Int>()
        return catalog.filter { photo in
            let e = photo.entry
            guard e.placementID == lot.placementID,
                  e.span != .upper || podium > low else { return false }
            guard occupied.insert(e.side).inserted else {
                NSLog("Duplicate photo on side %d: %@",e.side,e.file)
                return false
            }
            return true
        }
    }

    static func load(placements: [Lot]) -> [PhotoFacade] {
        let relative = "Games/HarborDistrict/Data/Facades"
        let roots = [Bundle.main.resourceURL, URL(fileURLWithPath:FileManager.default.currentDirectoryPath)]
        guard let folder = roots.compactMap({ $0?.appendingPathComponent(relative) }).first(where: {
            FileManager.default.fileExists(atPath:$0.appendingPathComponent("facades.json").path)
        }) else { return [] }
        var cache: [String:SCNMaterial] = [:]
        do {
            let data = try Data(contentsOf:folder.appendingPathComponent("facades.json"))
            let entries = try JSONDecoder().decode([Entry].self,from:data)
            let known = Set(placements.map(\.placementID))
            guard entries.allSatisfy({ known.contains($0.placementID) }) else {
                throw FacadeError.unknownPlacement
            }
            return entries.compactMap { e in
                guard !e.placementID.isEmpty, (0..<4).contains(e.side), !e.file.contains("/"), e.validDetails, e.metalwork?.valid != false
                else { NSLog("Invalid facade: %@",e.file); return nil }
                if let existing = cache[e.file] { return PhotoFacade(entry:e,material:existing) }
                let url = folder.appendingPathComponent(e.file)
                guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
                      let image = CGImageSourceCreateImageAtIndex(src,0,nil)
                else { NSLog("Missing facade: %@",e.file); return nil }
                let m = SCNMaterial()
                m.name = e.file
                m.lightingModel = .lambert
                m.locksAmbientWithDiffuse = true
                m.diffuse.contents = image
                m.diffuse.mipFilter = .linear
                m.diffuse.maxAnisotropy = 4
                cache[e.file] = m
                return PhotoFacade(entry:e,material:m)
            }
        } catch { NSLog("Facade manifest: %@",String(describing:error)); return [] }
    }
    enum FacadeError: Error { case unknownPlacement }

    func mount(lot: Lot, low: Float, podium: Float, profile: UpperProfile?,
               ambientVisibility: HarborVertexAO.WallField, shared: SCNNode, near: SCNNode, far: SCNNode,
               shell: inout WindowShell) {
        let size = lot.size
        let even = entry.side % 2 == 0
        let width = even ? size.x : size.y
        let height = upper ? podium : low
        let bottom: Float = ground ? 0.105 : low
        let yaw = Float(entry.side)*Float.pi/2
        let d = (even ? size.y : size.x)/2
        let outward = SIMD3<Float>(sin(yaw),0,cos(yaw))
        let normal = Vec(outward.x,outward.z)
        let extra = profile?.overhang ?? 0
        let sky = HarborVertexAO.wallSamples(field:ambientVisibility,center:lot.center+normal*(d+extra),
                                            normal:normal,width:width+2*extra,bottom:bottom,top:height)
        if let metalwork = entry.metalwork {
            let frame = Self.steelwork(metalwork,width:width,top:height,height:height-bottom)
            frame.simdPosition = outward*d
            frame.simdEulerAngles.y = yaw
            shared.addChildNode(frame)
        }
        shell.measured(entry.details,side:entry.side,width:width+2*extra,offset:d+extra,
                       bottom:bottom,top:height,sky:sky)
        for (parent,detailed) in [(near,true),(far,false)] {
            var mesh = PhotoMesh(width:width,top:height,height:height-bottom,profile:profile,samplingStep:detailed ? 2.5 : 4.5)
            mesh.build(entry.details,detailed:detailed)
            let visibility = zip(mesh.points,mesh.visibility).map { point, local in
                local * sky(Float(point.x),Float(point.y))
            }
            let elements = [SCNGeometryElement(indices:mesh.indices,primitiveType:.triangles)]
            let g = SCNGeometry(sources:[SCNGeometrySource(vertices:mesh.points),
                                         HarborVertexAO.source(visibility),
                                         SCNGeometrySource(normals:mesh.normals),
                                         SCNGeometrySource(textureCoordinates:mesh.uv)],
                                elements:elements)
            g.firstMaterial = material
            let n = SCNNode(geometry:g)
            n.simdPosition = outward*d
            n.simdEulerAngles.y = yaw
            n.name = "Photo:" + entry.file
            parent.addChildNode(n)
        }
    }

    private static func steelwork(_ layout: Metalwork, width: Float, top: Float, height: Float) -> SCNNode {
        let group = SCNNode()
        let iron = ArchitecturePhotos.steel
        let deck = ArchitecturePhotos.steel
        let z = layout.projection
        func hall(_ px: Float,_ py: Float,_ depth: Float) -> SIMD3<Float> {
            [(px-0.5)*width,top-py*height,depth]
        }
        func piece(_ at: SIMD3<Float>,_ size: SIMD3<Float>,_ material: SCNMaterial,_ roll: Float = 0) {
            let geometry = SCNBox(width:CGFloat(size.x),height:CGFloat(size.y),length:CGFloat(size.z),chamferRadius:0)
            geometry.firstMaterial = material
            let part = SCNNode(geometry:geometry)
            part.simdPosition = at; part.simdEulerAngles.z = roll
            group.addChildNode(part)
        }
        func beam(_ a: SIMD3<Float>,_ b: SIMD3<Float>,_ thickness: Float) {
            let v = b-a
            let span = simd_length(v)
            guard span > 0.001 else { return }
            piece((a+b)*0.5,[span,thickness,thickness],iron,atan2(v.y,v.x))
        }
        let railing: Float = 0.66
        for line in layout.landings {
            let a = hall(line[0],line[1],z), b = hall(line[2],line[1],z)
            let span = b.x-a.x
            piece([(a.x+b.x)*0.5,a.y-0.042,z*0.52],[span,0.085,z*0.96],deck)
            beam(a+[0,railing,0],b+[0,railing,0],0.045)
            for i in 0...max(2,Int(round(span/0.55))) {
                let t = Float(i)/Float(max(2,Int(round(span/0.55))))
                piece([a.x+t*span,a.y+railing/2,z],[0.033,railing,0.033],iron)
            }
        }
        for f in layout.flights {
            let a = hall(f[0],f[1],z), b = hall(f[2],f[3],z), v = b-a
            let steps = max(4,min(18,Int(round(abs(v.y)/0.17))))
            beam(a,b,0.072)
            beam(a+[0,railing,0],b+[0,railing,0],0.045)
            for i in 0...steps {
                let step = a + v*(Float(i)/Float(steps))
                piece([step.x,step.y-0.024,z*0.57],[abs(v.x)/Float(steps)*1.03,0.049,z*0.75],deck)
                if i%4 == 0 || i==steps {
                    piece(step+[0,railing/2,0],[0.033,railing,0.033],iron)
                }
            }
        }
        let baked = group.flattenedClone()
        baked.name = "Photo:steelwork"
        return baked
    }

}

private struct PhotoMesh {
    typealias V = SIMD3<Float>
    let width, top, height: Float
    let profile: PhotoFacade.UpperProfile?
    let samplingStep: Float
    var visibility = [Float]()
    var points = [SCNVector3](), normals = [SCNVector3]()
    var indices = [UInt32]()
    var uv = [CGPoint]()
    var rowShades = [HarborVertexAO.Sill]()
    private var span: Float { width+2*(profile?.overhang ?? 0) }

    // x and y are photo coordinates, z is in metres relative to the wall.
    // Only the perimeter sweeps gain width with depth; ordinary sashes do not.
    mutating func quad(_ a: V, _ b: V, _ c: V, _ d: V, perimeter: Bool = false,
                       recess: HarborVertexAO.Recess? = nil) {
        func p(_ v: V) -> V {
            let depth = (profile?.overhang ?? 0) + v.z
            let span = width + 2 * (perimeter ? depth : profile?.overhang ?? 0)
            return [(v.x-0.5)*span,top-v.y*height,depth]
        }
        let base = UInt32(points.count)
        let normal = simd_normalize(simd_cross(p(b)-p(a),p(d)-p(a)))
        for v in [a,b,c,d] {
            points.append(SCNVector3(p(v)))
            normals.append(SCNVector3(normal))
            var textureV = v.y
            var light: Float = 1
            if perimeter, let profile, abs(normal.y) > 0.9 {
                let fraction = (v.z-min(a.z,d.z))/abs(a.z-d.z)
                textureV = profile.returnV[0] + fraction*(profile.returnV[1]-profile.returnV[0])
                light = normal.y < 0 ? 0.52 + 0.29*fraction : 0.85 + 0.15*fraction
            } else if !perimeter {
                if let recess {
                    light *= recess.visibility([(v.x-0.5)*(width+2*(profile?.overhang ?? 0)),top-v.y*height,v.z],normal:normal)
                } else if normal.y < -0.9 {
                    light *= 0.79
                } else if v.z == 0 && normal.z > 0.9 {
                    for shade in rowShades where v.y*height >= -shade.bottom {
                        light *= shade.visibility(x:v.x*span,y:-v.y*height)
                    }
                }
                for band in profile?.courses ?? [] where v.y >= band.bottom {
                    let distance = (v.y-band.bottom)*height
                    light = min(light,0.65 + 0.35*min(1,distance/0.43))
                }
            }
            visibility.append(light)
            uv.append(CGPoint(x:CGFloat(v.x),y:CGFloat(textureV)))
        }
        indices += [base,base+1,base+2,base,base+2,base+3]
    }

    mutating func panel(_ l: Float,_ t: Float,_ r: Float,_ b: Float,_ z: Float) {
        guard r > l, b > t else { return }
        let a: V = [l,b,z], h: V = [r,b,z], c: V = [r,t,z], d: V = [l,t,z]
        let actualWidth = width+2*(profile?.overhang ?? 0)
        let recess = z < 0 ? HarborVertexAO.Recess(left:(l-0.5)*actualWidth,right:(r-0.5)*actualWidth,
                                                  bottom:top-b*height,top:top-t*height,depth:-z) : nil
        let columns = max(1,Int(ceil((r-l)*width/samplingStep)))
        let rows = max(1,Int(ceil((b-t)*height/samplingStep)))
        for j in 0..<rows {
            let y0 = b-(b-t)*Float(j)/Float(rows), y1 = j+1 == rows ? t : b-(b-t)*Float(j+1)/Float(rows)
            for i in 0..<columns {
                let x0 = l+(r-l)*Float(i)/Float(columns), x1 = i+1 == columns ? r : l+(r-l)*Float(i+1)/Float(columns)
                quad([x0,y0,z],[x1,y0,z],[x1,y1,z],[x0,y1,z],recess:recess)
            }
        }
        if z != 0 {
            // Continue just the edge texels around each return.
            let dz: V = [0,0,z]
            quad(h,a,a-dz,h-dz,recess:recess)
            quad(c,h,h-dz,c-dz,recess:recess)
            quad(d,c,c-dz,d-dz,recess:recess)
            quad(a,d,d-dz,a-dz,recess:recess)
        }
    }

    // Horizontal transitions also meet on the 45° corner bisector. Sampling
    // the same plain brick strip avoids stretching window pixels over soffits.
    mutating func transition(at y: Float, from: Float, to: Float) {
        guard from != to else { return }
        quad([0,y,to],[1,y,to],[1,y,from],[0,y,from],perimeter:true)
    }

    mutating func build(_ details: [PhotoFacade.Detail], detailed: Bool) {
        guard height > 0 else { return }
        var cuts = detailed ? details : details.filter { $0.depth < 0 }
        var shades = [HarborVertexAO.Sill]()
        for detail in details where detail.isWindow {
            let r = detail.rect
            let bottom = r[3]*height + WindowBay.thickness
            shades.append(.init(left:r[0]*span,right:r[2]*span,bottom:-bottom,projection:detail.projection))
        }
        cuts.sort { $0.rect[0] < $1.rect[0] }
        // Sweep strips around the openings; no wall quad behind the glass.
        let courses = profile?.courses ?? []
        var rows: [Float] = [0,1] + cuts.flatMap { [$0.rect[1],$0.rect[3]] }
        for shade in shades {
            rows += shade.rows.map { min(1,-$0/height) }
        }
        for band in courses {
            rows += [band.top,band.bottom,min(1,band.bottom+0.43/height)]
        }
        let edges = Set(rows).sorted()
        var depth: Float = 0
        for (t,b) in zip(edges,edges.dropFirst()) {
            let projection = courses.first { $0.top <= t && $0.bottom >= b }?.projection ?? 0
            transition(at:t,from:depth,to:projection)
            depth = projection
            if depth > 0 {
                quad([0,b,depth],[1,b,depth],[1,t,depth],[0,t,depth],perimeter:true)
                continue
            }
            // Only split the wall strips directly below a projecting sill.
            rowShades = shades.filter { $0.bottom >= -t*height && $0.bottom-$0.reach < -t*height }
            let columns = rowShades.flatMap { $0.columns }.map { $0/span }.sorted()
            var x: Float = 0
            for cut in cuts where cut.rect[1] <= t && cut.rect[3] >= b {
                for edge in columns where edge > x && edge < cut.rect[0] {
                    panel(x,t,edge,b,0)
                    x = edge
                }
                panel(x,t,cut.rect[0],b,0)
                x = cut.rect[2]
            }
            for edge in columns where edge > x && edge < 1 {
                panel(x,t,edge,b,0)
                x = edge
            }
            panel(x,t,1,b,0)
        }
        rowShades.removeAll()
        transition(at:1,from:depth,to:-(profile?.overhang ?? 0))
        // WindowShell owns every window. The photo only supplies masonry,
        // solid doors and projecting architectural details.
        for cut in cuts where !cut.isWindow {
            let r = cut.rect
            panel(r[0],r[1],r[2],r[3],cut.depth)
        }
    }
}
