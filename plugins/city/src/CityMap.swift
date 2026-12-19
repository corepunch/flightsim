import Foundation
import simd

/// The game chooses one survey before the process caches meshes and materials.
struct CityResources {
    let directory: URL
    let dataDirectories: [URL]
    let garages: [LCGarage]

    private(set) static var selected: Result<CityResources,Error> = .failure(CocoaError(.fileNoSuchFile))

    static var current: CityResources {
        guard case .success(let resources) = selected else {
            preconditionFailure("Select the city survey before loading scenery")
        }
        return resources
    }

    func select() throws {
        if case .success(let current) = Self.selected {
            guard current.directory == directory, current.dataDirectories == dataDirectories
            else { throw CocoaError(.fileReadInvalidFileName) }
            return
        }
        Self.selected = .success(self)
    }
}

/// Regional plans and physical surfaces share a metric frame.
final class CityMap {
    static let packaged = Result<CityMap,Error> {
        let directory = try CityResources.selected.get().directory
        func read(_ name: String) throws -> Data {
            try Data(contentsOf:directory.appendingPathComponent(name),options:.mappedIfSafe)
        }
        let terrain = try TerrainPlan(data:read("terrain.plan"))
        return try CityMap(data:read("world.bin"),routes:CityRoutes.load(directory,limit:terrain.high),
                            solids:read("buildings.bin"),archive:terrain,architecture:RegionalPlans(data:read("buildings.plan")),
                            traffic:TrafficRules(read("traffic.bin")),
                            elevatedRail:ElevatedRail.load(directory,low:terrain.low,high:terrain.high))
    }
    static let shared = try! packaged.get()
    let routes: CityRoutes
    let archive: TerrainPlan
    let architecture: RegionalPlans
    let traffic: TrafficRules
    let elevatedRail: ElevatedRail?
    var low: Vec { archive.low }
    var high: Vec { archive.high }
    let buildings: [Building]
    let decks: [CityTriangle]
    private let bridges: [Int:[BridgeSpan]]
    let fixtures: [Fixture]
    private let rails: [Rail]
    private var roadside = [Int:[Int]]()
    private var cables = [Int:[SignalWire]]()
    private struct Block {
        var buildings = [Int]()
        var decks = [Int]()
        var rails = [Int]()
        var fixtures = [Int]()
    }
    private var grid = [SIMD2<Int>:Block]()

    struct Building {
        let points: [Vec]
        let ends: [Int]
        let bottom, top: Float
        let low, high: Vec

        func blocks(_ p: Vec, radius: Float) -> Bool {
            guard all(p .>= low-radius), all(p .<= high+radius) else { return false }
            var inside = false, start = 0
            for end in ends {
                var a = points[end-1]
                for i in start..<end {
                    let b = points[i], edge = b-a
                    let t = clamp(dot(p-a,edge)/max(0.000001,dot(edge,edge)),0,1)
                    if simd_length_squared(p-(a+edge*t)) <= radius*radius { return true }
                    if (a.y > p.y) != (b.y > p.y) && p.x < a.x+edge.x*(p.y-a.y)/edge.y {
                        inside.toggle()
                    }
                    a = b
                }
                start = end
            }
            return inside
        }
    }

    struct Fixture {
        enum Kind: Int { case lamp, bin, bench, hydrant, meter, news, tree, post, stop, phone, palm, bollard, shelter }
        let kind: Kind
        let lamp: LampStyle
        var treeModel: Int = 0
        var seat: Seat?
        var canopy: Vec?
        struct Seat {
            enum Finish: UInt8 { case wood, stone, concrete }
            let finish: Finish
            let backrest: Bool
        }
        let position: SIMD3<Float>
        let yaw: Float
        let scale: Float
        var center: Vec { Vec(position.x,position.z) }
        var halfSize: Vec {
            if let canopy { return [canopy.x/2,0.06] }
            let reaches: [Vec] = [[0.13,0.13],[0.29,0.29],[0.94,0.32],[0.21,0.21],
                                  [0.13,0.13],[0.36,0.32],[0.25,0.25],[0.06,0.06],[0.13,0.13],[0.35,0.28],[0.25,0.25],[0.10,0.10]]
            return reaches[kind.rawValue]*scale
        }
        func blocks(_ p: Vec, radius: Float) -> Bool {
            let delta = p-center
            let local = Vec(dot(delta,[cos(yaw),-sin(yaw)]),dot(delta,[sin(yaw),cos(yaw)]))
            return length(simd_max(.zero,simd_abs(local)-halfSize)) <= radius
        }
    }

