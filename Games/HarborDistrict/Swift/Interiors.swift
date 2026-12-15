import Foundation
import simd

/// Local +Z points out the entrance. Furnishings, collision and occupants
/// share the same frame, including on rotated placements.
struct GroundFloor {
    enum Fixture: String, CaseIterable {
        case sofa, armchair, loungeSofa, loungeChair, clubSofa, clubChair
        case table, ovalTable, tulipTable, sledTable, cabinet, counter, bench, reception, desk, booth
    }

    private struct CoffeeTable {
        let kind: Fixture
        let size: Vec
        let height: Float
        static let shelf = CoffeeTable(kind:.table,size:[0.93,2.1],height:0.53)
        static let oval = CoffeeTable(kind:.ovalTable,size:[0.78,1.62],height:0.46)
        static let tulip = CoffeeTable(kind:.tulipTable,size:[1.084,1.084],height:0.49)
        static let sled = CoffeeTable(kind:.sledTable,size:[0.82,1.7],height:0.44)
    }

    /// The sofa follows the side wall. Its matching chair faces the entrance
    /// from the far end of the coffee table, clear of the centre aisle.
    private struct Seating {
        let sofa, chair: Fixture
        let table: CoffeeTable
        let width, chairWidth, depth, height: Float
        static let lounge = Seating(sofa:.loungeSofa,chair:.loungeChair,table:.oval,width:2.40,chairWidth:0.92,depth:0.89,height:0.98)
        static let velvet = Seating(sofa:.sofa,chair:.armchair,table:.sled,width:3.26,chairWidth:1.39,depth:1.14,height:1.03)
        static let club = Seating(sofa:.clubSofa,chair:.clubChair,table:.tulip,width:2.23,chairWidth:1.36,depth:0.96,height:0.91)
        static let homes = [lounge,velvet,club]

        func items(side: Float, halfWidth: Float, z: Float, backWall: Float, longShelf: Bool = false) -> [Item] {
            let coffee = longShelf ? CoffeeTable.shelf : table
            let tableX = side*(halfWidth-2.65)
            var result = [
                Item(kind:sofa,center:[side*(halfWidth-1.08),z],size:[depth,width],height:height),
                Item(kind:coffee.kind,center:[tableX,z],size:coffee.size,height:coffee.height)
            ]
            let chairZ = z-coffee.size.y/2-0.46-depth/2
            if chairZ-depth/2 >= backWall+0.12 {
                result.append(Item(kind:chair,center:[tableX,chairZ],size:[chairWidth,depth],height:height))
            }
            return result
        }
    }

    struct Item {
        let kind: Fixture
        let center, size: Vec
        let height: Float
    }
    let lot: Lot
    let side: Int
    var bank: Bool { lot.business?.bank == true }
    var half: Vec { (side%2 == 0 ? lot.size : Vec(lot.size.y,lot.size.x))/2 }
    static let door: Float = 0.88
    static let jamb: Float = 0.172
    static let lintel: Float = 2.64
    static let floor: Float = 0.115
    static let ceiling: Float = 3.21
    static let storey: Float = 3.4

    /// The ridge runs back from the entrance. A hip slopes away from
    /// both ends of the ridge, while a gable reaches the front wall.
    struct Roof {
        let half: Vec
        let eave, peak, ridge: Float
        var hip: Bool { ridge < half.y }
    }

    var roof: Roof? {
        guard lot.kind == .terrace, lot.height == Self.storey else { return nil }
        let span = half + 0.34
        let hip = lot.style == 0 || lot.style == 4
        let eave = lot.height+0.15
        return Roof(half:span,eave:eave,peak:eave+span.x*(hip ? 0.28 : 0.39),
                    ridge:hip ? span.y*0.42 : span.y)
    }
    static let wall: Float = 0.29
    var normal: Vec { lot.transform.rotate([Vec(0,1),[1,0],[0,-1],[-1,0]][side]) }
    var right: Vec { Vec(normal.y,-normal.x) }
    var entry: Vec { world([0,half.y]) }
    func world(_ p: Vec) -> Vec { lot.center + right*p.x + normal*p.y }
    func local(_ p: Vec) -> Vec {
        let delta = p-lot.center
        return [dot(delta,right),dot(delta,normal)]
    }

