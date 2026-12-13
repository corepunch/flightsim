import simd

extension Lot {
    enum Era { case promenade, mixed, historic }
    // Measure to the nearest edge of the footprint. Stagger the transition
    // by parcel so the same street can include a later infill building.
    var era: Era {
        if inlandDistance <= 40 { return .promenade }
        if inlandDistance <= 50 + Float(transform.seed % 4)*5 || arc != nil { return .mixed }
        return .historic
    }
}

/// Resolve the massing and all four elevations once per placement. The roof,
/// floor bands, openings and both detail levels use the same local dimensions.
struct BuildingPlan {
    let lot: Lot
    let height, groundTop, podium: Float
    let upperSize, crown: Vec
    let photos: [PhotoFacade]
    let profile: PhotoFacade.UpperProfile?
    let walkIn: GroundFloor?
    var stepped: Bool { podium < height }
    var floorCount: Int { max(1, Int(round((podium - groundTop) / 2.55))) }
    var hasBand: Bool { profile == nil && !photos.contains { $0.entry.span == .full } }
    let era: Lot.Era
    var traditional: Bool {
        era == .historic || (lot.business?.sign == nil && (lot.kind == .terrace || lot.style == 0 || lot.style == 4))
    }
    var runoff: Float {
        switch era {
        case .promenade: return 0.18
        case .mixed: return traditional ? 0.74 : 0.39
        case .historic: return 0.91
        }
    }

    init(_ lot: Lot, catalog: [PhotoFacade]) {
        self.lot = lot
        era = lot.era
        let seed = lot.transform.seed
        let h = max(3.1, lot.height)
        let setback = h > 17 && (seed % 4 == 0 || seed % 7 == 2)
        height = h
        let standard = min(3.4, h)
        podium = setback ? max(9.4, h * 0.65) : h
        photos = PhotoFacade.matching(catalog, lot: lot, podium: podium, low: standard)
        walkIn = GroundFloor(lot)
        let mixed = photos.count < 4 && photos.contains { $0.entry.span == .full }
        groundTop =
            mixed && walkIn == nil && lot.southPorch == nil
            ? Self.floorBreak(photos, podium: podium, standard: standard) : standard
        profile = PhotoFacade.profile(for: photos, height: podium - groundTop)
        upperSize = lot.size + Vec(repeating: 2 * (profile?.overhang ?? 0))
        crown = setback ? lot.size * 0.73 : upperSize
    }

    /// Where a full-height photograph meets a generated wall, put the slab
    /// between measured rows. A slab cutting a window would join two floors.
    private static func floorBreak(_ photos: [PhotoFacade], podium: Float, standard: Float) -> Float {
        var windows = [ClosedRange<Float>]()
        for photo in photos where photo.entry.span == .full {
            for cut in photo.entry.details where cut.isWindow {
                let span = podium - 0.105
                windows.append((podium - span * cut.rect[3])...(podium - span * cut.rect[1]))
            }
        }
        guard windows.contains(where: { $0.contains(standard) }) else { return standard }
        var head: Float = 0
        var gaps = [Float]()
        for window in windows.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let level = (head + window.lowerBound) / 2
            if head > 0 && window.lowerBound - head >= 0.10 && level >= 2.2 && level <= podium - 2.2 {
                gaps.append(level)
            }
            head = max(head, window.upperBound)
        }
        return gaps.min { abs($0 - standard) < abs($1 - standard) } ?? standard
    }

    struct Elevation {
        let side: Int
        let photo: PhotoFacade?
        let entrance, mural, shop, ground, upper: Bool
    }

    func elevation(_ side: Int) -> Elevation {
        let photo = photos.first { $0.entry.side == side }
        let entrance = lot.southPorch != nil && side < 2
        let plain = photo?.ground != true && !entrance && walkIn?.side != side
        let mural = plain && lot.transform.muralSide == side
        let ground = plain && !mural
        return Elevation(
            side: side, photo: photo, entrance: entrance, mural: mural,
            shop: ground && lot.business?.signSides.contains(side) == true,
            ground: ground, upper: photo?.upper != true)
    }
}

