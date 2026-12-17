import SceneKit
import simd

/// One static steel assembly and scheduled trains use the same surveyed centerlines.
final class ElevatedRailRenderer {
    let root: SCNNode
    private let height: Float
    private let lines: [Line]
    private static let carsPerTrain = 4

    private final class Line {
        let track: ElevatedRail.Track
        let stations: [Float]
        let cars: [SCNNode]
        let art: RailCoachArt
        var length: Float { stations.last! }

        init(_ track: ElevatedRail.Track,art: RailCoachArt,parent: SCNNode) {
            self.track = track
            self.art = art
            var distances: [Float] = [0]
            for (p,q) in zip(track.points,track.points.dropFirst()) {
                distances.append(distances.last!+distance(p,q))
            }
            stations = distances
            let count = (Int(ceil(distances.last!/(track.speed*track.headway)))+1)*carsPerTrain
            cars = (0..<count).map { _ in
                let coach = art.node()
                parent.addChildNode(coach)
                return coach
            }
        }

        func point(_ station: Float) -> Vec {
            var a = 0, b = stations.count-1
            while b-a>1 {
                let m = (a+b)/2
                if stations[m]<=station { a=m } else { b=m }
            }
            let t = (station-stations[a])/(stations[b]-stations[a])
            return track.points[a]+(track.points[b]-track.points[a])*t
        }

        func update(_ time: Float,height: Float) {
            let spacing = track.speed*track.headway
            let phase = track.phase+time*track.speed
            let first = phase-spacing*floor(phase/spacing)
            for (i,car) in cars.enumerated() {
                let d = first+Float(i/carsPerTrain)*spacing-Float(i%carsPerTrain)*art.pitch
                car.isHidden = d < -art.pitch/2 || d > length+art.pitch/2
                guard !car.isHidden else { continue }
                let a = point(d-art.lastBogie), b = point(d-art.firstBogie), p = (a+b)/2
                car.simdPosition = [p.x,height,p.y]
                car.simdEulerAngles.y = atan2(a.x-b.x,a.y-b.y)
            }
        }
    }

    init(_ rail: ElevatedRail,palette: [SCNMaterial]) {
        let parent = SCNNode()
        root = parent
        height = rail.height
        let art = try! RailCoachArt.loaded.get()
        lines = rail.tracks.map { Line($0,art:art,parent:parent) }
        let batch = CityBatch()
        for line in lines { drawTrack(line,batch) }
        for portal in rail.portals { drawPortal(portal,batch) }
        if let mesh = batch.mesh() { root.addChildNode(mesh.node(palette)) }
    }

    func update(time: Float) {
        for line in lines { line.update(time,height:height) }
    }

    private func drawTrack(_ line: Line,_ batch: CityBatch) {
        func point(_ p: Vec,_ y: Float) -> SIMD3<Float> { [p.x,y,p.y] }
        // Cross-section offsets are transported along the measured curves.
        let stations = line.stations
        func offset(_ d: Float,_ x: Float) -> Vec {
            let u = simd_normalize(line.point(d+0.4)-line.point(d-0.4))
            return line.point(d)+Vec(-u.y,u.x)*x
        }
        for (a,b) in zip(stations,stations.dropFirst()) {
            for side: Float in [-1,1] {
                batch.member(point(offset(a,side*0.718),height-0.035),
                             point(offset(b,side*0.718),height-0.035),0.042,11)
                let p = offset(a,side*1.03), q = offset(b,side*1.03)
                let u = simd_normalize(q-p)
                batch.railBox((p+q)/2,along:u,base:height-0.92,
                              size:[0.18,0.72,distance(p,q)+0.04],slot:11)
                for y in [height-0.92,height-0.25] {
                    batch.railBox((p+q)/2,along:u,base:y,size:[0.42,0.08,distance(p,q)+0.04],slot:11)
                }
            }
        }
        for d in stride(from:Float(0.35),to:line.length,by:0.72) {
            let u = simd_normalize(line.point(d+0.35)-line.point(d-0.35))
            batch.railBox(line.point(d),along:u,base:height-0.24,size:[2.68,0.18,0.20],slot:7)
        }
    }

    private func drawPortal(_ portal: [Vec],_ batch: CityBatch) {
        let a = portal[0], b = portal[1], across = simd_normalize(b-a)
        let forward = Vec(-across.y,across.x)
        for foot in portal {
            batch.railBox(foot,along:forward,base:0,size:[0.52,0.29,0.64],slot:8)
            batch.railBox(foot,along:forward,base:0.29,size:[0.22,height-0.94,0.54],slot:11)
            for side: Float in [-1,1] {
                batch.railBox(foot+across*(0.21*side),along:forward,base:0.29,
                              size:[0.10,height-0.94,0.64],slot:11)
            }
        }
        let span = distance(a,b)+0.52
        batch.railBox((a+b)/2,along:across,base:height-1.42,size:[0.19,0.78,span],slot:11)
        for y in [height-1.42,height-0.70] {
            batch.railBox((a+b)/2,along:across,base:y,size:[0.66,0.08,span],slot:11)
        }
    }
}

private extension CityBatch {
    // Generate metric UVs on each face so the same steel and concrete tiles
    // run along both a short flange and a full span without stretching.
    func railBox(_ p: Vec,along u: Vec,base: Float,size: SIMD3<Float>,slot: Int) {
        let w = Vec(-u.y,u.x)
        let center = SIMD3<Float>(p.x,base+size.y/2,p.y)
        let x = SIMD3<Float>(w.x,0,w.y), y = SIMD3<Float>(0,1,0), z = SIMD3<Float>(u.x,0,u.y)
        for (n,a,b,depth,width,height) in [(x,z,y,size.x,size.z,size.y),(-x,-z,y,size.x,size.z,size.y),
                                           (z,-x,y,size.z,size.x,size.y),(-z,x,y,size.z,size.x,size.y),
                                           (y,x,z,size.y,size.x,size.z),(-y,-x,z,size.y,size.x,size.z)] {
            let o = center+(n*depth-a*width-b*height)/2
            for uv: Vec in [[0,0],[width,0],[width,height],[0,height]] {
                vertex(o+a*uv.x+b*uv.y,n,uv,1)
            }
            quad(slot)
        }
    }
}
