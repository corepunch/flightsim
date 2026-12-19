import Foundation
import simd

/// Clip a local repair or dust patch to the actual road, including
/// the slope of each triangle. A stamp can cross a tile or a paint boundary.
struct RoadStamp {
    let slot: Int
    let center, u, v, low, high: Vec

    init(_ reader: inout MeshReader) throws {
        slot = try reader.byte()
        center = try reader.position()
        u = try reader.position()
        v = try reader.position()
        guard (46...47).contains(slot), dot(u,u)>0, dot(v,v)>0 else { throw CocoaError(.fileReadCorruptFile) }
        let radius = (simd_abs(u)/dot(u,u)+simd_abs(v)/dot(v,v))*0.5
        low = center-radius
        high = center+radius
    }

    func applies(to surface: Int) -> Bool { surface == 1 }

    private struct Corner {
        let p: SIMD3<Float>
        let uv: Vec
        let light: Float
    }

    func draw(_ t: CityTriangle,_ batch: CityBatch,light: (Vec) -> Float) {
        var ring = [t.a,t.b,t.c].map { p -> Corner in
            let d = p.xz-center
            return Corner(p:p,uv:Vec(dot(d,u),dot(d,v))+0.5,light:light(p.xz))
        }
        for axis in 0...1 {
            for edge: Float in [0,1] {
                var next = [Corner]()
                var a = ring.last!
                for b in ring {
                    let da = a.uv[axis]-edge, db = b.uv[axis]-edge
                    if da*db<0 {
                        let f = da/(da-db)
                        next.append(Corner(p:a.p+(b.p-a.p)*f,uv:a.uv+(b.uv-a.uv)*f,
                                           light:a.light+(b.light-a.light)*f))
                    }
                    if edge==0 ? db>=0 : db<=0 { next.append(b) }
                    a = b
                }
                guard next.count>=3 else { return }
                ring = next
            }
        }
        let lift = SIMD3<Float>(0,0.007+Float(slot-46)*0.002,0)
        let normal = simd_normalize(simd_cross(t.b-t.a,t.c-t.a))
        // Inverse UV axes recover the size before clipping. Adjacent tiles
        // must agree on the width of the seal around the same repair.
        let size = Vec(1/length(u),1/length(v))
        for i in 2..<ring.count {
            for corner in [ring[0],ring[i-1],ring[i]] {
                let ao = corner.light
                let color = slot == 46 ? SIMD4(ao,size.x,size.y,1) : SIMD4(ao,ao,ao,1)
                batch.vertex(corner.p+lift,normal,corner.uv,color)
            }
            batch.triangle(slot)
        }
    }
}

extension CityBatch {
    // Cross-section normal to the member. The same kit fits a single
    // pole, an offset head or several arms sharing one roadside base.
    func member(_ a: SIMD3<Float>,_ b: SIMD3<Float>,_ half: Float,_ slot: Int = 7,capped: Bool = false) {
        let up = SIMD3<Float>(0,1,0)
        guard distance(a,b)>0.01 else { return }
        let axis = normalize(b-a)
        let u = abs(axis.y)>0.99 ? SIMD3<Float>(1,0,0) : normalize(cross(axis,up))
        let v = cross(axis,u)
        for n in [u,v,-u,-v] {
            let w = cross(axis,n)*half
            for p in [a-w,a+w,b+w,b-w] {
                vertex(p+n*half,n,p.xz+Vec(0,p.y),1)
            }
            quad(slot)
        }
        if capped {
            for (p,n) in [(a,-axis),(b,axis)] {
                let w = cross(n,u)
                for d in [u+w,w-u,-u-w,u-w] {
                    let end = p+d*half
                    vertex(end,n,end.xz+Vec(0,end.y),1)
                }
                quad(slot)
            }
        }
    }
}

/// A single surveyed support can carry several independent heads and signs.
struct RoadSign {
    let base: SIMD3<Float>
    let faces: [RoadFace]

    init(_ reader: inout MeshReader,extended: Bool) throws {
        base = try reader.point()
        let count = extended ? try reader.short() : 1
        guard (1...64).contains(count) else { throw CocoaError(.fileReadCorruptFile) }
        let pole = base.xz
        faces = try (0..<count).map { _ in try RoadFace(&reader,pole:pole,extended:extended) }
    }

