import Foundation
import simd

/// Clip ears in XZ, keeping the top face toward +Y for either input winding.
enum SurfaceContour {
    static func triangles(_ points: [Vec]) -> [[Int]]? {
        guard points.count >= 3 else { return nil }
        func turn(_ a: Int,_ b: Int,_ c: Int) -> Float {
            let u = points[b]-points[a], v = points[c]-points[a]
            return u.x*v.y-u.y*v.x
        }
        var ring = Array(points.indices)
        var area: Float = 0
        for i in 2..<points.count { area += turn(0,i-1,i) }
        guard area != 0 else { return nil }
        if area > 0 { ring.reverse() }
        var faces = [[Int]]()
        while ring.count > 3 {
            var clipped = false
            for i in ring.indices {
                let a = ring[(i+ring.count-1)%ring.count], b = ring[i], c = ring[(i+1)%ring.count]
                let bend = turn(a,b,c)
                if bend > 0 { continue }
                if bend < 0 {
                    if ring.contains(where:{ j in
                        j != a && j != b && j != c &&
                        turn(a,b,j) <= 0 && turn(b,c,j) <= 0 && turn(c,a,j) <= 0
                    }) { continue }
                    faces.append([a,b,c])
                }
                ring.remove(at:i)
                clipped = true
                break
            }
            if !clipped { return nil }
        }
        if turn(ring[0],ring[1],ring[2]) < 0 { faces.append(ring) }
        return faces
    }
}

struct GroundFace {
    let slot: Int
    let triangle: CityTriangle
}

/// Both plan files describe a centred survey in 100 m cells. The west and
/// north coordinates determine the dimensions without rescaling the streets.
struct SurveyGrid {
    let columns, rows: Int
    var count: Int { columns*rows }
    var stride: Int { columns*20+1 }
    var samples: Int { stride*(rows*20+1) }

    init(origin: Vec) throws {
        columns = Int(-origin.x)/50
        rows = Int(-origin.y)/50
        guard (1...100).contains(columns), (1...100).contains(rows),
              origin == Vec(Float(columns),Float(rows)) * -50
        else { throw CocoaError(.fileReadCorruptFile) }
    }

    func key(_ x: Int,_ z: Int) -> Int { z*columns+x }
}

/// The same height samples position the street furniture and the road surface.
private struct Relief {
    let low: Vec
    let grid: SurveyGrid
    let heights: [Int16]

    func height(_ p: Vec) -> Float {
        let q = simd_clamp((p-low)/5,.zero,-low*0.4)
        let x = min(grid.columns*20-1,Int(q.x)), z = min(grid.rows*20-1,Int(q.y))
        let u = q.x-Float(x), v = q.y-Float(z), i = z*grid.stride+x
        let a = Float(heights[i])*(1-u)+Float(heights[i+1])*u
        let b = Float(heights[i+grid.stride])*(1-u)+Float(heights[i+grid.stride+1])*u
        return (a*(1-v)+b*v)*0.01
    }

    func normal(_ p: Vec) -> SIMD3<Float> {
        let x = height(p-[5,0])-height(p+[5,0])
        let z = height(p-[0,5])-height(p+[0,5])
        return simd_normalize([x,10,z])
    }
}

/// Each 100 m cell stores land cover and the contours that cut its grid squares.
/// The game builds the contact surface without requiring any draw buffers.
final class TerrainPlan {
    enum Layer { case base, detail }
    private let bytes: Data
    private let relief: Relief
    private var ranges = [Range<Int>]()
    private let extended: Bool
    private let tiles = NSCache<NSNumber,TerrainTile>()
    // Physics revisits the same cells on every tick. NSCache can evict
    // even the current cell under graphics memory pressure, forcing a
    // triangulation for every wheel, pedestrian and traffic query.
    private let contactLock = NSLock()
    private var patches = [Int:GroundPatch]()
    private var patchOrder = [Int]()
    var low: Vec { relief.low }
    var high: Vec { -low }
    var grid: SurveyGrid { relief.grid }

    init(data: Data) throws {
        let invalid = CocoaError(.fileReadCorruptFile)
        bytes = data
        var reader = MeshReader(data:data)
        let version = try reader.read(UInt32.self)
        extended = version==0x32505456 || version==0x33505456
        guard extended || version==0x31505456 else { throw invalid }
        let origin = try Vec(Float(reader.read(Int32.self)),Float(reader.read(Int32.self)))
        let grid = try SurveyGrid(origin:origin)
        let size = try Int(reader.read(UInt32.self))
        var end = reader.offset+grid.count*4+size
        for _ in 0..<grid.count {
            let length = try Int(reader.read(UInt32.self))
            guard length>0, length<=data.count-end else { throw invalid }
            ranges.append(end..<end+length)
            end += length
        }
        guard end==data.count else { throw invalid }
        let field = try (reader.take(size) as NSData).decompressed(using:.zlib) as Data
        guard field.count==grid.samples*2 else { throw invalid }
        relief = Relief(low:origin,grid:grid,heights:field.withUnsafeBytes { Array($0.bindMemory(to:Int16.self)) })
        tiles.countLimit = 64
    }

