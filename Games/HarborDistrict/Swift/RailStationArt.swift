import simd

/// Street entrances climb to a common mezzanine below the running rails.
/// The two platforms and their transfer bridges leave the train envelope clear.
struct RailStationArt {
    let station: ElevatedRail.Station
    let railHeight: Float
    private let topOfStairs = ElevatedRail.Station.mezzanine

    private var along: SIMD3<Float> { [station.along.x,0,station.along.y] }
    private var across: SIMD3<Float> { [station.along.y,0,-station.along.x] }
    private func point(_ x: Float,_ y: Float,_ z: Float) -> SIMD3<Float> {
        SIMD3(station.center.x,y,station.center.y)+across*x+along*z
    }

    func assemble(_ steel: RailSteelwork,_ signs: CityBatch) {
        let landings = station.stairs.map { stair -> Vec in
            let delta = stair.high-station.center
            return [dot(delta,across.xz),dot(delta,station.along)]
        }
        let low = landings.reduce(landings[0],simd_min), high = landings.reduce(landings[0],simd_max)
        let middle = (low+high)*0.5
        let span = high-low+Vec(repeating:station.stairs.map(\.width).max()!)
        steel.box(point(middle.x,topOfStairs-0.16,middle.y),along:along,size:[span.x,0.32,span.y],slot: .green,
                  divisions:[8,1,4],overhead:true)
        for z in [middle.y-span.y/2,middle.y+span.y/2] {
            steel.box(point(middle.x,topOfStairs-0.26,z),along:along,size:[span.x,0.78,0.23],slot: .green,
                      divisions:[8,2,1],overhead:true)
        }
        for deck in station.platforms { platform(deck,steel,signs) }
        for stair in station.stairs { flight(stair,steel,signs) }
        for bridge in station.bridges { crossing(bridge,steel) }
    }

    private func platform(_ deck: ElevatedRail.Station.Platform,_ steel: RailSteelwork,_ signs: CityBatch) {
        let start = deck.start, end = deck.end, x = deck.offset
        let side: Float = x>0 ? 1 : -1
        let y = railHeight+1.02, edge = x+side*(deck.width/2-0.02)
        steel.box(point(x,y-0.19,(start+end)/2),along:along,size:[deck.width,0.38,end-start],slot: .boards,divisions:[2,1,22],overhead:true)
        if deck.tactile {
            steel.box(point(x-side*(deck.width/2-0.23),y+0.012,(start+end)/2),along:along,
                      size:[0.46,0.03,end-start],slot: .tactile,divisions:[1,1,18])
        }
        let middle = (start+end)/2
        steel.box(point(x-side*(deck.width/2-0.02),y-0.23,middle),along:along,
                  size:[0.055,0.34,end-start],slot: .cream,divisions:[1,1,18])
        for h: Float in [0.23,1.14] {
            steel.beam(point(edge,y+h,start),point(edge,y+h,end),width:0.07,depth:0.08,slot: .green)
        }
        let bays = max(1,Int(ceil((end-start)/5)))
        let pitch = (end-start)/Float(bays)
        // The end bays stay open. Each roof bent shares its post with the railing.
        for i in 0...bays {
            let z = start+pitch*Float(i)
            let covered = deck.shelter && i>0 && i<bays
            let h: Float = covered ? 2.86 : 1.16
            steel.box(point(edge,y+h/2,z),along:along,size:[0.15,h,0.15],slot: .cream,divisions:[1,3,1])
            if i<bays {
                steel.box(point(edge,y+0.58,z+pitch/2),along:along,size:[0.07,1.16,0.07],slot: .green)
            }
            if covered {
                let inner = x-side*(deck.width/2+0.18)
                steel.beam(point(edge,y+2.01,z),point(x,y+2.78,z),width:0.11,depth:0.14,slot: .cream)
                steel.beam(point(edge+side*0.25,y+2.78,z),point(inner,y+2.78,z),
                           width:0.13,depth:0.16,slot: .cream,capped:false)
                // Suspend the strip light from the transverse beam.
                let lamp = point(x,y+2.65,z)
                steel.box(lamp,along:along,size:[0.24,0.12,1.63],slot: .green)
                steel.box(lamp-SIMD3(0,0.075,0),along:along,size:[0.17,0.05,1.48],slot: .diffuser)
                if i<bays-1 && i%3==1 {
                    steel.box(point(edge+side*0.095,y+1.18,z+pitch/2),along:along,
                              size:[0.08,2.24,pitch],slot: .tile,divisions:[1,2,2])
                }
            }
        }
        if deck.shelter && bays>2 {
            let half = deck.width/2+0.25, length = end-start-2*pitch+0.42
            let bottom = y+2.87
            for offset in [-half,half] {
                steel.box(point(x+offset,bottom-0.05,middle),along:along,
                          size:[0.13,0.21,length],slot: .green,divisions:[1,1,bays])
                steel.beam(point(x+offset,bottom,middle),point(x,bottom+0.23,middle),
                           width:length,depth:0.10,slot: .roof,segments:2)
            }
            steel.box(point(x,bottom+0.20,middle),along:along,size:[0.16,0.17,length],slot: .cream)
        }
        let count = max(1,Int((end-start)/22))
        for i in 0..<count {
            let z = start+(Float(i)+0.5)*(end-start)/Float(count)
            let width = min(3.2,(end-start)/Float(count))
            let p = point(edge+side*0.045,y+1.87,z)
            for d: Float in [-0.41,0.41] {
                steel.box(p+along*(width*d)-SIMD3(0,0.40,0),along:along,size:[0.066,0.88,0.07],slot: .green)
            }
            plate(at:p,right:along*side,width:width,steel,signs)
        }
    }