    init?(_ lot: Lot) {
        guard lot.southPorch == nil, lot.kind == .terrace || lot.kind == .apartment || lot.business?.bank == true else { return nil }
        self.lot = lot
        side = lot.transform.frontage ?? lot.business?.signSides.first ?? (lot.transform.muralSide == 0 ? 2 : 0)
    }

    /// The rectangular portion behind the turn can take rigid furniture and fittings.
    var straightDepth: Float { 2*half.y-Self.wall*2-(lot.arc?.radius ?? 0) }
    var furnishingCenter: Float { -(lot.arc?.radius ?? 0)/2 }

    /// The same footprints cut the ground-floor glazing and block movement.
    struct Footprint {
        let center, size: Vec
        var front: Float { center.y+size.y/2 }
    }
    struct Structure {
        let core: Footprint
        let piers, columns: [Footprint]

        init(half: Vec) {
            // Reserve a through passage behind the enclosed stair and lift.
            core = Footprint(center:[0,-0.90],size:[4.8,3.8])
            let width: Float = 0.52
            let first = GroundFloor.door+GroundFloor.jamb+width/2
            let span = half.x-0.265-first
            let count = max(1,Int(ceil(span/5)))
            var front = [Footprint](), inner = [Footprint]()
            for side: Float in [-1,1] {
                for i in 0..<count {
                    let x = side*(first+span*Float(i)/Float(count))
                    front.append(Footprint(center:[x,half.y-GroundFloor.wall/2],size:[width,0.51]))
                    // The core supports the centre. Leave the furnished ends clear.
                    if i > 0 && half.x-abs(x) > 4.4 {
                        inner.append(Footprint(center:[x,0],size:[0.46,0.46]))
                    }
                }
            }
            piers = front
            columns = inner
        }
    }
    var structure: Structure? { lot.kind == .apartment ? Structure(half:half) : nil }

    var fixtures: [Item] {
        let h = half
        if bank {
            return [Item(kind:.counter,center:[0,-1.7],size:[8,0.94],height:1.08),
                    Item(kind:.bench,center:[-h.x+1,1.7],size:[0.8,3.8],height:0.91),
                    Item(kind:.bench,center:[h.x-1,1.7],size:[0.8,3.8],height:0.91)]
        }
        if let sign = lot.business?.sign {
            switch sign.use {
            case .hotel:
                let suite: Seating = sign == .maris ? .club : .velvet
                // Face the entrance from the left wing, clear of the lift lobby.
                let reception = Item(kind:.reception,center:[-h.x+3.6,0.65],size:[4.4,0.94],height:1.16)
                return [reception] + suite.items(side:1,halfWidth:h.x,z:0.65,backWall:Self.wall-h.y)
            case .restaurant:
                return [Float(-1),1].flatMap { side in
                    [Float(-0.49),0,0.49].map { row in
                        Item(kind:.booth,center:[side*(h.x-1.69),h.y*row],size:[2.28,1.94],height:1.18)
                    }
                }
            case .agency:
                return [Item(kind:.desk,center:[-h.x+2.03,1.2],size:[2.50,0.94],height:1.43),
                        Item(kind:.desk,center:[h.x-2.03,-1.2],size:[2.50,0.94],height:1.43),
                        Item(kind:.cabinet,center:[-h.x+0.98,-h.y+2.35],size:[0.70,3.25],height:2.31)]
            }
        }
        let s: Float = lot.transform.seed.isMultiple(of:2) ? 1 : -1
        // Keep furniture on the straight walls, outside the bent part of the floor.
        let shift = furnishingCenter
        let suite = Seating.homes[Int(lot.transform.seed) % Seating.homes.count]
        let cabinet = Item(kind:.cabinet,center:[-s*(h.x-0.8),min(shift,-0.5)],size:[0.7,3.25],height:2.31)
        return suite.items(side:s,halfWidth:h.x,z:shift,backWall:Self.wall-h.y,longShelf:h.x >= 6.5) + [cabinet]
    }