/// One opening in the wall frame, in metres. The same record drives rooms
/// and glazing for regular floors and for measured openings on a photograph.
struct WindowBay {
    static let projection: Float = 0.15
    static let thickness: Float = 0.10
    typealias V = SIMD3<Float>
    let side: Int
    let offset, center, half, sill, head: Float
    let floor, ceiling, pitch, depth: Float
    let exposure: Vec
    var display = false
    static func outward(_ side: Int) -> V {
        [V(0, 0, 1), V(1, 0, 0), V(0, 0, -1), V(-1, 0, 0)][side]
    }
    var normal: V { Self.outward(side) }
    var axis: V { [normal.z, 0, -normal.x] }
    var light: Float { (exposure.x + exposure.y) / 2 }
    func point(_ x: Float, _ y: Float, _ depth: Float = 0) -> V {
        axis * x + V(0, y, 0) + normal * (offset - depth)
    }
}

extension BuildingPlan {
    struct Pattern {
        let pitch, width, height, recess: Float
        var lights: Int
        var transom: Float
        let dividedUpperSash: Bool
        let lightFrame: Bool

        init(_ kind: LotKind) {
            switch kind {
            case .terrace: self.init(2.40, 0.51, 0.68, 0.16, 1, 0.51, true)
            case .commercial: self.init(3.00, 0.65, 0.61, 0.18, 2, 0.74, false)
            case .warehouse: self.init(4.15, 0.76, 0.54, 0.21, 4, 0.50, false)
            case .office: self.init(4.50, 0.83, 0.72, 0.13, 3, 0, false)
            case .civic: self.init(2.70, 0.52, 0.73, 0.22, 2, 0.78, true)
            case .apartment: self.init(3.40, 0.69, 0.59, 0.17, 3, 0, true)
            }
        }

        init(_ p: Float, _ w: Float, _ h: Float, _ d: Float, _ count: Int, _ rail: Float, _ pale: Bool,
             dividedUpperSash: Bool = false) {
            self.dividedUpperSash = dividedUpperSash
            pitch = p
            width = w
            height = h
            recess = d
            lights = count
            transom = rail
            lightFrame = pale
        }
    }

    struct Floor {
        let bottom, top, sill, head, skin: Float
        let walkIn: Bool
        let firstIndex: Int
        let pattern: Pattern
        let windows: [WindowBay]
    }

    // Fit each run independently so a change of wall direction lands on
    // a solid pier even when the shop and upper floors use different pitches.
    static let pierHalf: Float = 0.40
    private func openings(side: Int, width: Float, pattern p: Pattern, shop: Bool) -> [(center: Float, pitch: Float, half: Float)] {
        let extent = shop ? min(9.8,width-0.8)/2 : width/2
        var cuts = [-extent,extent]
        if let joint = lot.arc?.junction(side:side), abs(joint) < extent {
            cuts.insert(joint,at:1)
        }
        var result = [(Float,Float,Float)]()
        for (start,end) in zip(cuts,cuts.dropFirst()) {
            let span = end-start
            let split = cuts.count > 2
            let count = shop && !split ? 3 : max(split ? 1 : 2,Int(round(span/p.pitch)))
            let pitch = span/Float(count)
            let jamb = split ? Self.pierHalf : (shop ? 0.10 : p.recess+0.075)
            let half = min(pitch*(shop ? 1 : p.width)/2,pitch/2-jamb)
            guard half >= 0.32 else { continue }
            for i in 0..<count {
                result.append((start+(Float(i)+0.5)*pitch,pitch,half))
            }
        }
        return result
    }

