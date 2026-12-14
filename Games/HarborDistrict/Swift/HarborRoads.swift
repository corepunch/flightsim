import Foundation
import simd

/// Render links describe pavement. Separate navigation cells supply the
/// lane graph, cross-cell routes and patrol circuits.
struct HarborRoads {
    enum Surface: String, Decodable { case street, avenue, bridge }
    struct Section {
        let center, right: Vec
        let height, distance: Float
        let bridge: Bool
    }
    struct Link {
        let id, from, to: String
        let surface: Surface
        let halfWidth: Float
        let sections: [Section]
        let roadway: [Section]
        let low, high: Vec

        func sample(_ metres: Float) -> Section {
            let i = sections.firstIndex { $0.distance >= metres } ?? sections.count-1
            if i == 0 { return sections[0] }
            let a = sections[i-1], b = sections[i]
            let f = min(1,(metres-a.distance)/(b.distance-a.distance))
            return Section(center:a.center+(b.center-a.center)*f,right:normalize(a.right+(b.right-a.right)*f),
                           height:a.height+(b.height-a.height)*f,distance:metres,bridge:a.bridge && b.bridge)
        }

        func projection(_ p: Vec, margin: Float = 0) -> (section:Section, offset:Float)? {
            if any(p .< low-margin) || any(p .> high+margin) { return nil }
            for (a,b) in zip(roadway,roadway.dropFirst()) {
                // A section's lateral axis cuts the swept ribbon at this station.
                let da = dot(p-a.center,Vec(a.right.y,-a.right.x))
                let db = dot(p-b.center,Vec(b.right.y,-b.right.x))
                guard da >= -0.001 && db <= 0.001 && da-db > 0 else { continue }
                let t = clamp(da/(da-db),0,1)
                let center = a.center+(b.center-a.center)*t
                let right = normalize(a.right+(b.right-a.right)*t)
                let offset = dot(p-center,right)
                guard abs(offset) <= halfWidth+margin else { continue }
                return (Section(center:center,right:right,height:a.height+(b.height-a.height)*t,
                                distance:a.distance+(b.distance-a.distance)*t,bridge:a.bridge && b.bridge),offset)
            }
            return nil
        }
    }

    /// One block is a face of the street network. The curb, paving and
    /// pedestrian route are concentric offsets of that face.
    struct Block: Decodable {
        let outline, inner, walk: [Vec]
        let triangles: [[Int]]
        let plantings: [HarborPlanting]
        let furniture: [Fixture]

        struct Fixture: Decodable {
            let kind: HarborStreetFurnishing.Kind
            let center, half: Vec
            let yaw: Float
        }

        func height(at p: Vec) -> Float {
            func contains(_ ring: [Vec]) -> Bool {
                var inside = false, a = ring[ring.count-1]
                for b in ring {
                    if (a.y > p.y) != (b.y > p.y),
                       p.x < a.x+(b.x-a.x)*(p.y-a.y)/(b.y-a.y) {
                        inside.toggle()
                    }
                    a = b
                }
                return inside
            }
            guard contains(outline) else { return 0 }
            return contains(inner) ? HarborPavement.slab : HarborPavement.lip
        }
    }

    private struct Document: Decodable {
        struct Edge: Decodable {
            let id, from, to: String
            let surface: Surface
            let width: Float
            let samples: [[Float]]
        }
        let blocks: [Block]
        let version: Int
        let cells: [Int]
        let walks: [[Vec]], verge: [Vec]
        let nodes: [String:Vec]
        let continuous: [String]
        let links: [Edge]
    }
    private struct TrafficDocument: Decodable {
        struct Edge: Decodable {
            let id, from, to: String
            let width: Float
            let points: [Vec]
        }
        let version, cell: Int
        let nodes: [String:Vec]
        let edges: [Edge]
        let circuits: [[String]]
    }
    private struct TrafficEdge {
        let id, from, to: String
        let width: Float
        let points: [Vec]
        var length: Float { zip(points,points.dropFirst()).reduce(0) { $0+distance($1.0,$1.1) } }
    }
    let blocks: [Block]
    let walks: [[Vec]], verge: [Vec]
    let links: [Link]
    let circuits: [[Vec]]
    private let trafficNodes: [String:Vec]
    private let trafficEdges: [String:TrafficEdge]
    private let elevated: [Link]
    let low, high: Vec