    private struct Rail {
        let a,b: SIMD3<Float>
        enum Style: UInt8 { case deck, beam, concrete, bridge }
        let style: Style
        func draw(_ batch: CityBatch) {
            let up = SIMD3<Float>(0,1,0)
            switch style {
            case .deck: break
            case .concrete:
                batch.member(a+up*0.17,b+up*0.17,0.24,8)
                batch.member(a+up*0.53,b+up*0.53,0.15,8)
                batch.member(a+up*0.76,b+up*0.76,0.10,8)
            case .beam,.bridge:
                let h: Float = style == .beam ? 0.62 : 0.92
                batch.member(a-up*0.15,a+up*h,0.065,11)
                batch.member(a+up*h,b+up*h,0.083,7)
                let lower = up*(style == .beam ? h-0.16 : 0.47)
                batch.member(a+lower,b+lower,0.074,7)
            }
        }
        var start: Vec { Vec(a.x,a.z) }
        var end: Vec { Vec(b.x,b.z) }
        var radius: Float { style == .concrete ? 0.24 : 0.14 }

        func projection(_ p: Vec) -> Float {
            let d = end-start
            return clamp(dot(p-start,d)/max(dot(d,d),0.0001),0,1)
        }

        func blocks(_ p: Vec, radius: Float, y: Float) -> Bool {
            let t = projection(p)
            return abs(a.y+(b.y-a.y)*t-y)<1.25 && distance(start+(end-start)*t,p)<radius+self.radius
        }
    }

    private static func cell(_ p: Vec) -> SIMD2<Int> {
        SIMD2(Int(floor(p.x/50)),Int(floor(p.y/50)))
    }