    /// Fit a whole number of bays to each course. Resolve adjoining rooms
    /// after the other elevations have supplied their actual openings.
    func floors(
        side: Int, span: Vec, low: Float, upper: Float, ground: Bool, shop: Bool,
        includeUpper: Bool, sky: (Float, Float) -> Float
    ) -> [Floor] {
        let width = side % 2 == 0 ? span.x : span.y
        let offset = (side % 2 == 0 ? span.y : span.x) / 2
        var floors = [Floor]()
        let pattern: Pattern
        if era == .historic {
            pattern = lot.transform.seed.isMultiple(of:2)
                ? Pattern(2.45,0.41,0.61,0.28,2,0.53,true)
                : Pattern(2.72,0.45,0.63,0.26,3,0.49,true,dividedUpperSash:true)
        } else if lot.business?.sign != nil {
            pattern = Pattern(3.15,0.65,0.66,0.16,2,0.56,true)
        } else {
            pattern = traditional ? Pattern(2.55,0.48,0.68,0.23,2,0.52,true) : Pattern(lot.kind)
        }
        let rows = low == podium ? max(1, Int(round((upper - low) / 2.55))) : floorCount
        let step = (upper - low) / Float(rows)
        let start = ground ? -1 : 0
        for row in start..<(includeUpper ? rows : 0) {
            let shopfront = row < 0 && shop
            let p = row < 0 && (!traditional || shopfront || (self.walkIn != nil && era != .historic))
                ? Pattern(3.65, 0.76, 0.65, 0.17, 2, 0.72, false) : pattern
            let y0 = row < 0 ? 0.105 : low + Float(row) * step
            let y1 = row < 0 ? low : y0 + step
            let b = shopfront ? 0.48 : y0 + (y1 - y0) * (1 - p.height) * 0.55
            let t = shopfront ? 2.58 : b + (y1 - y0) * p.height
            let bays = openings(side:side,width:width,pattern:p,shop:shopfront)
            let crossWidth = 2 * offset
            let crossCount = max(2, Int(round(crossWidth / p.pitch)))
            let crossPitch = crossWidth / Float(crossCount)
            let walkIn = row < 0 && self.walkIn != nil
            let skin = walkIn ? GroundFloor.wall : p.recess + 0.065
            var windows = [WindowBay]()
            for (x,pitch,half) in bays {
                let h = (b + t) / 2
                var window = WindowBay(
                    side: side, offset: offset - skin, center: x, half: half, sill: b, head: t,
                    floor: y0 + 0.11, ceiling: y1 - 0.20, pitch: pitch, depth: crossPitch - skin,
                    exposure: [sky(x - half, h), sky(x + half, h)])
                window.display = shopfront
                windows.append(window)
            }
            let firstIndex = row < 0 ? 1013 : row * bays.count + (low == podium ? 719 : 0)
            floors.append(
                Floor(
                    bottom: y0, top: y1, sill: b, head: t, skin: skin, walkIn: walkIn,
                    firstIndex: firstIndex, pattern: p, windows: windows))
        }
        return floors
    }
}

extension BuildingPlan {
    /// Rooms occupy rectangular strips between the perimeter and the core.
    /// Keep the real window on each face, including its own reveal and sill.
    struct Room {
        let front: WindowBay
        let index: Int
        var left, right, depth: Float
        var sideWindow: WindowBay?
        var display: Bool { front.display || sideWindow?.display == true }
        var onLeft: Bool { sideWindow?.side == (front.side + 3) % 4 }

        init(_ bay: WindowBay, index: Int) {
            front = bay
            self.index = index
            left = bay.center - bay.pitch / 2
            right = bay.center + bay.pitch / 2
            depth = min(bay.offset, bay.depth)
        }

        func overlap(_ other: Room) -> Float {
            min(front.head, other.front.head) - max(front.sill, other.front.sill)
        }
    }