    static let packaged = Result<Self,Error> {
        let url = try HarborDistrictDefinition.dataDirectory().appendingPathComponent("roads.json")
        return try Self(data:Data(contentsOf:url))
    }

    init(data: Data) throws {
        let doc: Document
        do { doc = try JSONDecoder().decode(Document.self,from:data) }
        catch { throw CocoaError(.fileReadCorruptFile) }
        let directory = try HarborDistrictDefinition.dataDirectory().appendingPathComponent("Traffic")
        var traffic = [Int:Data]()
        for cell in doc.cells {
            let url = directory.appendingPathComponent("nodes\(cell).json")
            traffic[cell] = try Data(contentsOf:url)
        }
        try self.init(document:doc,trafficCells:traffic)
    }

    init(data: Data, trafficCells: [Int:Data]) throws {
        let doc: Document
        do { doc = try JSONDecoder().decode(Document.self,from:data) }
        catch { throw CocoaError(.fileReadCorruptFile) }
        try self.init(document:doc,trafficCells:trafficCells)
    }

    private init(document doc: Document, trafficCells: [Int:Data]) throws {
        let invalid = CocoaError(.fileReadCorruptFile)
        walks = doc.walks
        verge = doc.verge
        blocks = doc.blocks
        guard doc.version == 2, !blocks.isEmpty, !doc.cells.isEmpty,
              walks.allSatisfy({ path in
                  path.count >= 2 && zip(path,path.dropFirst()).allSatisfy { distance($0,$1) > 0.01 }
              }),
              Set(doc.cells).count == doc.cells.count,
              Set(trafficCells.keys) == Set(doc.cells),
              blocks.allSatisfy({ block in
                  let n = block.outline.count
                  return n >= 3 && block.inner.count == n && block.walk.count >= 3 &&
                      block.triangles.count == n-2 && block.triangles.allSatisfy {
                          $0.count == 3 && $0.allSatisfy { (0..<n).contains($0) }
                      } && block.furniture.allSatisfy { simd_reduce_min($0.half) > 0 }
              }), !doc.links.isEmpty,
              Set(doc.links.map(\.id)).count == doc.links.count else { throw invalid }
        for node in doc.continuous {
            guard doc.links.filter({ $0.from == node || $0.to == node }).count == 2 else { throw invalid }
        }
        var degree = [String:Int]()
        for edge in doc.links {
            degree[edge.from,default:0] += 1
            degree[edge.to,default:0] += 1
        }
        links = try doc.links.map { edge in
            guard !edge.id.isEmpty, !edge.id.hasPrefix("-"), edge.from != edge.to,
                  (6...16).contains(edge.width), edge.samples.count >= 4,
                  edge.samples.allSatisfy({ $0.count == 4 && ($0[3] == 0 || $0[3] == 1) })
            else { throw invalid }
            let points = edge.samples.map { Vec($0[0],$0[1]) }
            guard points.first == doc.nodes[edge.from], points.last == doc.nodes[edge.to] else { throw invalid }
            var sections = [Section]()
            var metres: Float = 0
            var low = points[0], high = low
            for (i,p) in points.enumerated() {
                let prev = points[max(0,i-1)], next = points[min(i+1,points.count-1)]
                guard distance(prev,next) > 0.01 else { throw invalid }
                if i > 0 {
                    let step = distance(prev,p)
                    guard step > 0.01, abs(edge.samples[i][2]-edge.samples[i-1][2]) < step*0.12 else { throw invalid }
                    metres += step
                }
                let tangent = normalize(next-prev)
                sections.append(Section(center:p,right:Vec(-tangent.y,tangent.x),height:edge.samples[i][2],
                                        distance:metres,bridge:edge.samples[i][3] == 1))
                low = simd_min(low,p)
                high = simd_max(high,p)
            }
            let half = edge.width/2
            // A through road keeps its paving where bridge and land meet.
            func terminal(_ name: String) -> Bool {
                guard degree[name] == 1, let point = doc.nodes[name],
                      let cell = doc.cells.first(where:{ id in Self.cellBounds(id).map { Self.contains(point,in:$0) } ?? false }),
                      let bounds = Self.cellBounds(cell) else { return false }
                return abs(point.x-bounds.low.x) < 0.01 || abs(point.x-bounds.high.x) < 0.01 ||
                       abs(point.y-bounds.low.y) < 0.01 || abs(point.y-bounds.high.y) < 0.01
            }
            let start: Float = doc.continuous.contains(edge.from) || terminal(edge.from) ? 0 : 6
            let end = metres - (doc.continuous.contains(edge.to) || terminal(edge.to) ? 0 : 6)
            let roadway = sections.filter { $0.distance >= start && $0.distance <= end }
            guard roadway.count >= 2, (edge.surface == .bridge) == roadway.contains(where:\.bridge)
            else { throw invalid }
            return Link(id:edge.id,from:edge.from,to:edge.to,surface:edge.surface,halfWidth:half,
                        sections:sections,roadway:roadway,low:low-half,high:high+half)
        }
        let bounds = doc.cells.compactMap(Self.cellBounds)
        guard bounds.count == doc.cells.count else { throw invalid }
        low = bounds.dropFirst().reduce(bounds[0].low) { simd_min($0,$1.low) }
        high = bounds.dropFirst().reduce(bounds[0].high) { simd_max($0,$1.high) }
        elevated = links.filter { $0.surface != .street }
        let traffic = try Self.trafficGraph(cells:doc.cells,data:trafficCells)
        circuits = traffic.circuits
        trafficNodes = traffic.nodes
        trafficEdges = traffic.edges
    }