    // Street lamps share a support and its collision with any
    // signs here. The Scener mast supplies the whole pole, including its foot.
    var streetlight: CityMap.Fixture? {
        guard let face = faces.first(where:{ $0.kind == .streetlight }) else { return nil }
        return .init(kind:.lamp,lamp:.cobra,position:base,yaw:atan2(-face.normal.x,-face.normal.z),scale:1)
    }

    func draw(_ batch: CityBatch) {
        let up = SIMD3<Float>(0,1,0)
        let heads = faces.filter { $0.sections>0 }
        let mast = !heads.isEmpty
        let pedestrian = faces.contains { $0.kind == .pedestrian }
        var top: Float = mast ? 6.8 : 2.45
        var rows = [(normal: Vec, height: Float)]()
        let arm = heads.max { distance($0.target,base.xz)<distance($1.target,base.xz) }
        if let arm {
            // A single span reaches the outermost surveyed head.
            let delta = arm.target-base.xz
            if length(delta)>0.6 {
                let end = base+SIMD3(delta.x,0,delta.y)
                batch.member(base+up*6.7,end+up*6.7,0.10)
                batch.member(base+up*5.2,end+up*5.2,0.065)
                batch.member(end+up*5.2,end+up*6.7,0.07)
            }
        }
        // Street blades recorded at a signal pole share the free section
        // between the pole and the first head. Stack back-to-back blades
        // at the same height and keep plates clear of the signal lenses.
        let span = (arm?.target ?? base.xz)-base.xz
        let along = length(span)>0.6 ? normalize(span) : .zero
        let gap = heads.map { dot($0.target-base.xz,along) }.min() ?? 0
        let bracket = base+SIMD3(along.x,0,along.y)*min(1.55,gap/2)
        var blades = Set<Vec>(), rules = Set<Vec>()
        var bracketInstalled = false
        for face in faces where face.kind != .streetlight {
            let d = face.target-base.xz
            let target = base+SIMD3(d.x,0,d.y)
            if face.sections>0 {
                let t = clamp(dot(d,span)/max(0.01,dot(span,span)),0,1)
                let anchor = base+SIMD3(span.x,0,span.y)*t
                batch.member(anchor+up*6.7,target+up*6.7,0.075)
                batch.member(target+up*6.7,target+up*6.2,0.055)
                face.aligned(with:along).draw(batch,target+up*5.95)
            } else if face.kind == .pedestrian {
                batch.member(base+up*2.35,target+up*2.35,0.055)
                face.draw(batch,target+up*2.35+face.normal*0.17)
            } else if (face.kind == .street || face.kind == .regulatory) && gap>2.45 &&
                        abs(dot(along,face.normal.xz))<0.5 &&
                        (face.kind == .street ? blades.insert(face.normal.xz).inserted : rules.insert(face.normal.xz).inserted) {
                let board = face.aligned(with:along)
                let level: Float = face.kind == .street ? 6.38 : 5.68
                if !bracketInstalled {
                    batch.member(bracket+up*5.2,bracket+up*6.7,0.049)
                    bracketInstalled = true
                }
                board.draw(batch,bracket+up*level+board.normal*0.05,maxWidth:min(2.46,gap-0.64))
            } else {
                let height = face.height
                // Opposite faces can share a row. Perpendicular plates
                // would intersect each other, so give them separate rows.
                var y: Float = pedestrian ? 3.05 : 2.36-height/2
                for row in rows where dot(row.normal,face.normal.xz) > -0.99 {
                    y = max(y,row.height)
                }
                rows.append((face.normal.xz,y+height+0.06))
                let level = y+height/2
                top = max(top,level+0.05)
                face.draw(batch,base+up*level+face.normal*(mast ? 0.075 : 0))
            }
        }
        if streetlight == nil {
            batch.member(base-up*0.15,base+up*top,mast ? 0.11 : 0.055,mast ? 7 : 11)
        }
    }
}