    /// Divide the wall at the piers between consecutive windows. Each corner
    /// is owned by its Z-facing elevation, with the X-facing bay as its return.
    /// Work from the actual apertures so measured and regular floors can meet.
    static func planRooms(_ bays: [Room], arc: HarborCornerArc? = nil) -> [Room] {
        let walls = Dictionary(grouping: bays.indices) { bays[$0].front.side }
        var rooms = bays
        var ends = [Int: [Int]]()
        for (side, indices) in walls {
            for i in indices {
                let room = bays[i]
                let bay = room.front
                func divider(_ left: WindowBay, _ right: WindowBay) -> Float {
                    if let joint = arc?.junction(side:side), left.center < joint && right.center > joint {
                        return joint
                    }
                    return (left.center+left.half+right.center-right.half)/2
                }
                let row = indices.filter { room.overlap(bays[$0]) > 0.01 }
                let previous = row.filter { bays[$0].front.center < bay.center }.max {
                    bays[$0].front.center < bays[$1].front.center
                }
                let next = row.filter { bays[$0].front.center > bay.center }.min {
                    bays[$0].front.center < bays[$1].front.center
                }
                if let previous {
                    let neighbor = bays[previous].front
                    rooms[i].left = divider(neighbor,bay)
                } else {
                    ends[side * 2, default: []].append(i)
                }
                if let next {
                    let neighbor = bays[next].front
                    rooms[i].right = divider(bay,neighbor)
                } else {
                    ends[side * 2 + 1, default: []].append(i)
                }
            }
        }

        var returns = Set<Int>()
        for side in [0, 2] {
            for edge in 0...1 {
                let sign: Float = edge == 0 ? -1 : 1
                let adjacent = (side + (edge == 0 ? 3 : 1)) % 4
                let candidates = ends[adjacent * 2 + 1 - edge] ?? []
                for i in ends[side * 2 + edge] ?? [] {
                    let front = rooms[i]
                    guard front.sideWindow == nil,
                        let j = candidates.filter({ !returns.contains($0) }).max(by: {
                            front.overlap(rooms[$0]) < front.overlap(rooms[$1])
                        }), front.overlap(rooms[j]) > 0.01
                    else { continue }
                    let a = front.front
                    let b = rooms[j].front
                    let depth = a.offset + sign * (edge == 0 ? rooms[j].left : rooms[j].right)
                    let width = b.offset - sign * (edge == 0 ? front.right : front.left)
                    // Both panes must fit between the inside corner and the next partition.
                    guard a.offset + sign * b.center >= b.half - 0.001,
                        b.offset - sign * a.center >= a.half - 0.001,
                        depth > 0, width > 0
                    else { continue }
                    if edge == 0 { rooms[i].left = -b.offset } else { rooms[i].right = b.offset }
                    rooms[i].depth = depth
                    rooms[i].sideWindow = b
                    returns.insert(j)

                    // The back walls of this corner bound the neighboring rooms.
                    // Never let one of those rooms extend across the return.
                    for k in walls[side] ?? [] where k != i && front.overlap(rooms[k]) > 0.01 {
                        if rooms[k].sideWindow == nil { rooms[k].depth = min(rooms[k].depth, depth) }
                    }
                    for k in walls[adjacent] ?? [] where k != j && rooms[j].overlap(rooms[k]) > 0.01 {
                        rooms[k].depth = min(rooms[k].depth, width)
                    }
                }
            }
        }
        return rooms.indices.compactMap { returns.contains($0) ? nil : rooms[$0] }
    }
}

extension BuildingPlan {
    /// A room meets the outside along one bay or two adjoining bays.
    /// Only that edge follows the curve. The other walls stay planar.
    struct RoomFootprint {
        let front: [Vec]
        let backLeft, backRight: Vec
        let followsArc: Bool

        func point(_ u: Float, _ depth: Float) -> Vec {
            let f = u*Float(front.count-1)
            let i = min(max(Int(f),0),front.count-2)
            let near = front[i]+(front[i+1]-front[i])*(f-Float(i))
            let far = backLeft+(backRight-backLeft)*u
            return near+(far-near)*depth
        }

        /// Find the first wall reached by a straight bay extending into
        /// the core. Clip every edge of this room to the width of the bay.
        func clearance(from a: Vec, to b: Vec) -> Float {
            let width = distance(a,b)
            let axis = (b-a)/width
            let inward = Vec(axis.y,-axis.x)
            var limit = Float.infinity
            var p = backLeft
            for q in front+[backRight,backLeft] {
                defer { p = q }
                let u = dot(p-a,axis), v = dot(q-a,axis)
                guard max(u,v) > 0.001 && min(u,v) < width-0.001 else { continue }
                let segment = q-p
                let t0 = abs(v-u) > 0.0001 ? clamp(-u/(v-u),0,1) : 0
                let t1 = abs(v-u) > 0.0001 ? clamp((width-u)/(v-u),0,1) : 1
                limit = min(limit,dot(p+segment*t0-a,inward),dot(p+segment*t1-a,inward))
            }
            return limit
        }
    }