    func cell(_ p: Vec) -> SIMD2<Int> {
        let q = (p-low)/100
        return SIMD2(min(grid.columns-1,max(0,Int(q.x))),min(grid.rows-1,max(0,Int(q.y))))
    }

    private func tile(_ key: Int) throws -> TerrainTile {
        let index = NSNumber(value:key)
        if let result = tiles.object(forKey:index) { return result }
        guard ranges.indices.contains(key) else { throw CocoaError(.fileReadCorruptFile) }
        let block = bytes.subdata(in:ranges[key]) as NSData
        let origin = low+Vec(Float(key%grid.columns),Float(key/grid.columns))*100
        let result = try TerrainTile(block.decompressed(using:.zlib) as Data,origin:origin,relief:relief,extended:extended)
        tiles.setObject(result,forKey:index)
        return result
    }

    func mesh(_ key: Int,_ layer: Layer) throws -> CityMesh? {
        let ground = try tile(key)
        return layer == .base ? ground.surface(relief) : ground.details()
    }

    func streetlights(_ key: Int) throws -> [CityMap.Fixture] {
        try tile(key).signs.compactMap(\.streetlight)
    }

    private func contact(_ key: Int) -> GroundPatch {
        contactLock.lock()
        defer { contactLock.unlock() }
        if let patch = patches[key] { return patch }
        guard let ground = try? tile(key) else {
            preconditionFailure("Missing terrain plan in cell \(key)")
        }
        let patch = GroundPatch(ground.faces,origin:ground.origin)
        if patchOrder.count == 64 { patches.removeValue(forKey:patchOrder.removeFirst()) }
        patchOrder.append(key)
        patches[key] = patch
        return patch
    }

    func station(_ reader: inout MeshReader) throws -> SIMD3<Float> {
        let p = try reader.position()
        guard all(p .>= low), all(p .<= high) else { throw CocoaError(.fileReadCorruptFile) }
        return [p.x,relief.height(p),p.y]
    }

    func bed(_ point: Vec) -> Float {
        let p = simd_clamp(point,low,high)
        let c = cell(p)
        let patch = contact(grid.key(c.x,c.y))
        guard let h = patch.height(at:p) else { preconditionFailure("Uncovered terrain at \(p)") }
        return h
    }
}

struct RoadAxis {
    let start, delta, across: Vec
    let scale, lanes: Float
    let aisle: Bool

    init(_ reader: inout MeshReader) throws {
        start = try reader.position()
        delta = try reader.position()-start
        across = try reader.position()
        let code = try reader.byte()
        aisle = code & 128 != 0
        lanes = Float(code & 127)
        guard (1...6).contains(lanes), dot(delta,delta)>0 else { throw CocoaError(.fileReadCorruptFile) }
        scale = 1/dot(delta,delta)
    }

    func distanceSquared(_ p: Vec) -> Float {
        let v = p-start
        return simd_length_squared(v-delta*clamp(dot(v,delta)*scale,0,1))
    }

    // Crossing axes and opposite edges of adjacent carriageways have
    // unrelated lane coordinates. Interpolating them invents tyre paths.
    func continues(_ other: RoadAxis, at p: Vec) -> Bool {
        guard lanes == other.lanes else { return false }
        let cosine = abs(dot(delta,other.delta))*sqrt(scale*other.scale)
        return cosine>0.9 && abs(lateral(p)-other.lateral(p))<0.32
    }

    // Project before choosing the dominant map coordinate so a reversed
    // source segment or a cell cut cannot restart the strip.
    func station(_ p: Vec) -> Float {
        let foot = start+delta*(dot(p-start,delta)*scale)
        return abs(delta.x)>=abs(delta.y) ? foot.x : foot.y
    }

    var halfWidth: Float { 0.5*lanes/max(0.001,length(across)) }

    func walk(_ p: Vec) -> Vec {
        // On a thin median the vertices can belong to opposite carriageways.
        // Measure from the near curb to keep the joints aligned.
        let normal = across/max(0.001,length(across))
        let offset = dot(p-start,normal)
        let inset = abs(offset)-halfWidth
        let curb = p-normal*(offset<0 ? -inset : inset)
        return [dot(curb,heading),inset]
    }

    // Diagonal streets need a shared heading too. Switching from X
    // to Z through a gentle 45° bend can skip kilometres in one slab.
    var heading: Vec { Self.stripHeading(delta) }

    static func stripHeading(_ delta: Vec) -> Vec {
        let diagonal = Float(2).squareRoot()-1 // tan(22.5°)
        if abs(delta.y)<=abs(delta.x)*diagonal { return [1,0] }
        if abs(delta.x)<=abs(delta.y)*diagonal { return [0,1] }
        return normalize(Vec(1,delta.x*delta.y>0 ? 1 : -1))
    }

    func lateral(_ p: Vec) -> Float {
        // Neighbouring road segments can have opposite source directions.
        let component = abs(across.x)>=abs(across.y) ? across.x : across.y
        let sign: Float = component < 0 ? -1 : 1
        return dot(p-start,across)*sign
    }
}