    init(data: Data, routes: CityRoutes, solids: Data, archive: TerrainPlan, architecture: RegionalPlans,
         traffic: TrafficRules, elevatedRail: ElevatedRail? = nil) throws {
        self.routes = routes
        self.traffic = traffic
        self.elevatedRail = elevatedRail
        self.archive = archive
        self.architecture = architecture
        var reader = MeshReader(data:solids)
        var region = MeshReader(data:data)
        let invalid = CocoaError(.fileReadCorruptFile)
        let version = try region.read(UInt32.self)
        let variants = version == 0x364c4956
        let surveyed = variants || version == 0x354c4956
        guard archive.low == architecture.low,
              try reader.read(UInt32.self)==0x32444c42, surveyed || version==0x344c4956 else { throw invalid }
        let count = try Int(reader.read(UInt32.self)), spans = try Int(region.read(UInt32.self))
        let props = try Int(region.read(UInt32.self))
        guard count>0, max(count,spans)<100000 else { throw invalid }
        var rows = [Building]()
        rows.reserveCapacity(count)
        for _ in 0..<count {
            let base = try reader.read(Float.self), crest = try reader.read(Float.self)
            let loops = try Int(reader.read(UInt16.self))
            guard loops>0, base.isFinite, crest.isFinite, crest>base else { throw invalid }
            var points = [Vec](), ends = [Int]()
            var lower = archive.high, upper = archive.low
            for _ in 0..<loops {
                let n = try Int(reader.read(UInt16.self))
                guard n >= 3 else { throw invalid }
                for _ in 0..<n {
                    let p = try reader.read(Vec.self)
                    guard all(p .>= archive.low), all(p .<= archive.high) else { throw invalid }
                    lower = simd_min(lower,p)
                    upper = simd_max(upper,p)
                    points.append(p)
                }
                ends.append(points.count)
            }
            rows.append(Building(points:points,ends:ends,bottom:base,top:crest,low:lower,high:upper))
        }
        guard reader.offset == solids.count else { throw invalid }
        reader = region
        var byCell = [Int:[BridgeSpan]](), surfaces = [CityTriangle](), barriers = [Rail]()
        for _ in 0..<spans {
            for span in try BridgeSpan.route(&reader) {
                let cell = archive.cell(span.start.center)
                byCell[archive.grid.key(cell.x,cell.y),default:[]].append(span)
                surfaces.append(contentsOf:span.deck)
                if let support = span.support { rows.append(support) }
                if span.guarded {
                    for side in [-span.width/2,span.width/2] {
                        barriers.append(Rail(a:span.start.point(side),b:span.end.point(side),style:.deck))
                    }
                }
            }
        }
        if let elevatedRail { rows.append(contentsOf:elevatedRail.columns) }
        // The survey hull ends at the upper wall. Match the display plinth
        // only up to the first storey, including its two exposed ends.
        for key in 0..<archive.grid.count {
            for plan in try architecture.plans(key) {
                for wall in plan.walls {
                    let depth = wall.shopProjection(plan)
                    guard depth>0 else { continue }
                    let a = wall.start, b = a+wall.along*wall.width
                    let step = Vec(wall.along.y,-wall.along.x)*depth
                    let low = simd_min(a,b)+simd_min(step,.zero)
                    let high = simd_max(a,b)+simd_max(step,.zero)
                    rows.append(Building(points:[a,b,b+step,a+step],ends:[4],
                                         bottom:wall.base,top:plan.floorBase(1),low:low,high:high))
                }
            }
        }
        buildings = rows
        decks = surfaces
        bridges = byCell
        guard props <= (data.count-reader.offset)/(surveyed ? 25 : 24) else { throw invalid }
        fixtures = try (0..<props).map { _ in
            guard let kind = try Fixture.Kind(rawValue:Int(reader.read(UInt32.self))) else { throw invalid }
            let point = try reader.point(), yaw = try reader.read(Float.self), scale = try reader.read(Float.self)
            guard (kind == .tree ? (0.01...12) : (0.5...4)).contains(scale), yaw.isFinite else { throw invalid }
            if kind == .shelter {
                let size = try reader.position()
                guard variants, size.x>=size.y, size.y>0, size.x<100 else { throw invalid }
                return Fixture(kind:kind,lamp:.standard,canopy:size,position:point,yaw:yaw,scale:scale)
            }
            let code = surveyed ? try reader.read(UInt8.self) : 0
            if variants && kind == .bench && code != 0 {
                guard code<8, let finish = Fixture.Seat.Finish(rawValue:code & 3) else { throw invalid }
                let seat = Fixture.Seat(finish:finish,backrest:code & 4 == 0)
                return Fixture(kind:kind,lamp:.standard,seat:seat,position:point,yaw:yaw,scale:scale)
            }
            if variants && kind == .tree {
                guard code < 3 else { throw invalid }
                return Fixture(kind:kind,lamp:.standard,treeModel:Int(code),position:point,yaw:yaw,scale:scale)
            }
            guard let lamp = LampStyle(rawValue:code), kind == .lamp || lamp == .standard else { throw invalid }
            return Fixture(kind:kind,lamp:lamp,position:point,yaw:yaw,scale:scale)
        }
        if surveyed {
            let lines = try Int(reader.read(UInt32.self))
            // Index the complete parapet segments. A surveyed rail can
            // overlap the middle of a long span far from either station.
            var edges = [SIMD2<Int>:[Rail]]()
            for rail in barriers {
                let first = Self.cell(simd_min(rail.start,rail.end)-4)
                let last = Self.cell(simd_max(rail.start,rail.end)+4)
                for x in first.x...last.x {
                    for z in first.y...last.y { edges[[x,z],default:[]].append(rail) }
                }
            }
            for _ in 0..<lines {
                guard let style = Rail.Style(rawValue:try reader.read(UInt8.self)), style != .deck else { throw invalid }
                let n = try reader.short()
                guard n>=2 else { throw invalid }
                var a = try archive.station(&reader)
                for _ in 1..<n {
                    let b = try archive.station(&reader)
                    defer { a = b }
                    guard distance(a.xz,b.xz)<=3.01 else { throw invalid }
                    if distance(a.xz,b.xz)<0.01 { continue }
                    // Raised spans already generate matching parapets and collision.
                    if style == .bridge {
                        let p = (a.xz+b.xz)*0.5
                        if let local = edges[Self.cell(p)], local.contains(where: { edge in
                            let nearest = edge.start+(edge.end-edge.start)*edge.projection(p)
                            return distance(nearest,p)<4
                        }) { continue }
                    }
                    let c = archive.cell(a.xz)
                    roadside[archive.grid.key(c.x,c.y),default:[]].append(barriers.count)
                    barriers.append(Rail(a:a,b:b,style:style))
                }
            }
            let count = try reader.short()
            for _ in 0..<count {
                let wire = try SignalWire(&reader,terrain:archive)
                let c = archive.cell((wire.a.xz+wire.b.xz)/2)
                cables[archive.grid.key(c.x,c.y),default:[]].append(wire)
            }
        }
        rails = barriers
        guard reader.offset == data.count else { throw invalid }
        for (i,b) in buildings.enumerated() { index(b.low,b.high) { $0.buildings.append(i) } }
        for (i,t) in decks.enumerated() { index(t.lower,t.upper) { $0.decks.append(i) } }
        for (i,r) in rails.enumerated() {
            index(simd_min(r.start,r.end)-r.radius,simd_max(r.start,r.end)+r.radius) { $0.rails.append(i) }
        }
        for (i,f) in fixtures.enumerated() {
            let reach = max(1,length(f.halfSize))
            index(f.center-reach,f.center+reach) { $0.fixtures.append(i) }
        }
    }

