import SceneKit
import simd

/// One static steel assembly and scheduled trains use the same surveyed centerlines.
final class ElevatedRailRenderer {
    let root: SCNNode
    private(set) var cameraClearance = RailCameraClearance([])
    private(set) var overheadCover = [RailCameraClearance.Cover]()
    private let height: Float
    private let lines: [Line]
    private static let carsPerTrain = 4

    private final class Line {
        let track: ElevatedRail.Track
        let path: RailTrackPath
        let cars: [RailCoachArt.Mounted]
        let art: RailCoachArt

        init(_ track: ElevatedRail.Track,art: RailCoachArt,parent: SCNNode) {
            self.track = track
            self.art = art
            path = RailTrackPath(track.points,halfGauge:art.halfGauge)
            let count = (Int(ceil(path.length/(track.speed*track.headway)))+1)*carsPerTrain
            cars = (0..<count).map { _ in
                let coach = art.mount()
                parent.addChildNode(coach.root)
                return coach
            }
        }

        func update(_ time: Float,height: Float) {
            let spacing = track.speed*track.headway
            let phase = track.phase+time*track.speed
            let first = phase-spacing*floor(phase/spacing)
            for (i,car) in cars.enumerated() {
                let d = first+Float(i/carsPerTrain)*spacing-Float(i%carsPerTrain)*art.pitch
                car.root.isHidden = d < -art.pitch/2 || d > path.length+art.pitch/2
                guard !car.root.isHidden else { continue }
                let first = path.truck(d-art.firstBogie,axleSpacing:art.axleSpacing)
                let last = path.truck(d-art.lastBogie,axleSpacing:art.axleSpacing)
                let p = (first.center+last.center)/2
                let axis = first.center-last.center
                let yaw = atan2(axis.x,-axis.y)
                car.root.simdPosition = [p.x,height,p.y]
                car.root.simdEulerAngles.y = yaw
                for (truck,pose) in zip(car.trucks,[first,last]) {
                    truck.simdPosition = car.root.simdConvertPosition([pose.center.x,height,pose.center.y],from:nil)
                    truck.simdEulerAngles.y = pose.yaw-yaw
                }
            }
        }
    }

    init(_ rail: ElevatedRail,palette: [SCNMaterial]) {
        let parent = SCNNode()
        root = parent
        height = rail.height
        let art = try! RailCoachArt.loaded.get()
        lines = rail.tracks.map { Line($0,art:art,parent:parent) }
        let steel = RailSteelwork()
        for (i,line) in lines.enumerated() {
            drawTrack(line.path,steel)
            let neighbors = lines.indices.filter { $0 != i }.map { lines[$0].path }
            drawDeck(line.path,beside:neighbors,into:steel)
        }
        for portal in rail.portals { drawPortal(portal,steel) }
        for station in rail.stations {
            let signs = CityBatch()
            RailStationArt(station:station,railHeight:height).assemble(steel,signs)
            if let mesh = signs.mesh() { root.addChildNode(mesh.node([RailFinish.nameplate(station.name)])) }
        }
        overheadCover = steel.overheadCover
        cameraClearance = RailCameraClearance(overheadCover)
        root.addChildNode(steel.node(RailFinish.palette(palette)))
    }

    func update(time: Float) {
        for line in lines { line.update(time,height:height) }
    }

    private func drawDeck(_ path: RailTrackPath,beside neighbors: [RailTrackPath],into steel: RailSteelwork) {
        let points = path.points
        let across = zip(points,points.dropFirst()).map { a,b -> Vec in
            let u = simd_normalize(b-a)
            return [u.y,-u.x]
        }
        let miters = [across.first!] + zip(across,across.dropFirst()).map { a,b in
            // Both spans use the same cross-section, including its width
            // along the bisector of the bend.
            if simd_dot(a,b)<0 { return b }
            let u = simd_normalize(a+b)
            return u/simd_dot(u,b)
        } + [across.last!]
        func point(_ p: Vec,_ y: Float) -> SIMD3<Float> { [p.x,y,p.y] }
        let adjacent = neighbors.flatMap { zip($0.points,$0.points.dropFirst()).map { ($0,$1) } }
        for i in across.indices {
            let a = points[i], b = points[i+1], mid = (a+b)/2
            let left = miters[i], right = miters[i+1]
            func plate(_ offset: Float,_ deckLevel: Float,_ width: Float,_ depth: Float,overhead: Bool = false) {
                steel.strip(point(a+left*offset,deckLevel),point(b+right*offset,deckLevel),
                            startAcross:point(left,0),endAcross:point(right,0),width:width,depth:depth,overhead:overhead)
            }
            // The deck closes the view through the sleeper bays and rests
            // on the stringer flanges just below them.
            plate(0,height-0.18,2.88,0.12,overhead:true)
            var inner: Float = 0, nearest: Float = 5.5
            for (p,q) in adjacent {
                let edge = q-p
                let t = clamp(simd_dot(mid-p,edge)/simd_length_squared(edge),0,1)
                let delta = p+edge*t-mid
                let gap = simd_length(delta)
                let side = simd_dot(delta,across[i])
                if gap<nearest && abs(side)>2.5 {
                    nearest = gap
                    inner = side<0 ? -1 : 1
                }
            }
            // The raised edge channels run along the outside of the
            // guideway. Keep the space between parallel lines clear.
            for side: Float in [-1,1] where side != inner {
                plate(side*1.43,height+0.18,0.14,0.68)
                plate(side*1.43,height+0.52,0.27,0.07)
            }
        }
    }