    private static func cellBounds(_ cell: Int) -> (low:Vec,high:Vec)? {
        guard (0..<64).contains(cell) else { return nil }
        let column = cell%8, row = cell/8
        let low = Vec(Float(column-4)*750,Float(row-3)*750-375)
        return (low,low+750)
    }

    private static func contains(_ point: Vec, in bounds: (low:Vec,high:Vec), margin: Float = 0) -> Bool {
        point.x >= bounds.low.x-margin && point.x <= bounds.high.x+margin &&
        point.y >= bounds.low.y-margin && point.y <= bounds.high.y+margin
    }

    private static func trafficGraph(cells: [Int], data: [Int:Data]) throws
        -> (circuits:[[Vec]],nodes:[String:Vec],edges:[String:TrafficEdge]) {
        let invalid = CocoaError(.fileReadCorruptFile)
        guard Set(data.keys) == Set(cells) else { throw invalid }
        var nodes = [String:Vec](), nodeCells = [String:Int]()
        var edges = [String:TrafficEdge](), edgeCells = [String:Int](), circuitDefinitions = [[String]]()
        for cell in cells {
            guard let bounds = cellBounds(cell), let bytes = data[cell] else { throw invalid }
            let source: TrafficDocument
            do { source = try JSONDecoder().decode(TrafficDocument.self,from:bytes) }
            catch { throw invalid }
            guard source.version == 1, source.cell == cell, !source.nodes.isEmpty,
                  !source.edges.isEmpty,
                  source.nodes.allSatisfy({ key,point in
                      !key.isEmpty && point.x.isFinite && point.y.isFinite &&
                      point.x >= bounds.low.x-0.01 && point.x <= bounds.high.x+0.01 &&
                      point.y >= bounds.low.y-0.01 && point.y <= bounds.high.y+0.01
                  }) else { throw invalid }
            for (name,point) in source.nodes {
                guard nodes[name] == nil else { throw invalid }
                nodes[name] = point
                nodeCells[name] = cell
            }
            for edge in source.edges {
                guard !edge.id.isEmpty, !edge.id.hasPrefix("-"), edge.from != edge.to,
                      edges[edge.id] == nil, source.nodes[edge.from] != nil,
                      (6...16).contains(edge.width), edge.points.count >= 2,
                      edge.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
                      distance(edge.points[0],source.nodes[edge.from]!) < 0.01,
                      zip(edge.points,edge.points.dropFirst()).allSatisfy({ distance($0,$1) > 0.01 })
                else { throw invalid }
                edges[edge.id] = TrafficEdge(id:edge.id,from:edge.from,to:edge.to,width:edge.width,points:edge.points)
                edgeCells[edge.id] = cell
            }
            circuitDefinitions += source.circuits
        }
        for (id,edge) in edges {
            guard let from = nodes[edge.from],let to = nodes[edge.to],
                  let fromBounds = cellBounds(edgeCells[id]!),
                  let toCell = nodeCells[edge.to],let toBounds = cellBounds(toCell),
                  distance(edge.points[0],from) < 0.01,distance(edge.points.last!,to) < 0.01 else { throw invalid }
            let low = simd_min(fromBounds.low,toBounds.low), high = simd_max(fromBounds.high,toBounds.high)
            guard edge.points.allSatisfy({ contains($0,in:(low,high),margin:6) }) else { throw invalid }
        }

        func lane(_ edge: TrafficEdge, reverse: Bool, trimStart: Float, trimEnd: Float) -> [Vec] {
            let path = reverse ? Array(edge.points.reversed()) : edge.points
            let offset = min(HarborDistrictDefinition.laneOffset,edge.width*0.49)
            let shifted = path.indices.map { i -> Vec in
                let prev = path[max(0,i-1)], next = path[min(path.count-1,i+1)]
                let tangent = normalize(next-prev)
                return path[i]+Vec(-tangent.y,tangent.x)*offset
            }
            let spans = zip(shifted,shifted.dropFirst()).map { distance($0,$1) }
            let total = spans.reduce(0,+)
            guard total > trimStart+trimEnd else { return [] }
            func point(_ station: Float) -> Vec {
                var remaining = station
                for (i,span) in spans.enumerated() {
                    if remaining <= span { return shifted[i]+(shifted[i+1]-shifted[i])*(remaining/span) }
                    remaining -= span
                }
                return shifted.last!
            }
            var result = [point(trimStart)]
            var accumulated: Float = 0
            for i in spans.indices {
                accumulated += spans[i]
                if accumulated > trimStart && accumulated < total-trimEnd { result.append(shifted[i+1]) }
            }
            result.append(point(total-trimEnd))
            return result
        }

        guard !circuitDefinitions.isEmpty else { throw invalid }
        let circuits = try circuitDefinitions.map { ids in
            guard ids.count >= 2 else { throw invalid }
            var legs = [(start:String,end:String,points:[Vec])]()
            for id in ids {
                let reverse = id.hasPrefix("-")
                let name = reverse ? String(id.dropFirst()) : id
                guard let edge = edges[name] else { throw invalid }
                let startNode = reverse ? edge.to : edge.from
                let endNode = reverse ? edge.from : edge.to
                let market = HarborCircle.market.center
                let trimStart: Float = distance(nodes[startNode]!,market) < 0.1 ? 13 : 8.5
                let trimEnd: Float = distance(nodes[endNode]!,market) < 0.1 ? 13 : 8.5
                let path = lane(edge,reverse:reverse,trimStart:trimStart,trimEnd:trimEnd)
                guard path.count >= 2 else { throw invalid }
                legs.append((reverse ? edge.to : edge.from,reverse ? edge.from : edge.to,path))
            }
            var path = [Vec]()
            for (i,leg) in legs.enumerated() {
                let next = legs[(i+1)%legs.count]
                guard leg.end == next.start else { throw invalid }
                path += leg.points
                let a = leg.points.last!, b = next.points[0]
                let island = HarborCircle.market
                if nodes[leg.end] == island.center && dot(a-island.center,b-island.center) < 0 {
                    // A through movement must skirt the central island on
                    // the right, with a tangent entry and exit.
                    let direction = normalize(b-a), right = Vec(-direction.y,direction.x)
                    for j in 1..<24 {
                        let t = Float(j)/24
                        let p = a+(b-a)*t
                        let blend = sin(.pi*t)
                        let shift = island.island+2.6-dot(p-island.center,right)
                        path.append(p+right*(shift*blend*blend))
                    }
                    continue
                }
                let run = distance(a,b)*0.46
                let u = normalize(a-leg.points[leg.points.count-2])*run
                let v = normalize(next.points[1]-b)*run
                for j in 1..<10 {
                    let t = Float(j)/10, s = 1-t
                    let left = a*(s*s*s)+(a+u)*(3*s*s*t)
                    let right = (b-v)*(3*s*t*t)+b*(t*t*t)
                    path.append(left+right)
                }
            }
            return path
        }
        return (circuits,nodes,edges)
    }