    private func index(_ low: Vec,_ high: Vec, append: (inout Block) -> Void) {
        let first = Self.cell(low), last = Self.cell(high)
        for x in first.x...last.x {
            for z in first.y...last.y { append(&grid[[x,z],default:Block()]) }
        }
    }

    func bridgeGeometry(_ key: Int) -> CityMesh? {
        guard bridges[key] != nil || roadside[key] != nil || cables[key] != nil else { return nil }
        let batch = CityBatch()
        for span in bridges[key] ?? [] { span.draw(batch) }
        for i in roadside[key] ?? [] { rails[i].draw(batch) }
        for wire in cables[key] ?? [] { wire.draw(batch) }
        return batch.mesh()
    }

    func bed(_ p: Vec) -> Float { archive.bed(p) }

    func deck(_ p: Vec) -> Float? {
        guard let block = grid[Self.cell(p)] else { return nil }
        var best: Float?
        for i in block.decks {
            if let h = decks[i].height(at:p) { best = max(best ?? h,h) }
        }
        return best
    }

    /// Keep a traveler at the nearest level when two roads cross.
    func surface(_ p: Vec, from previous: Float?) -> Float {
        let ground = bed(p)
        guard let bridge = deck(p) else { return ground }
        let reference = previous ?? ground
        return abs(bridge-reference) <= abs(ground-reference)+0.4 ? bridge : ground
    }

    func contains(_ p: Vec, margin: Float) -> Bool {
        all(p .>= low+margin) && all(p .<= high-margin)
    }

    /// Plans are stored by footprint centroid. A long facade can be several
    /// cells away from it, so use the intersecting solids to bound the search.
    func facadeCells(near point: Vec,radius: Float) -> Set<Int> {
        let low = Self.cell(point-radius), high = Self.cell(point+radius)
        var keys = Set<Int>()
        for x in low.x...high.x {
            for y in low.y...high.y {
                guard let block = grid[[x,y]] else { continue }
                for i in block.buildings {
                    let solid = buildings[i]
                    guard solid.blocks(point,radius:radius+0.02) else { continue }
                    let a = archive.cell(solid.low-3), b = archive.cell(solid.high+3)
                    for z in a.y...b.y {
                        for col in a.x...b.x { keys.insert(archive.grid.key(col,z)) }
                    }
                }
            }
        }
        return keys
    }

    /// Street solids on a single road level. Each ring contributes its
    /// individual walls so courtyards and open concourses remain driveable.
    struct Barrier: Hashable {
        let center, half: Vec
        let yaw: Float
    }