    var solids: [BuildingSolid] {
        func box(_ a: Vec,_ b: Vec,base: Float = 0,top: Float? = nil) -> BuildingSolid {
            let halfSize: Vec = simd_abs(b-a)*0.5
            let lateral: Vec = self.right
            let facing: Vec = self.normal
            return .oriented(placementID:lot.placementID,center:world((a+b)/2),
                             half:halfSize,axisX:lateral,axisZ:facing,
                             base:base,height:top ?? lot.height)
        }
        let h = half, w = Self.wall, door = Self.door
        let arc = lot.arc
        let joint = arc?.junction(side:side) ?? 0
        let left = joint < 0 ? h.x+joint : 0
        let right = joint > 0 ? h.x-joint : 0
        var walls = [box(-h,[h.x,-h.y+w]),box(-h,[-h.x+w,h.y-left]),box([h.x-w,-h.y],[h.x,h.y-right]),
                     box([left-h.x,h.y-w],[-door,h.y]),box([door,h.y-w],[h.x-right,h.y]),
                     box([-door,h.y-w],[door,h.y],base:Self.lintel)]
        walls += arc.map { lot.curvedSolids($0,base:Self.ceiling) } ?? [box(-h,h,base:Self.ceiling)]
        if let roof {
            // Bound the slopes with narrowing slabs for camera and flight traces.
            let taper = Vec(roof.half.x,roof.half.y-roof.ridge)
            let rise = (roof.peak-roof.eave)/6
            for i in 0..<6 {
                let edge = roof.half-taper*(Float(i)/6)
                let base = i == 0 ? lot.height : roof.eave+Float(i)*rise
                walls.append(box(-edge,edge,base:base,top:roof.eave+Float(i+1)*rise))
            }
        }
        if let structure {
            for part in structure.piers + structure.columns + [structure.core] {
                walls.append(box(part.center-part.size/2,part.center+part.size/2,top:Self.ceiling))
            }
        }
        return walls + fixtures.map {
            box($0.center-$0.size/2,$0.center+$0.size/2,top:Self.floor+$0.height)
        }
    }
}

/// A street scene that advances on the world clock independently of missions.
struct BankScene {
    enum Phase { case waiting, entering, atCounter, escaping, gone }
    let room: GroundFloor
    private(set) var phase: Phase = .waiting
    private(set) var people = [Pedestrian]()
    private var time: Float = 0
    var collection: Float {
        if phase == .escaping { return 1 }
        return phase == .atCounter ? clamp((time-2.22)/0.70,0,1) : 0
    }
    var carrying: Bool { collection == 1 }
    var cashAtBank: Bool { collection == 0 && phase != .gone }

    mutating func update(player: Vec, dt: Float) {
        let near = distance(player,room.entry)
        if phase == .gone {
            if near > 45 { phase = .waiting; time = 0 }
            return
        }
        if phase == .waiting {
            guard near < 14 else { return }
            phase = .entering
            for i in 0..<2 {
                let start = room.world([Float(i)*2-8,room.half.y+2])
                people.append(Pedestrian(id:"bank-runner-\(i)",position:start,yaw:bearing(room.right),
                                         appearance:i == 0 ? .street : .local))
            }
        }
        time += dt
        if phase == .atCounter {
            if time < 3.2 {
                for i in people.indices { people[i].turn(toward:bearing(-room.normal),dt:dt) }
                return
            }
            phase = .escaping
            time = 0
        }
        let entering = phase == .entering
        var finished = true
        for i in people.indices {
            let lane: Float = i == 0 ? -0.43 : 0.43
            let outside = room.half.y+2
            let route: [Vec] = entering
                ? [[lane,outside],[lane,room.half.y-0.9],[lane*3,-0.83]]
                : [[lane,room.half.y-0.9],[lane,outside],[10+lane,outside],[10+lane,-25]]
            // Followers use independent waypoints so the pair can turn in
            // different frames without cutting through a doorpost.
            let k = waypoint[i]
            guard k < route.count else { continue }
            finished = false
            let d = room.world(route[k])-people[i].position
            let gap = length(d)
            let pace: Float = entering ? 2.75 : 4.65
            if gap <= pace*dt {
                people[i].position += d
                waypoint[i] += 1
                people[i].speed = 0
            } else {
                // Turn on the spot at sharp bends to stay inside the doorway.
                let heading = bearing(d)
                people[i].turn(toward:heading,dt:dt)
                guard abs(shortAngle(heading-people[i].yaw)) < 0.2 else {
                    people[i].speed = 0
                    continue
                }
                people[i].position += d*(pace*dt/gap)
                people[i].speed = pace
            }
        }
        if finished {
            time = 0
            waypoint = [0,0]
            phase = entering ? .atCounter : .gone
            if !entering { people.removeAll() }
        }
    }
    private var waypoint = [0,0]
    init(room: GroundFloor) { self.room = room }
}