private struct ArcadeShadow {
    let left, along, inward: Vec
    let width: Float
    let columns: Int
    let light: [UInt8]

    init(_ reader: inout MeshReader) throws {
        left = try reader.position()
        along = try reader.position()
        inward = [-along.y,along.x]
        width = try reader.meters()
        columns = try reader.short()
        guard columns>0 else { throw CocoaError(.fileReadCorruptFile) }
        light = try Array(reader.take(columns*14))
    }

    func contains(_ p: Vec, margin: Float) -> Bool {
        let d = p-left
        let x = dot(d,along), y = dot(d,inward)
        return x>=0.39-margin && x<=width-0.39+margin && y >= -0.66-margin && y<=2.61+margin
    }

    func shade(_ p: Vec) -> Float {
        let d = p-left
        let x = clamp((dot(d,along)*4).rounded(),0,Float(columns-1))
        let z = clamp(((dot(d,inward)+0.65)*4).rounded(),0,13)
        return Float(light[Int(z)*columns+Int(x)])/255
    }
}

private struct CurbRamp {
    let edge, inward: Vec
    let half: Float

    init(_ reader: inout MeshReader) throws {
        edge = try reader.position()
        inward = try reader.position()
        half = try reader.meters()
        guard abs(length(inward)-1)<0.01, half>0, half<=8 else { throw CocoaError(.fileReadCorruptFile) }
    }

    // The survey's pedestrian ramps have at most 1 m half-width.
    // Wide openings use the eased profile sampled by city_mesh.ramp_contours.
    func profile(_ p: Vec) -> (rise: Float, gradient: Vec) {
        let d = p-edge, side = Vec(-inward.y,inward.x)
        let depth = dot(d,inward), across = dot(d,side)
        guard depth >= -0.6 && depth<1.56 && abs(across)<half+0.75 else { return (1,.zero) }
        let run = depth/1.56, wing = (abs(across)-half)/0.75
        let t = clamp(max(run,wing),0,1)
        if half<=1 { return (t,.zero) }
        let direction = run>=wing ? inward/1.56 : side/(across<0 ? -0.75 : 0.75)
        return (t*t*(3-2*t),direction*(6*t*(1-t)))
    }
}

struct CurbEdges {
    struct Edge: Hashable {
        let start,end: SIMD3<Float>
    }
    private(set) var edges = Set<Edge>()

    mutating func add(_ a: SIMD3<Float>,_ b: SIMD3<Float>, origin: Vec) {
        guard a != b else { return }
        // A cell cannot see the surface on the other side of its boundary.
        if a.x==b.x && (a.x==origin.x || a.x==origin.x+100) { return }
        if a.z==b.z && (a.z==origin.y || a.z==origin.y+100) { return }
        if edges.remove(Edge(start:b,end:a)) == nil { edges.insert(Edge(start:a,end:b)) }
    }
}

/// The ground and walk share XZ endpoints even when the walk is raised.
/// Match both endpoints so a driveway corner cannot turn a whole slab green.
struct FootwayEdges {
    private struct Edge: Hashable {
        let a,b: Vec
        var reversed: Edge { Edge(a:b,b:a) }
        static func sides(_ t: CityTriangle) -> [Edge] {
            [Edge(a:t.a.xz,b:t.b.xz), Edge(a:t.b.xz,b:t.c.xz), Edge(a:t.c.xz,b:t.a.xz)]
        }
    }

    // One survey class covers both bike lanes and paths through parks.
    // Follow shared edges from open ground, stopping at traffic lanes and
    // paint. The islands between zebra stripes stay part of the street.
    static func trails(_ faces: [GroundFace], inRoad: (Vec)->Bool) -> Set<Int> {
        var result = Set<Int>(), candidates = [Edge:Int]()
        for (i,face) in faces.enumerated() {
            if face.slot == CityMesh.naturalWalk { result.insert(i) }
            guard face.slot == CityMesh.cycleway else { continue }
            let t = face.triangle
            guard !inRoad((t.a.xz+t.b.xz+t.c.xz)/3) else { continue }
            for edge in Edge.sides(t) { candidates[edge] = i }
        }
        guard !candidates.isEmpty else { return result }
        var pending = [Int]()
        func visit(_ t: CityTriangle) {
            for edge in Edge.sides(t) {
                if let i = candidates[edge.reversed], result.insert(i).inserted { pending.append(i) }
            }
        }
        for face in faces where face.slot == 0 { visit(face.triangle) }
        while let i = pending.popLast() { visit(faces[i].triangle) }
        return result
    }

    private enum Bank: Int { case lawn, verge }
    private var ground = Set<Edge>()
    private var paving = Set<Edge>()
    private var ends = [Vec:Set<Bank>]()
    private var nearby = [SIMD2<Int>:[(Edge,Bank)]]()
    private var curbs = [SIMD2<Int>:[Edge]]()
    private static let reach: Float = 5

    private func bin(_ p: Vec) -> SIMD2<Int> { SIMD2<Int>((p/10).rounded(.down)) }