    func barriers(near p: Vec, radius: Float, level: Float, into result: inout Set<Barrier>) {
        func segment(_ a: Vec, _ b: Vec, thickness: Float) {
            let edge = b-a, size = length(edge)
            guard size > 0.001 else { return }
            let t = clamp(dot(p-a,edge)/(size*size),0,1)
            guard distance(a+edge*t,p) < radius+thickness else { return }
            result.insert(Barrier(center:(a+b)*0.5,half:[size/2,thickness],yaw:atan2(-edge.y,edge.x)))
        }
        let first = Self.cell(p-radius), last = Self.cell(p+radius)
        for x in first.x...last.x {
            for z in first.y...last.y {
                guard let block = grid[[x,z]] else { continue }
                for i in block.buildings {
                    let wall = buildings[i]
                    guard level+2 >= wall.bottom, level <= wall.top,
                          all(p .>= wall.low-radius), all(p .<= wall.high+radius) else { continue }
                    var start = 0
                    for end in wall.ends {
                        var a = wall.points[end-1]
                        for j in start..<end {
                            let b = wall.points[j]
                            segment(a,b,thickness:0.035)
                            a = b
                        }
                        start = end
                    }
                }
                for i in block.rails {
                    let rail = rails[i]
                    let y = rail.a.y+(rail.b.y-rail.a.y)*rail.projection(p)
                    if abs(y-level)<1.25 { segment(rail.start,rail.end,thickness:rail.radius) }
                }
                for i in block.fixtures {
                    let f = fixtures[i]
                    if abs(f.position.y-level)<2 && distance(f.center,p)<radius+length(f.halfSize) {
                        result.insert(Barrier(center:f.center,half:f.halfSize,yaw:f.yaw))
                    }
                }
            }
        }
    }

    func blocks(_ p: Vec, radius: Float, altitude: Float = -.infinity, travelHeight: Float? = nil) -> Bool {
        let a = Self.cell(p-radius), b = Self.cell(p+radius)
        for x in a.x...b.x {
            for z in a.y...b.y {
                guard let block = grid[[x,z]] else { continue }
                for i in block.buildings where buildings[i].top+radius > altitude {
                    let building = buildings[i]
                    if altitude.isFinite {
                        if altitude+radius < building.bottom { continue }
                    }
                    guard building.blocks(p,radius:radius) else { continue }
                    if altitude.isFinite { return true }
                    let level = travelHeight ?? bed(p)
                    if level+2 >= building.bottom && level <= building.top { return true }
                }
                if !block.rails.isEmpty || !block.fixtures.isEmpty {
                    let y = travelHeight ?? (altitude.isFinite ? altitude : bed(p))
                    for i in block.rails where rails[i].blocks(p,radius:radius,y:y) { return true }
                    for i in block.fixtures where abs(fixtures[i].position.y-y)<2 {
                        if fixtures[i].blocks(p,radius:radius) { return true }
                    }
                }
            }
        }
        return false
    }
}

/// Metric lane samples support driving feedback without loading road curves.
struct TrafficRules {
    struct Sample {
        let center, tangent: Vec
        let halfWidth: Float
        let direction, limit, lanes: Int
        let restricted: Bool
        let nameIndex: Int

        func wrongWay(velocity: Vec) -> Bool {
            Float(direction)*dot(velocity,tangent) < -1
        }
    }

    private var grid = [SIMD2<Int>:[Sample]]()
    private var names = [String]()

    func name(of road: Sample) -> String { names[road.nameIndex] }
    private static func cell(_ p: Vec) -> SIMD2<Int> {
        SIMD2(Int(floor(p.x/24)),Int(floor(p.y/24)))
    }