    private func drawTrack(_ line: RailTrackPath,_ steel: RailSteelwork) {
        func point(_ p: Vec,_ y: Float) -> SIMD3<Float> { [p.x,y,p.y] }
        // Cross-section offsets are transported along the measured curves.
        let stations = line.stations
        func offset(_ d: Float,_ x: Float) -> Vec {
            let u = simd_normalize(line.point(d+0.4)-line.point(d-0.4))
            return line.point(d)+Vec(-u.y,u.x)*x
        }
        for (a,b) in zip(stations,stations.dropFirst()) {
            let headDepth: Float = 0.084
            for (index,side) in [Float(-1),1].enumerated() {
                steel.beam(point(line.head(a,side:index),height-headDepth/2),
                           point(line.head(b,side:index),height-headDepth/2),width:0.084,depth:headDepth,capped:false)
                let p = offset(a,side*1.03), q = offset(b,side*1.03)
                let samples = max(1,Int(ceil(distance(p,q)/3.6)))
                steel.beam(point(p,height-0.57),point(q,height-0.57),
                           width:0.15,depth:0.68,segments:samples,capped:false)
                for y in [height-0.93,height-0.24] {
                    steel.beam(point(p,y),point(q,y),width:0.48,depth:0.09,segments:samples,capped:false,
                               overhead:y<height-0.5)
                }
            }
        }
        for d in stride(from:Float(0.35),to:line.length,by:0.72) {
            let u = simd_normalize(line.point(d+0.35)-line.point(d-0.35))
            steel.box(point(line.point(d),height-0.13),along:[u.x,0,u.y],
                      size:[2.68,0.18,0.20],slot: .sleeper)
        }
        // The channel braces tie the two stringers together under the
        // sleepers. A staggered diagonal leaves daylight between members.
        for d in stride(from:Float(1.44),to:line.length-2.9,by:4.32) {
            let left = point(offset(d,-1.03),height-0.66)
            let right = point(offset(d,1.03),height-0.66)
            steel.beam(left,right,width:0.23,depth:0.24,segments:2)
            steel.beam(left,point(offset(d+2.88,1.03),height-0.66),width:0.16,depth:0.19,segments:2)
        }
    }

    private func drawPortal(_ portal: [Vec],_ steel: RailSteelwork) {
        let a = portal[0], b = portal[1], across = simd_normalize(b-a)
        let forward = Vec(-across.y,across.x)
        func point(_ p: Vec,_ y: Float) -> SIMD3<Float> { [p.x,y,p.y] }
        let axis = SIMD3<Float>(forward.x,0,forward.y)
        let cap = height-1.42
        for (i,foot) in portal.enumerated() {
            let inward = across*(i==0 ? 1 : -1)
            steel.box(point(foot,0.10),along:axis,size:[0.52,0.20,0.64],slot: .concrete)
            steel.box(point(foot,0.24),along:axis,size:[0.47,0.085,0.57],slot: .concrete)
            steel.box(point(foot,0.33),along:axis,size:[0.50,0.10,0.62],slot: .girder)
            let columnHeight = cap-0.28
            steel.box(point(foot,0.28+columnHeight/2),along:axis,size:[0.20,columnHeight,0.51],
                      slot: .girder,divisions:[1,4,1])
            for side: Float in [-1,1] {
                steel.box(point(foot+across*(0.21*side),0.28+columnHeight/2),along:axis,
                          size:[0.10,columnHeight,0.64],slot: .girder,divisions:[1,4,1])
            }
            // Seat plates and diagonal knees transfer load into the
            // columns. Their overlaps form the shadow pockets at each bent.
            steel.box(point(foot,cap-0.10),along:axis,size:[0.66,0.20,0.75],slot: .girder,divisions:[2,1,2])
            let lower = point(foot+inward*0.21,cap-1.16)
            let upper = point(foot+inward*1.47,cap+0.03)
            steel.beam(lower,upper,width:0.16,depth:0.26,segments:4)
            for offset: Float in [-0.13,0.13] {
                let side = axis*offset
                steel.beam(lower+side,upper+side,width:0.065,depth:0.34,segments:4)
                steel.box(point(foot+inward*0.12,cap-1.13)+side,along:axis,size:[0.46,0.44,0.078],slot: .girder)
            }
        }
        let left = a-across*0.26, right = b+across*0.26
        let segments = max(2,Int(ceil(distance(left,right)/2.1)))
        steel.beam(point(left,cap+0.39),point(right,cap+0.39),width:0.19,depth:0.78,segments:segments)
        for y in [cap+0.03,cap+0.76] {
            steel.beam(point(left,y),point(right,y),width:0.70,depth:0.10,segments:segments,overhead:y<cap+0.4)
        }
    }
}