    init(_ faces: [GroundFace], trails: Set<Int>? = nil, useCurbs: Bool = false) {
        for (i,face) in faces.enumerated() where trails?.contains(i) ?? CityMesh.footway(face.slot) {
            paving.formUnion(Edge.sides(face.triangle))
        }
        guard !paving.isEmpty else { return }
        for face in faces {
            // Concrete aprons can run alongside a trail. A sidewalk across
            // its end would pull the centreline sideways if used as a bank.
            let paved = trails != nil && face.slot == CityMesh.groundConcrete
            let street = useCurbs && (face.slot == 1 || face.slot == 9 || face.slot == CityMesh.bikeLane)
            guard street || face.slot == 0 || face.slot == CityMesh.verge || paved else { continue }
            for side in Edge.sides(face.triangle) {
                let edge = side.reversed
                guard paving.contains(edge), edge.a != edge.b else { continue }
                let lo = bin(simd_min(edge.a,edge.b)-Self.reach)
                let hi = bin(simd_max(edge.a,edge.b)+Self.reach)
                if street {
                    for z in lo.y...hi.y {
                        for x in lo.x...hi.x { curbs[[x,z],default:[]].append(edge) }
                    }
                    continue
                }
                // Both sides of a trail may touch the same lawn. Their
                // opposite winding distinguishes them even when the grid
                // inserts vertices just inside one edge.
                let bank: Bank
                if trails != nil {
                    let v = edge.b-edge.a
                    bank = (abs(v.x)>abs(v.y) ? v.x : v.y)>0 ? .lawn : .verge
                } else {
                    bank = face.slot == 0 ? .lawn : .verge
                }
                ground.insert(edge)
                ends[edge.a,default:[]].insert(bank)
                ends[edge.b,default:[]].insert(bank)
                for z in lo.y...hi.y {
                    for x in lo.x...hi.x { nearby[[x,z],default:[]].append((edge,bank)) }
                }
            }
        }
    }

    // The measured edge takes precedence over an average lane width.
    // Keep one course direction per face, even on a narrow pedestrian island.
    func curb(at p: Vec) -> (origin: Vec, heading: Vec)? {
        var best = Self.reach*Self.reach, result: (Vec,Vec)?
        for edge in curbs[bin(p)] ?? [] {
            let v = edge.b-edge.a, offset = p-edge.a
            let d = simd_length_squared(offset-v*clamp(dot(offset,v)/dot(v,v),0,1))
            if d<best {
                best = d
                result = (edge.a,normalize(v))
            }
        }
        return result
    }

    func bordersGround(_ a: Vec,_ b: Vec) -> Bool { ground.contains(Edge(a:a,b:b)) }
    func bordersPath(_ a: Vec,_ b: Vec) -> Bool { paving.contains(Edge(a:b,b:a)) }

    // Every triangle incident on a corner needs the same values, even if it
    // touches grass only at that corner. Keep the two banks independent so
    // a diagonal across the walk interpolates through clean pavement.
    func depths(_ p: Vec, onVerge: Bool) -> (lawn: Float, verge: Float) {
        var squared = Vec(repeating:Self.reach*Self.reach)
        for (edge,bank) in nearby[bin(p)] ?? [] {
            let v = edge.b-edge.a, offset = p-edge.a
            let d = offset-v*clamp(dot(offset,v)/dot(v,v),0,1)
            let i = bank.rawValue
            squared[i] = min(squared[i],dot(d,d))
        }
        return (sqrt(squared.x), (onVerge ? -1 : 1)*sqrt(squared.y))
    }

    // Where the same bank wraps around a corner, insert a sample inside
    // each chord. Otherwise two zero depths paint the whole chord green.
    func draw(_ t: CityTriangle, _ emit: (SIMD3<Float>,SIMD3<Float>,SIMD3<Float>)->Void) {
        func chord(_ p: Vec,_ q: Vec) -> Bool {
            guard let a = ends[p], let b = ends[q], !a.isDisjoint(with:b) else { return false }
            return !bordersGround(p,q) && !bordersGround(q,p)
        }
        let a = t.a, b = t.b, c = t.c
        let ab = chord(a.xz,b.xz), bc = chord(b.xz,c.xz), ca = chord(c.xz,a.xz)
        if ab || bc || ca {
            let (p,q,r) = ab ? (a,b,c) : bc ? (b,c,a) : (c,a,b)
            let mid = (p+q)/2
            func half(_ x: SIMD3<Float>,_ y: SIMD3<Float>) {
                if chord(x.xz,y.xz) {
                    let m = (x+y)/2
                    emit(x,m,mid); emit(m,y,mid)
                } else { emit(x,y,mid) }
            }
            half(q,r); half(r,p)
        } else if bordersGround(a.xz,b.xz) && bordersGround(b.xz,c.xz) && bordersGround(c.xz,a.xz) {
            let center = (a+b+c)/3
            emit(a,b,center); emit(b,c,center); emit(c,a,center)
        } else { emit(a,b,c) }
    }
}