    init(_ data: Data) throws {
        var reader = MeshReader(data:data)
        let invalid = CocoaError(.fileReadCorruptFile)
        guard try reader.read(UInt32.self)==0x32465254 else { throw invalid }
        let count = try Int(reader.read(UInt32.self))
        let namesCount = try Int(reader.read(UInt32.self))
        guard count>0, namesCount>0, namesCount<=65536, 12+26*count<=data.count else { throw invalid }
        for _ in 0..<count {
            let rule = try Sample(center:reader.read(Vec.self),tangent:reader.read(Vec.self),
                                  halfWidth:reader.read(Float.self),direction:Int(reader.read(Int8.self)),
                                  limit:Int(reader.read(UInt8.self)),lanes:Int(reader.read(UInt8.self)),
                                  restricted:reader.read(UInt8.self)==1,nameIndex:Int(reader.read(UInt16.self)))
            guard rule.nameIndex<namesCount, length(rule.center)<10000,
                  abs(length(rule.tangent)-1)<0.01, (0.5...10).contains(rule.halfWidth),
                  (-1...1).contains(rule.direction), (1...6).contains(rule.lanes) else { throw invalid }
            grid[Self.cell(rule.center),default:[]].append(rule)
        }
        for _ in 0..<namesCount {
            let length = try Int(reader.read(UInt16.self))
            guard let name = String(data:try reader.take(length),encoding:.utf8) else { throw invalid }
            names.append(name)
        }
        guard reader.offset==data.count else { throw invalid }
    }

    func road(at p: Vec, heading: Vec) -> Sample? {
        let c = Self.cell(p)
        var best: Sample?, score = Float.infinity
        for x in c.x-1...c.x+1 {
            for z in c.y-1...c.y+1 {
                guard let samples = grid[[x,z]] else { continue }
                for rule in samples {
                    let delta = p-rule.center
                    let along = abs(dot(delta,rule.tangent))
                    let side = abs(dot(delta,Vec(-rule.tangent.y,rule.tangent.x)))
                    guard along<=6, side<=rule.halfWidth else { continue }
                    let cost = side+0.15*along+3*(1-abs(dot(heading,rule.tangent)))
                    if cost<score { best = rule; score = cost }
                }
            }
        }
        return best
    }
}

/// All approaches and walkers in a junction read the same simulation clock.
/// The survey gives control locations but no controller timings.
struct SignalCycle: Equatable {
    enum Aspect { case red, amber, green, walk }
    let stages: Int
    let offset, clearance: Float
    static let green: Float = 16
    static let amber: Float = 3
    static let interlock: Float = 3
    static let entry: Float = 7
    private var step: Float { Self.green + Self.amber + Self.interlock }
    private var walkStart: Float { Float(stages)*step }
    var period: Float { walkStart + Self.entry + clearance }

    func aspect(stage: Int, at time: Float) -> Aspect {
        let t = (time+offset).truncatingRemainder(dividingBy:period)
        if stage == -1 { return t >= walkStart && t < walkStart+Self.entry ? .walk : .red }
        let phase = t-Float(stage)*step
        if phase < 0 || phase >= Self.green+Self.amber { return .red }
        return phase < Self.green ? .green : .amber
    }
}

/// Paths sampled from mapped streets and footways in the survey.
struct CityRoutes {
    struct Junction: Decodable {
        struct Stop: Decodable {
            let flow, stage: Int
            let at: Float
        }
        struct Head: Decodable {
            let point, travel: Vec
            let stage: Int
        }
        let heads: [Head]
        let stops: [Stop]
        let walks: [Int]
    }
    struct Gate {
        let at: Float
        let cycle: SignalCycle
        let stage: Int

        func limit(front: Float, speed: Float, time: Float) -> Float? {
            let gap = at-front
            guard gap >= 0 && gap < 45 else { return nil }
            switch cycle.aspect(stage:stage,at:time) {
            case .green, .walk: return nil
            case .amber where gap < speed*speed/(2*3.5): return nil
            default: return max(0,gap-0.4)
            }
        }
    }
    struct Flow: Decodable {
        let points: [Vec]
        let speed, spacing: Float
    }
    let flows: [Flow]
    private(set) var gates = [[Gate]]()
    private(set) var stations = [[Float]]()
    private(set) var crossings = [Int:SignalCycle]()
    private(set) var signals = [(cycle:SignalCycle, heads:[Junction.Head])]()
    let walks: [[Vec]]
    let parked: [SIMD3<Float>]
    let parkedModels: [String]?

    private struct Routes: Decodable {
        let walks: [[Vec]]
        let flows: [Flow]
        let signals: [Junction]
    }
    private struct Parking: Decodable {
        let parked: [SIMD3<Float>]
        let parkedModels: [String]?
    }