    /// Build the two ends of each partition from the same pier and
    /// bisector, even if a blind will later hide one of the rooms.
    static func footprints(_ rooms: [Room], arc: HarborCornerArc) -> [RoomFootprint] {
        func ground(_ p: SIMD3<Float>) -> Vec { [p.x,p.z] }
        struct Run {
            let a, b: Vec
            let axis: Vec
            let curved: Bool
            var inward: Vec { Vec(axis.y,-axis.x) }
        }
        let runs = rooms.map { room -> Run in
            let bay = room.front
            var a = ground(bay.point(room.left,0)), b = ground(bay.point(room.right,0))
            let curved = simd_reduce_min(arc.local(ground(bay.point(bay.center,0)))) > 0
            // Two windows around the old square corner now form a single
            // continuous frontage. Keep their shared room open all the way across.
            if curved && room.sideWindow != nil {
                if room.onLeft { a = ground(bay.point(room.left,0,room.depth)) }
                else { b = ground(bay.point(room.right,0,room.depth)) }
            }
            return Run(a:a,b:b,axis:normalize(arc.bend(b)-arc.bend(a)),curved:curved)
        }

        var result: [RoomFootprint] = rooms.indices.map { i in
            let room = rooms[i], run = runs[i]
            let a = arc.bend(run.a), b = arc.bend(run.b)
            let normal = run.inward
            // A straight corner room keeps its perpendicular side window.
            // Its other two walls intersect at the inner corner of the room.
            let hasReturn = room.sideWindow != nil && !run.curved
            let leftReturn = hasReturn && room.onLeft
            let rightReturn = hasReturn && !room.onLeft
            let left = leftReturn ? a+normal*room.depth : a
            let right = rightReturn ? b+normal*room.depth : b
            let leftNormal = leftReturn ? run.axis : normal
            let rightNormal = rightReturn ? -run.axis : normal
            func partition(at p: Vec, inward: Vec) -> Vec {
                for j in runs.indices where i != j && room.overlap(rooms[j]) > 0.01 {
                    let neighbor = runs[j]
                    if !neighbor.curved && !run.curved { continue }
                    if distance(p,arc.bend(neighbor.a)) < 0.001 || distance(p,arc.bend(neighbor.b)) < 0.001 {
                        return normalize(inward+neighbor.inward)
                    }
                    if !neighbor.curved && rooms[j].sideWindow != nil {
                        let corner = rooms[j].onLeft ? neighbor.a : neighbor.b
                        let end = corner+neighbor.inward*rooms[j].depth
                        if distance(p,end) < 0.001 {
                            return normalize(inward+(rooms[j].onLeft ? neighbor.axis : -neighbor.axis))
                        }
                    }
                }
                return inward
            }
            let l = partition(at:left,inward:leftNormal)
            let r = partition(at:right,inward:rightNormal)
            if hasReturn {
                func cross2(_ u: Vec,_ v: Vec) -> Float { u.x*v.y-u.y*v.x }
                let inner = left+l*(cross2(right-left,r)/cross2(l,r))
                return RoomFootprint(front:[a,b],backLeft:leftReturn ? left : inner,
                                     backRight:rightReturn ? right : inner,followsArc:false)
            }
            // Intersect both dividers with a back wall parallel to the
            // window chord. Convex bays narrow towards the core.
            let depth = run.curved ? min(room.depth,arc.radius*0.52,2.85) : room.depth
            let bl = a+l*(depth/dot(l,normal)), br = b+r*(depth/dot(r,normal))
            var front = [a,b]
            if run.curved {
                let qa = arc.local(run.a), qb = arc.local(run.b)
                func station(_ q: Vec) -> Float { (q.y-q.x)/max(q.x,q.y) }
                let start = station(qa), end = station(qb)
                let count = max(2,Int(ceil(abs(end-start)*12)))
                front = (0...count).map { j in
                    let u = Float(j)/Float(count)
                    let scale = simd_reduce_max(qa)*(1-u)+simd_reduce_max(qb)*u
                    return arc.point(arc.boundary(0.5*(1+start+(end-start)*u))*(scale/arc.radius))
                }
            }
            return RoomFootprint(front:front,backLeft:bl,backRight:br,followsArc:run.curved)
        }
        // A concave facade can approach a different wing from behind.
        // Keep its radial partitions fixed and trim the opposing back wall.
        let bends = result.indices.filter { result[$0].followsArc }
        for i in rooms.indices where !runs[i].curved && rooms[i].sideWindow == nil {
            let run = runs[i]
            var depth = rooms[i].depth
            for j in bends where rooms[i].overlap(rooms[j]) > 0.01 {
                let other = result[j]
                if distance(run.a,other.front.last!) < 0.001 || distance(run.b,other.front[0]) < 0.001 { continue }
                depth = min(depth,other.clearance(from:run.a,to:run.b))
            }
            if depth < rooms[i].depth {
                let room = result[i]
                let t = depth/rooms[i].depth
                result[i] = RoomFootprint(front:room.front,backLeft:room.point(0,t),
                                          backRight:room.point(1,t),followsArc:false)
            }
        }
        return result
    }
}