/// Cut the worn strip and both lawn shoulders from the same triangle.
/// Its survey footprint still controls ground contact and intersections.
struct TrailStrip {
    static let width: Float = 0.9
    struct Vertex {
        let p: SIMD3<Float>
        let u: Float

        func uv(_ heading: Vec) -> Vec {
            [u,dot(p.xz,heading)/(4*width)]
        }
    }

    private let banks: FootwayEdges
    private var offsets = [Vec:Float]()

    init(_ banks: FootwayEdges) { self.banks = banks }

    private mutating func vertex(_ p: SIMD3<Float>) -> Vertex {
        if let u = offsets[p.xz] { return Vertex(p:p,u:u) }
        let d = banks.depths(p.xz,onVerge:false)
        let span = min(Self.width,d.lawn+d.verge)
        let u = span > 0 ? 0.5+(d.lawn-d.verge)/(2*span) : 0.5
        offsets[p.xz] = u
        return Vertex(p:p,u:u)
    }

    mutating func draw(_ a: SIMD3<Float>,_ b: SIMD3<Float>,_ c: SIMD3<Float>, depth: Int = 0,
                       emit: (Vertex,Vertex,Vertex,Vec?)->Void) {
        let x = vertex(a), y = vertex(b), z = vertex(c)
        // A diagonal can cut across the inside of a turn. Refine only
        // where interpolating the endpoints misses the bank by over 5 cm.
        if depth < 6 {
            var longest: Float = 0.4*0.4
            var split: (Vertex,Vertex,Vertex)?
            for (p,q,r) in [(x,y,z),(y,z,x),(z,x,y)] {
                let size = simd_distance_squared(p.p,q.p)
                guard size > longest else { continue }
                let mid = vertex((p.p+q.p)/2)
                if abs(mid.u-(p.u+q.u)/2)*Self.width > 0.05 {
                    longest = size
                    split = (p,q,r)
                }
            }
            if let (p,q,r) = split {
                let mid = (p.p+q.p)/2
                draw(p.p,mid,r.p,depth:depth+1,emit:emit)
                draw(mid,q.p,r.p,depth:depth+1,emit:emit)
                return
            }
        }
        // The tangent follows a line of constant U, including through bends.
        let along = (b.xz-a.xz)*(z.u-x.u)-(c.xz-a.xz)*(y.u-x.u)
        let heading = RoadAxis.stripHeading(along)
        func fan(_ polygon: [Vertex],_ direction: Vec?) {
            guard polygon.count >= 3 else { return }
            for i in 2..<polygon.count {
                emit(polygon[0],polygon[i-1],polygon[i],direction)
            }
        }
        var strip = [x,y,z]
        for edge: Float in [0,1] {
            var inside = [Vertex](), outside = [Vertex]()
            guard var previous = strip.last else { return }
            for point in strip {
                // Use the same interpolation order on both sides of a shared edge.
                let (lo,hi) = previous.u < point.u ? (previous,point) : (point,previous)
                if lo.u < edge && hi.u > edge {
                    let p = lo.p+(hi.p-lo.p)*((edge-lo.u)/(hi.u-lo.u))
                    let cut = Vertex(p:p,u:edge)
                    inside.append(cut)
                    outside.append(cut)
                }
                if edge == 0 ? point.u >= edge : point.u <= edge { inside.append(point) }
                if edge == 0 ? point.u <= edge : point.u >= edge { outside.append(point) }
                previous = point
            }
            if outside.contains(where: { $0.u != edge }) { fan(outside,nil) }
            strip = inside
        }
        fan(strip,heading)
    }
}

private final class TerrainTile {
    let origin: Vec
    private(set) var faces = [GroundFace]()
    private var curbs = CurbEdges()
    private let aprons: [CurbRamp]
    private let axes: [RoadAxis]
    let signs: [RoadSign]
    private let stamps: [RoadStamp]
    private let shadows: [ArcadeShadow]
    private let sky: [UInt8]