    /// Returns an untrimmed centerline through the authored traffic network.
    /// The route lookup keeps cell-to-cell connectivity available to tools and missions.
    func trafficPath(from start: String, to destination: String) -> [Vec]? {
        guard trafficNodes[start] != nil, trafficNodes[destination] != nil else { return nil }
        if start == destination { return [trafficNodes[start]!] }
        var costs = [start:Float(0)]
        var previous = [String:(node:String,edge:TrafficEdge,reverse:Bool)]()
        var pending: Set<String> = [start]
        var settled = Set<String>()
        while !pending.isEmpty {
            guard let node = pending.min(by:{ costs[$0,default:.infinity] < costs[$1,default:.infinity] }) else { break }
            pending.remove(node)
            if node == destination { break }
            settled.insert(node)
            for edge in trafficEdges.values {
                let next: String, reverse: Bool
                if edge.from == node { next = edge.to; reverse = false }
                else if edge.to == node { next = edge.from; reverse = true }
                else { continue }
                guard !settled.contains(next) else { continue }
                let candidate = costs[node,default:.infinity]+edge.length
                if candidate < costs[next,default:.infinity] {
                    costs[next] = candidate
                    previous[next] = (node,edge,reverse)
                    pending.insert(next)
                }
            }
        }
        guard costs[destination] != nil else { return nil }
        var legs = [(TrafficEdge,Bool)](), cursor = destination
        while cursor != start {
            guard let step = previous[cursor] else { return nil }
            legs.append((step.edge,step.reverse))
            cursor = step.node
        }
        legs.reverse()
        var result = [Vec]()
        for (edge,reverse) in legs {
            let points = reverse ? Array(edge.points.reversed()) : edge.points
            if result.last == points.first { result += points.dropFirst() }
            else { result += points }
        }
        return result
    }



    func surface(at p: Vec, inset: Float = 0) -> Section? {
        for link in elevated {
            if let hit = link.projection(p), abs(hit.offset) <= link.halfWidth-inset { return hit.section }
        }
        return nil
    }

    func hitsRail(_ p: Vec, radius: Float) -> Bool {
        for link in elevated where link.surface == .bridge {
            if let hit = link.projection(p,margin:radius), hit.section.bridge,
               abs(abs(hit.offset)-(link.halfWidth-0.18)) < radius+0.08 { return true }
        }
        return false
    }

    func overlaps(_ hull: WaterFootprint) -> Bool {
        for link in elevated where link.surface == .bridge {
            let reach = length(hull.half)
            if any(hull.center .< link.low-reach) || any(hull.center .> link.high+reach) { continue }
            for (a,b) in zip(link.roadway,link.roadway.dropFirst()) {
                let span = WaterFootprint((a.center+b.center)/2,yaw:bearing(b.center-a.center),
                                          half:[link.halfWidth,distance(a.center,b.center)/2])
                if hull.overlaps(span) { return true }
            }
        }
        return false
    }
}