/// Negative map codes select a symbol. Positive values are speed limits.
struct RoadFace {
    let target: Vec
    private(set) var right, normal: SIMD3<Float>
    // Stable values in the survey format, matching city_streets.SIGNS.
    enum Kind: Int {
        case speed = 0, crossing = -1, parking = -2, signal = -3, yield = -4
        case stop = -5, noEntry = -6, roundabout = -7, street = -8
        case regulatory = -9, pedestrian = -10, two = -11, four = -12
        case cluster = -13, streetlight = -14, five = -15, single = -16, guide = -17
    }
    let kind: Kind
    let label: String
    var sections: Int {
        switch kind {
        case .single: return 1
        case .two: return 2
        case .signal: return 3
        case .four: return 4
        case .cluster,.five: return 5
        default: return 0
        }
    }
    var height: Float { kind == .street ? 0.48 : kind == .guide ? 0.98 : 0.84 }

    init(signal head: CityRoutes.Junction.Head) {
        target = head.point
        label = ""
        kind = head.stage < 0 ? .pedestrian : .signal
        right = [-head.travel.y,0,head.travel.x]
        normal = [-head.travel.x,0,-head.travel.y]
    }

    init(_ reader: inout MeshReader,pole: Vec,extended: Bool,reach: Float = 36) throws {
        target = extended ? try reader.position() : pole
        let travel = try reader.position()
        let code = try Int(reader.read(Int16.self))
        guard let role = Kind(rawValue:min(0,code)), code<=199, code != 0, abs(length(travel)-1)<0.01,
              distance(target,pole)<reach else { throw CocoaError(.fileReadCorruptFile) }
        let count = extended ? try reader.short() : 0
        guard count<=1024, let text = String(data:try reader.take(count),encoding:.utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        kind = role
        label = code>0 ? String(code) : text
        right = [-travel.y,0,travel.x]
        normal = [-travel.x,0,-travel.y]
    }

    func aligned(with arm: Vec) -> Self {
        guard length(arm)>0.99, abs(dot(arm,normal.xz))<0.5 else { return self }
        var board = self
        let u = dot(arm,right.xz)>0 ? arm : -arm
        board.right = [u.x,0,u.y]
        board.normal = [-u.y,0,u.x]
        return board
    }

    static let symbols = Array("←↑→↔↙ÉÈÊËÀÂÇÎÏÔÙÛ")

    static func glyphOrigin(_ key: Character) -> Vec {
        let n = symbols.firstIndex(of:key).map { $0+95 } ?? (Int(key.asciiValue ?? 63)-32)
        return Vec(Float(n%16),Float(n/16))
    }

    func draw(_ batch: CityBatch,_ center: SIMD3<Float>,maxWidth: Float = 2.65) {
        let base = center-SIMD3<Float>(0,2.36,0)
        let red = 38, white = 39, blue = 40, black = 41
        func world(_ p: Vec,_ depth: Float) -> SIMD3<Float> {
            base + right*p.x + normal*depth + SIMD3(0,p.y,0)
        }
        func plate(_ slot: Int,_ points: [Vec],_ d: Float) {
            for i in 2..<points.count {
                for p in [points[0],points[i-1],points[i]] { batch.vertex(world(p,d),normal,p,1) }
                batch.triangle(slot)
            }
        }
        func disc(_ slot: Int,_ y: Float,_ r: Float,_ d: Float,_ sides: Int = 16,_ start: Float = 0,_ x: Float = 0) {
            var points = [Vec]()
            for i in 0..<sides {
                let t = Float(i)*2*Float.pi/Float(sides)+start
                points.append([x+r*cos(t),y+r*sin(t)])
            }
            plate(slot,points,d)
        }
        func rect(_ slot: Int,_ x: Float,_ y: Float,_ w: Float,_ h: Float,_ d: Float) {
            let a = Vec(x-w/2,y-h/2), b = Vec(x+w/2,y+h/2)
            plate(slot,[a,[b.x,a.y],b,[a.x,b.y]],d)
        }
        func sides(_ slot: Int,_ w: Float,_ d: Float,_ lower: Float,_ upper: Float) {
            let corners: [Vec] = [[-w,d],[w,d],[w,-d],[-w,-d]]
            var a = corners.last!
            for b in corners {
                let n = simd_normalize(right*(a.y-b.y)+normal*(b.x-a.x))
                for p in [a,b] { batch.vertex(world([p.x,lower],p.y),n,[p.x,lower],1) }
                for p in [b,a] { batch.vertex(world([p.x,upper],p.y),n,[p.x,upper],1) }
                batch.quad(slot)
                a = b
            }
        }
        func printLine(_ line: String,_ y: Float,_ w: Float,_ h: Float,_ shade: Float) {
            let step = min(w/Float(max(1,line.count)),h*0.59)
            let size = min(h,step*2.15)
            for (i,key) in line.enumerated() where (key.asciiValue ?? 63)>32 {
                let cell = Self.glyphOrigin(key)
                let x = step*(Float(i)-Float(line.count-1)*0.5)
                for uv: Vec in [[0,1],[1,1],[1,0],[0,0]] {
                    let p = Vec(x+(uv.x-0.5)*step*1.48,y+(0.5-uv.y)*size)
                    let atlas = (cell+uv)/Vec(16,7)
                    batch.vertex(world(p,0.138),normal,atlas,shade)
                }
                batch.quad(CityMesh.letters)
            }
        }
        switch kind {
        case .crossing:
            rect(blue,0,2.36,0.74,0.74,0.083)
            disc(white,2.34,0.36,0.099,3,.pi/2)
            disc(black,2.45,0.039,0.114,8)
            rect(black,0,2.34,0.048,0.14,0.114)
            for x: Float in [-0.05,0.05] {
                plate(black,[[0,2.3],[x,2.21],[1.6*x,2.21],[0.6*x,2.3]],0.115)
            }
        case .parking:
            rect(blue,0,2.36,0.62,0.62,0.084)
            printLine("P",2.36,0.5,0.58,1)
        case .signal,.two,.four,.cluster,.five,.single:
            let cluster = kind == .cluster
            let count = cluster ? 3 : sections
            let h = Float(count)*0.34+0.12
            let w: Float = cluster ? 0.94 : 0.46
            sides(black,w/2,0.13,2.36-h/2,2.36+h/2)
            for d: Float in [-0.13,0.13] { rect(black,0,2.36,w,h,d) }
            for i in 0..<count {
                let y = 2.36+Float(count-1)*0.17-Float(i)*0.34
                let slot = i==0 && count>2 ? 42 : 43+(count-i)%2
                if cluster && i>0 {
                    for x: Float in [-0.19,0.19] { disc(slot,y,0.135,0.146,12,0,x) }
                } else {
                    disc(slot,y,0.135,0.146,12)
                }
                for p: Vec in [[-0.15,0.14],[-0.15,0.32],[0.15,0.32],[0.15,0.14]] {
                    batch.vertex(world([p.x,y+0.15],p.y),[0,1,0],p,1)
                }
                batch.quad(black)
            }
        case .pedestrian:
            sides(black,0.33,0.125,2.09,2.63)
            rect(black,0,2.36,0.66,0.54,0.126)
            rect(black,0,2.36,0.66,0.54,-0.126)
            rect(CityMesh.hand,-0.13,2.34,0.13,0.15,0.134)
            for i in 0..<4 { rect(CityMesh.hand,Float(i)*0.034-0.18,2.47,0.023,0.12,0.134) }
            disc(CityMesh.walk,2.49,0.04,0.134,8,0,0.13)
            rect(CityMesh.walk,0.13,2.38,0.06,0.13,0.134)
            for side: Float in [-1,1] {
                let x = 0.13+0.07*side
                plate(CityMesh.walk,[[0.11,2.33],[x-0.02,2.21],[x+0.02,2.21],[0.15,2.33]],0.134)
            }
        case .street,.regulatory,.guide:
            let street = kind == .street, guide = kind == .guide
            let width = street ? clamp(Float(label.count)*0.17+0.22,1.1,maxWidth) : guide ? 1.35 : 0.78
            rect(white,0,2.36,width,height,0.10)
            rect(street ? 50 : guide ? blue : black,0,2.36,width-0.04,height-0.04,0.112)
            if street {
                printLine(label,2.36,width-0.16,0.38,1)
            } else {
                if !guide { rect(white,0,2.36,width-0.066,height-0.066,0.122) }
                var lines = [String](), line = ""
                for word in label.split(separator:" ") {
                    if !line.isEmpty && line.count+word.count>(guide ? 16 : 9) {
                        lines.append(line)
                        line = ""
                    }
                    if !line.isEmpty { line += " " }
                    line += word
                }
                lines.append(line)
                let step = min(0.21,(height-0.12)/Float(lines.count))
                for (i,row) in lines.enumerated() {
                    printLine(row,2.36+step*(Float(lines.count-1)*0.5-Float(i)),width-0.13,step*1.32,guide ? 1 : 0.06)
                }
            }
        case .yield:
            disc(red,2.36,0.51,0.084,3,-.pi/2)
            disc(white,2.36,0.36,0.10,3,-.pi/2)
        case .stop:
            disc(white,2.36,0.42,0.084,8,.pi/8)
            disc(red,2.36,0.385,0.10,8,.pi/8)
            printLine("STOP",2.36,0.68,0.32,1)
        case .noEntry:
            disc(red,2.36,0.36,0.084)
            rect(white,0,2.36,0.54,0.116,0.10)
        case .roundabout:
            disc(blue,2.36,0.36,0.084)
            for i in 0..<3 {
                let t = Float(i)*2*Float.pi/3
                func radial(_ a: Float,_ radius: Float) -> Vec {
                    [cos(t+a)*radius,2.36+sin(t+a)*radius]
                }
                for j in 0..<5 {
                    let a = Float(j)*0.29, b = a+0.29
                    plate(white,[radial(a,0.23),radial(b,0.23),radial(b,0.17),radial(a,0.17)],0.10)
                }
                plate(white,[radial(1.40,0.29),radial(1.97,0.20),radial(1.40,0.11)],0.102)
            }
        case .streetlight: break
        case .speed:
            rect(black,0,2.36,0.66,0.84,0.083)
            rect(white,0,2.36,0.615,0.795,0.096)
            printLine("SPEED",2.63,0.54,0.18,0.04)
            printLine("LIMIT",2.49,0.54,0.18,0.04)
            printLine(label,2.20,0.50,0.38,0.04)
        }
    }
}

/// Suspended heads hang from a common cable between two surveyed supports.
struct SignalWire {
    let a,b: SIMD3<Float>
    let heads: [RoadFace]