    init(_ data: Data, origin: Vec, relief: Relief, extended: Bool) throws {
        self.origin = origin
        var r = MeshReader(data:data)
        let invalid = CocoaError(.fileReadCorruptFile)
        let step = try r.byte(), rings = try r.short(), roads = try r.short()
        let marks = try r.short(), posts = try r.short(), arcades = try r.short()
        guard step==5 || step==10 else { throw invalid }
        let slopes = extended ? try r.short() : 0
        let ramps = try (0..<slopes).map { _ in try CurbRamp(&r) }
        aprons = ramps.filter { $0.half>1 }
        func raised(_ slot: Int) -> Bool { CityMesh.raised(slot) }
        let n = 100/step
        func point(_ p: Vec,_ slot: Int) -> SIMD3<Float> {
            let rise = raised(slot) ? ramps.reduce(Float(1)) { min($0,$1.profile(p).rise) } : 0
            return [p.x,relief.height(p)+0.13*rise,p.y]
        }
        func valid(_ slot: Int) -> Bool { [0,1,9,10,11,CityMesh.pavers,36,CityMesh.cycleway,CityMesh.bikeLane,CityMesh.groundConcrete,CityMesh.yellowPaint,CityMesh.warning,CityMesh.soil,CityMesh.brick,CityMesh.asphaltLot].contains(slot) || raised(slot) }
        for i in 0..<n*n {
            let slot = try r.byte()
            if slot==255 { continue }
            guard valid(slot) else { throw invalid }
            let p = origin+Vec(Float(i%n*step),Float(i/n*step)), d = Float(step)
            let a = point(p,slot), b = point(p+[0,d],slot)
            let c = point(p+[d,0],slot), e = point(p+d,slot)
            faces.append(GroundFace(slot:slot,triangle:CityTriangle(a:a,b:b,c:c)))
            faces.append(GroundFace(slot:slot,triangle:CityTriangle(a:c,b:b,c:e)))
            if raised(slot) {
                curbs.add(a,b,origin:origin); curbs.add(b,e,origin:origin)
                curbs.add(e,c,origin:origin); curbs.add(c,a,origin:origin)
            }
        }
        for _ in 0..<rings {
            let code = try r.byte(), count = try r.short()
            let slot = code & 127
            guard code==slot, valid(slot), count>=3, count<=1024 else { throw invalid }
            var vertices = [Vec]()
            for _ in 0..<count {
                let x = try r.short(), z = try r.short()
                guard max(x,z)<=25600 else { throw invalid }
                vertices.append(origin+Vec(Float(x),Float(z))/256)
            }
            guard let indices = SurfaceContour.triangles(vertices) else { throw invalid }
            var v = vertices.map { point($0,slot) }
            // The same XZ on opposite sides of a sea wall has two heights.
            // Decode once for both the streamed mesh and collision patch.
            if code & 128 != 0 {
                for i in v.indices {
                    v[i].y = Float(try r.read(Int16.self))*0.01 + (raised(slot) ? 0.13 : 0)
                }
            }
            for t in indices {
                faces.append(GroundFace(slot:slot,triangle:CityTriangle(a:v[t[0]],b:v[t[1]],c:v[t[2]])))
            }
            if raised(slot) {
                var a = v.last!
                for b in v {
                    defer { a = b }
                    // Opposite edges cancel where two raised surfaces meet.
                    curbs.add(a,b,origin:origin)
                }
            }
        }
        axes = try (0..<roads).map { _ in try RoadAxis(&r) }
        stamps = try (0..<marks).map { _ in try RoadStamp(&r) }
        signs = try (0..<posts).map { _ in try RoadSign(&r,extended:extended) }
        shadows = try (0..<arcades).map { _ in try ArcadeShadow(&r) }
        sky = try Array(r.take(101*101))
        guard r.offset==data.count else { throw invalid }
    }

    func details() -> CityMesh? {
        let batch = CityBatch()
        for sign in signs { sign.draw(batch) }
        if !stamps.isEmpty {
            for face in faces where face.slot != 0 && face.slot != CityMesh.soil && face.slot != CityMesh.verge && face.slot != 36 {
                let low = face.triangle.lower, high = face.triangle.upper
                for stamp in stamps where all(stamp.high .>= low) && all(stamp.low .<= high) {
                    if stamp.applies(to:face.slot) {
                        stamp.draw(face.triangle,batch,light:light)
                    }
                }
            }
        }
        return batch.mesh()
    }

    private func light(_ p: Vec) -> Float {
        let q = simd_clamp((p-origin).rounded(.toNearestOrAwayFromZero),.zero,Vec(repeating:100))
        var value = Float(sky[Int(q.y)*101+Int(q.x)])/255
        for shadow in shadows where shadow.contains(p,margin:0) { value *= shadow.shade(p) }
        return value
    }