    static func load(_ directory: URL,limit: Vec) throws -> CityRoutes {
        let decoder = JSONDecoder()
        let routes = try decoder.decode(Routes.self,from:Data(contentsOf:directory.appendingPathComponent("routes.json")))
        let parking = try decoder.decode(Parking.self,from:Data(contentsOf:directory.appendingPathComponent("activity.json")))
        var paths = CityRoutes(flows:routes.flows,walks:routes.walks,parked:parking.parked,parkedModels:parking.parkedModels)
        guard !paths.walks.isEmpty, !paths.flows.isEmpty,
              paths.flows.allSatisfy({ flow in
                  (1...20).contains(flow.speed) && (12...500).contains(flow.spacing) &&
                  flow.points.count >= 3 && flow.points.allSatisfy { all(simd_abs($0) .< limit) } &&
                  zip(flow.points,flow.points.dropFirst()).allSatisfy { distance($0,$1) > 0.001 }
              }),
              paths.parkedModels == nil || paths.parkedModels?.count == paths.parked.count,
              paths.parked.allSatisfy({ all(simd_abs(Vec($0.x,$0.y)) .< limit) && $0.z.isFinite }),
              paths.walks.allSatisfy({ route in
                  route.count >= 3 && route.allSatisfy({ all(simd_abs($0) .< limit) })
              }) else { throw CocoaError(.fileReadCorruptFile) }
        try paths.bind(routes.signals,limit:limit)
        return paths
    }

    private mutating func bind(_ controls: [Junction], limit: Vec) throws {
        gates = Array(repeating:[],count:flows.count)
        stations = flows.map { flow in
            var metres: [Float] = [0]
            for (p,q) in zip(flow.points,flow.points.dropFirst()) { metres.append(metres.last!+distance(p,q)) }
            return metres
        }
        let invalid = CocoaError(.fileReadCorruptFile)
        for (index,control) in controls.enumerated() {
            guard control.heads.allSatisfy({ head in
                (-1...15).contains(head.stage) && all(simd_abs(head.point) .< limit) && abs(length(head.travel)-1)<0.01
            }) else { throw invalid }
            let stages = max(1,(control.heads.map { $0.stage }.max() ?? 0)+1)
            var longest: Float = 0
            for i in control.walks {
                guard walks.indices.contains(i), walks[i].count%2 == 0, crossings[i] == nil else { throw invalid }
                let leg = walks[i].prefix(walks[i].count/2+1)
                let span = zip(leg,leg.dropFirst()).reduce(Float(0)) { $0+distance($1.0,$1.1) }
                longest = max(longest,span)
            }
            // Allow even the slowest walker entering on the last tick to finish.
            let cycle = SignalCycle(stages:stages,offset:Float(index)*13,clearance:2+longest/1.25)
            for i in control.walks { crossings[i] = cycle }
            for stop in control.stops {
                guard flows.indices.contains(stop.flow), stop.at>0, stop.at<stations[stop.flow].last!,
                      stop.stage>=0, control.heads.contains(where:{ $0.stage == stop.stage }) else { throw invalid }
                gates[stop.flow].append(Gate(at:stop.at,cycle:cycle,stage:stop.stage))
            }
            signals.append((cycle,control.heads))
        }
    }
}

extension CityMap {
    /// Sweep the camera boom against walls, including overhead porch slabs.
    func cameraScale(focus: SIMD3<Float>, boom: SIMD3<Float>) -> Float {
        var scale: Float = 1
        let steps = max(1,Int(ceil(simd_length(boom)*2)))
        for i in 1...steps {
            let t = Float(i)/Float(steps)
            if t >= scale { break }
            let point = focus+boom*t
            let p = Vec(point.x,point.z)
            let touchesDeck = deck(p).map { point.y > $0-0.8 && point.y < $0+0.28 } ?? false
            if touchesDeck || blocks(p,radius:0.28,altitude:point.y) || bed(p) > point.y-0.28 {
                scale = max(0.1,t-1/Float(steps))
                break
            }
        }
        return scale
    }

    func canFly(at position: Vec, height: Float) -> Bool {
        let ground = bed(position)
        if let deck = deck(position), abs(deck-height)<1.9 { return false }
        return contains(position,margin:1.3) && height >= max(0,ground) &&
        (height > 0 || ground >= 0) && !blocks(position,radius:1.3,altitude:height)
    }
}