    init(_ reader: inout MeshReader,terrain: TerrainPlan) throws {
        a = try terrain.station(&reader)
        b = try terrain.station(&reader)
        let count = try reader.short(), origin = a.xz
        guard (2...64).contains(count), (5...75).contains(distance(origin,b.xz)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        heads = try (0..<count).map { _ in try RoadFace(&reader,pole:origin,extended:true,reach:77) }
    }

    func draw(_ batch: CityBatch) {
        let up = SIMD3<Float>(0,1,0), span = b-a
        for p in [a,b] { batch.member(p,p+up*7.3,0.11) }
        func cable(_ t: Float) -> SIMD3<Float> {
            a+span*t+up*(7.2-2.4*t*(1-t))
        }
        for i in 0..<8 { batch.member(cable(Float(i)/8),cable(Float(i+1)/8),0.022,11) }
        for face in heads {
            let t = clamp(dot(face.target-a.xz,span.xz)/dot(span.xz,span.xz),0,1)
            let anchor = cable(t)
            let center = SIMD3(face.target.x,anchor.y-0.8,face.target.y)
            batch.member(anchor,center+up*0.39,0.032,11)
            face.draw(batch,center)
        }
    }
}

/// Fixture family comes from the utility's fixture style. Dimensions belong
/// to the shared kit because the inventory rarely contains mounting heights.
enum LampStyle: UInt8, CaseIterable {
    case standard, enclosed, flat, cobra, box, colonial, acorn, vertical, modern, flood

    var prefab: String {
        switch self {
        case .standard: return "lamp"
        case .enclosed: return "lampEnclosed"
        case .flat: return "lampFlat"
        case .cobra: return "lampCobra"
        case .box: return "lampBox"
        case .colonial: return "lampColonial"
        case .acorn: return "lampAcorn"
        case .vertical: return "lampVertical"
        case .modern: return "lampModern"
        case .flood: return "lampFlood"
        }
    }
}