    func surface(_ relief: Relief) -> CityMesh? {
        let batch = CityBatch()
        // A 10 m bin can only use axes within the survey's 16 m margin.
        var candidates = [[Int]](repeating:[],count:100)
        func bin(_ p: Float) -> Int { min(9,max(0,Int(p/10))) }
        for (i,axis) in axes.enumerated() {
            let a = axis.start-origin, b = a+axis.delta
            let low = simd_min(a,b)-16, high = simd_max(a,b)+16
            for z in bin(low.y)...bin(high.y) {
                for x in bin(low.x)...bin(high.x) { candidates[z*10+x].append(i) }
            }
        }
        // Share the nearest lane projection at each vertex so adjacent road
        // triangles do not form a hard seam where their chosen axes change.
        struct Sample: Hashable {
            let p: SIMD3<Float>
            let axis: Int
        }
        var vertices = [Sample:UInt32]()
        var roads = [SIMD3<Float>:Int](), aisles = [SIMD3<Float>:Int]()
        func nearby(_ p: Vec) -> [Int] {
            let local = p-origin
            return candidates[bin(local.y)*10+bin(local.x)]
        }
        func nearest(_ p: SIMD3<Float>,_ parking: Bool) -> Int {
            if let cached = parking ? aisles[p] : roads[p] { return cached }
            var best: Float = parking ? 25 : 256
            var road = parking ? -3 : -2
            var bestCoverage = Float.infinity, covering = -1
            for i in nearby(p.xz) where axes[i].aisle==parking {
                let d = axes[i].distanceSquared(p.xz)
                if d<best { best = d; road = i }
                if !parking {
                    // Where a small side street joins a wider road, keep
                    // the through lanes continuous across the junction.
                    let half = axes[i].halfWidth
                    if d < (half+0.75)*(half+0.75) {
                        let score = d/max(1,half*half)-0.4*(axes[i].lanes-1)
                        if score<bestCoverage { bestCoverage = score; covering = i }
                    }
                }
            }
            if covering>=0 { road = covering }
            if parking { aisles[p] = road } else { roads[p] = road }
            return road
        }
        func index(_ p: SIMD3<Float>,_ axis: Int) -> UInt32 {
            let key = Sample(p:p,axis:axis)
            if let i = vertices[key] { return i }
            let i: UInt32
            let normal = relief.normal(p.xz), ao = light(p.xz)
            if axis == -1 {
                i = batch.vertex(p,normal,p.xz,ao)
            } else if axis>=0 {
                let road = axes[axis]
                let uv = Vec(road.station(p.xz),road.lateral(p.xz))
                i = batch.stripVertex(p,normal,uv,ao,road.lanes)
            } else {
                i = batch.stripVertex(p,normal,.zero,ao,0)
            }
            vertices[key] = i
            return i
        }
        let walks = FootwayEdges(faces,useCurbs:true)
        let trails = FootwayEdges.trails(faces) { p in
            nearby(p).contains { i in
                let road = axes[i]
                return !road.aisle && road.distanceSquared(p) <= road.halfWidth*road.halfWidth
            }
        }
        let banks = FootwayEdges(faces,trails:trails)
        var strip = TrailStrip(banks)
        struct WalkProjection {
            let uv, heading: Vec
        }
        var paving = [Vec:WalkProjection]()
        func projection(_ p: SIMD3<Float>) -> WalkProjection {
            if let uv = paving[p.xz] { return uv }
            // A driveway crossing the sidewalk is closer than the avenue's
            // centreline. Compare curb distances and favour the through street.
            var best = Float.infinity, uv = WalkProjection(uv:p.xz,heading:[1,0])
            for i in nearby(p.xz) where !axes[i].aisle {
                let road = axes[i], d = road.distanceSquared(p.xz)
                guard d<256 else { continue }
                let score = abs(sqrt(d)-road.halfWidth)-min(2,road.lanes-1)
                if score<best {
                    best = score
                    uv = WalkProjection(uv:road.walk(p.xz),heading:road.heading)
                }
            }
            paving[p.xz] = uv
            return uv
        }
        struct WalkSample: Hashable {
            let p: SIMD3<Float>
            let heading: Vec
            var inset: Float = 0
            let onVerge: Bool
        }
        func walkNormal(_ p: Vec) -> SIMD3<Float> {
            let normal = relief.normal(p)
            var lowest: Float = 1, gradient = Vec.zero
            for ramp in aprons {
                let profile = ramp.profile(p)
                if profile.rise < lowest {
                    lowest = profile.rise
                    gradient = profile.gradient
                }
            }
            guard gradient != .zero else { return normal }
            let tilt = gradient*(0.13*normal.y)
            return simd_normalize(normal-SIMD3<Float>(tilt.x,0,tilt.y))
        }
        var walkVertices = [WalkSample:UInt32]()
        var trailVertices = [WalkSample:UInt32]()
        func trailVertex(_ v: TrailStrip.Vertex,_ heading: Vec) -> UInt32 {
            let key = WalkSample(p:v.p,heading:heading,onVerge:false)
            if let i = trailVertices[key] { return i }
            let i = batch.vertex(v.p,relief.normal(v.p.xz),v.uv(heading),light(v.p.xz))
            trailVertices[key] = i
            return i
        }
        func draw(_ a: SIMD3<Float>,_ b: SIMD3<Float>,_ c: SIMD3<Float>,_ slot: Int) {
            if CityMesh.raised(slot) && !shadows.isEmpty {
                // Refine only where the footway passes beneath a colonnade.
                let ab = simd_distance_squared(a,b), bc = simd_distance_squared(b,c), ca = simd_distance_squared(c,a)
                let longest = max(ab,bc,ca)
                if longest>0.25 && shadows.contains(where:{ $0.contains((a.xz+b.xz+c.xz)/3,margin:sqrt(longest)) }) {
                    let (p,q,r) = longest==ab ? (a,b,c) : longest==bc ? (b,c,a) : (c,a,b)
                    let mid = (p+q)*0.5
                    draw(p,mid,r,slot)
                    draw(mid,q,r,slot)
                    return
                }
            }
            if CityMesh.footway(slot) || slot == CityMesh.verge {
                // Where two streets meet, sample the photos along one heading per
                // face so the UV gradient stays at street scale.
                let curb = walks.curb(at:(a.xz+b.xz+c.xz)/3)
                let heading: Vec
                if let curb {
                    heading = RoadAxis.stripHeading(curb.heading)
                } else {
                    let y = projection(b), z = projection(c)
                    heading = y.heading == z.heading ? y.heading : projection(a).heading
                }
                func vertex(_ p: SIMD3<Float>) -> UInt32 {
                    let course = dot(p.xz,heading)
                    let uv: Vec
                    if let curb {
                        let normal = Vec(-curb.heading.y,curb.heading.x)
                        uv = Vec(course,abs(dot(p.xz-curb.origin,normal)))
                    } else {
                        uv = projection(p).uv
                    }
                    let key = WalkSample(p:p,heading:heading,inset:uv.y,onVerge:slot == CityMesh.verge)
                    if let i = walkVertices[key] { return i }
                    let depth = walks.depths(p.xz,onVerge:key.onVerge)
                    let i = batch.walkVertex(p,walkNormal(p.xz),uv,light(p.xz),
                                             lawn:depth.lawn,verge:depth.verge,course:course)
                    walkVertices[key] = i
                    return i
                }
                batch.triangle(slot,vertex(a),vertex(b),vertex(c))
            } else {
                batch.triangle(slot,index(a,-1),index(b,-1),index(c,-1))
            }
        }
        for (i,face) in faces.enumerated() {
            let t = face.triangle
            if trails.contains(i) {
                strip.draw(t.a,t.b,t.c) { x,y,z,heading in
                    if let h = heading {
                        batch.triangle(face.slot,trailVertex(x,h),trailVertex(y,h),trailVertex(z,h))
                    } else {
                        batch.triangle(0,index(x.p,-1),index(y.p,-1),index(z.p,-1))
                    }
                }
                continue
            }
            let slot = face.slot == CityMesh.cycleway ? 1 : face.slot
            let parking = slot==10 || slot==CityMesh.asphaltLot
            if slot==1 || slot==9 || slot==CityMesh.yellowPaint || slot==CityMesh.bikeLane || parking {
                let i = nearest(t.a,parking), j = nearest(t.b,parking), k = nearest(t.c,parking)
                let a = index(t.a,i), b = index(t.b,j), c = index(t.c,k)
                batch.triangle(slot,a,b,c)
                if !parking && (i != j || i != k) {
                    let center = (t.a.xz+t.b.xz+t.c.xz)/3
                    if min(i,j,k)<0 || !axes[i].continues(axes[j],at:center) ||
                        !axes[i].continues(axes[k],at:center) {
                        batch.junction(a,b,c)
                    }
                }
            } else if CityMesh.footway(slot) || slot == CityMesh.verge {
                walks.draw(t) { a,b,c in draw(a,b,c,slot) }
            } else {
                draw(t.a,t.b,t.c,slot)
            }
        }
        let lift = SIMD3<Float>(0,0.13,0)
        for edge in curbs.edges {
            let a = edge.start, b = edge.end
            let normal = simd_normalize(simd_cross(b-a,lift))
            let width = simd_distance(a,b)
            let floorA = relief.height(a.xz), floorB = relief.height(b.xz)
            let riseA = max(0,a.y-floorA), riseB = max(0,b.y-floorB)
            guard max(riseA,riseB)>0.002 else { continue }
            // Soil meets the slab without a second concrete coping. Keep
            // the return closed down to the actual wheel contact surface.
            if walks.bordersGround(a.xz,b.xz) {
                for p in [SIMD3(a.x,floorA,a.z),SIMD3(b.x,floorB,b.z),b,a] {
                    batch.vertex(p,normal,p.xz,light(p.xz))
                }
                batch.quad(0)
                continue
            }
            // At a corner the two ends can project onto different streets.
            // Use the return itself for the short transverse stretch.
            var u = projection(a).uv.x, v = projection(b).uv.x
            if abs(v-u)<0.6*width || abs(v-u)>1.4*width {
                let direction = normalize(b.xz-a.xz)
                u = dot(a.xz,direction)
                v = u+width
            }
            batch.vertex([a.x,floorA,a.z],normal,[u,0],light(a.xz))
            batch.vertex([b.x,floorB,b.z],normal,[v,0],light(b.xz))
            if walks.bordersPath(a.xz,b.xz) || banks.bordersPath(a.xz,b.xz) {
                batch.vertex(b,normal,[v,riseB],light(b.xz))
                batch.vertex(a,normal,[u,riseA],light(a.xz))
                batch.quad(3)
                continue
            }
            // The pavement rings wind clockwise in XZ. The coping slopes
            // back into the footway, leaving the full lane clear.
            let up = SIMD3<Float>(0,1,0), lip = up*(0.018/0.13)
            batch.vertex(b+lip*riseB,normal,[v,0.148],light(b.xz))
            batch.vertex(a+lip*riseA,normal,[u,0.148],light(a.xz))
            batch.quad(3)
            batch.vertex(a+lip*riseA,up,[u,0.148],light(a.xz)*1.3)
            batch.vertex(b+lip*riseB,up,[v,0.148],light(b.xz)*1.3)
            batch.vertex(b-normal*0.16,up,[v,0.308],light(b.xz)*0.78)
            batch.vertex(a-normal*0.16,up,[u,0.308],light(a.xz)*0.78)
            batch.quad(3)
        }
        return batch.mesh()
    }
}