    private func crossing(_ bridge: ElevatedRail.Station.Bridge,_ steel: RailSteelwork) {
        let z = bridge.offset, half = bridge.width/2
        let y = railHeight+4.18
        steel.box(point(0,y,z),along:along,size:[bridge.width,0.29,1.88],slot: .green)
        if bridge.covered {
            steel.box(point(0,y+2.44,z),along:along,size:[bridge.width+0.2,0.15,2.15],slot: .roof)
        }
        for side: Float in [-1,1] {
            let edge = z+side*0.91
            for level in [y+0.20,y+1.04] {
                steel.beam(point(-half,level,edge),point(half,level,edge),width:0.095,depth:0.12,slot: .green)
            }
            let height: Float = bridge.covered ? 2.39 : 1.04
            for x in stride(from:-half,through:half,by:0.90) {
                steel.box(point(x,y+height/2,edge),along:along,size:[0.08,height,0.095],slot: .green)
            }
        }
    }

    private func flight(_ stair: ElevatedRail.Station.Stair,_ steel: RailSteelwork,_ signs: CityBatch) {
        let delta = stair.high-stair.low, run = length(delta), u = delta/run
        let forward = SIMD3<Float>(u.x,0,u.y), side = SIMD3<Float>(u.y,0,-u.x)
        let origin = SIMD3<Float>(stair.low.x,0.13,stair.low.y)
        let rise = topOfStairs-origin.y, steps = 24
        func step(_ x: Float,_ t: Float,_ clearance: Float = 0) -> SIMD3<Float> {
            origin+forward*(run*t)+side*x+SIMD3(0,rise*t+clearance,0)
        }
        for i in 0..<steps {
            let t = (Float(i)+0.5)/Float(steps)
            steel.box(step(0,t),along:forward,size:[stair.width,rise/Float(steps),run/Float(steps)],slot: .tread)
        }
        // A tiled service enclosure fits inside the solid stair footprint.
        let wallLength = min(4.4,run*0.48)
        let wall = origin+forward*(run-wallLength/2)
        steel.box(wall+SIMD3(0,1.04,0),along:forward,size:[stair.width-0.08,1.94,wallLength],
                  slot: .wall,divisions:[1,3,4])
        for h: Float in [0.05,2.04] {
            steel.box(wall+SIMD3(0,h,0),along:forward,size:[stair.width,0.16,wallLength],slot: .green)
        }
        for edge in [-stair.width/2,stair.width/2] {
            // Carry the upper landing down to the tiled plinth.
            let column = topOfStairs-2.04-origin.y
            steel.box(step(edge,1,-column/2)-forward*0.09,along:forward,size:[0.17,column,0.18],
                      slot: .green,divisions:[1,3,1])
            steel.beam(step(edge,0,-0.09),step(edge,1,-0.09),width:0.16,depth:0.35,slot: .green,segments:6)
            steel.beam(step(edge,0,1.04),step(edge,1,1.04),width:0.09,depth:0.09,slot: .cream,segments:6)
            steel.beam(step(edge,0.01,0.47),step(edge,0.99,0.47),width:0.05,depth:0.79,slot: .roof,segments:5)
            steel.beam(step(edge,0,2.88),step(edge,1,2.88),width:0.14,depth:0.18,slot: .green,segments:5)
            for t: Float in [0.035,0.35,0.67,0.99] {
                steel.box(step(edge,t,1.44),along:forward,size:[0.12,2.88,0.12],slot: .green,divisions:[1,3,1])
            }
        }
        steel.beam(step(0,0,2.96),step(0,1,2.96),width:stair.width+0.45,depth:0.095,slot: .roof,segments:5)
        // The entire nameplate sits in front of the sloped eave beams.
        let width = stair.width+0.27
        plate(at:step(0,0,2.91-width/8)-forward*0.14,right:-side,width:width,steel,signs)
    }

    private func plate(at center: SIMD3<Float>,right: SIMD3<Float>,width: Float,
                       _ steel: RailSteelwork,_ batch: CityBatch) {
        let up = SIMD3<Float>(0,1,0), forward = simd_cross(right,up)
        steel.box(center,along:forward,size:[width+0.06,width/4+0.06,0.22],slot: .green)
        for side: Float in [-1,1] {
            let n = forward*side, p = center+n*0.117
            let w = right*(side*width/2), h = up*(width/8)
            batch.vertex(p-w-h,n,[0,1],1)
            batch.vertex(p+w-h,n,[1,1],1)
            batch.vertex(p+w+h,n,[1,0],1)
            batch.vertex(p-w+h,n,[0,0],1)
            batch.quad(0)
        }
    }
}
