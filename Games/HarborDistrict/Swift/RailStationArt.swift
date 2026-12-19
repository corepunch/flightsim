import simd

/// Street entrances climb to a common mezzanine below the running rails.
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
        steel.array(count:2,translation:along*span.y) {
            let z = middle.y-span.y/2
            steel.box(point(middle.x,topOfStairs-0.26,z),along:along,size:[span.x,0.78,0.23],slot: .green,
                      divisions:[8,2,1],overhead:true)
        }
        for deck in station.platforms { platform(deck,steel,signs) }
        for stair in station.stairs { flight(stair,steel,signs) }
    }

    private func platform(_ deck: ElevatedRail.Station.Platform,_ steel: RailSteelwork,_ signs: CityBatch) {
        let start = deck.start, end = deck.end, x = deck.offset
        let side: Float = x>0 ? 1 : -1
        let y = railHeight+1.02, edge = x+side*(deck.width/2-0.02)
        let middle = (start+end)/2
        steel.box(point(x,y-0.19,middle),along:along,size:[deck.width,0.38,end-start],slot: .boards,divisions:[2,1,22],overhead:true)
        if deck.tactile {
            steel.box(point(x-side*(deck.width/2-0.23),y+0.012,middle),along:along,
                      size:[0.46,0.03,end-start],slot: .tactile,divisions:[1,1,18])
        }
        steel.box(point(x-side*(deck.width/2-0.02),y-0.23,middle),along:along,
                  size:[0.055,0.34,end-start],slot: .cream,divisions:[1,1,18])
        steel.array(count:2,translation:[0,0.91,0]) {
            steel.beam(point(edge,y+0.23,start),point(edge,y+0.23,end),width:0.07,depth:0.08,slot: .green)
        }
        let bays = max(1,Int(ceil((end-start)/5)))
        let pitch = (end-start)/Float(bays)
        let spacing = along*pitch
        let sheltered = deck.shelter && bays>2
        // At the open ends only the railing needs support. Interior posts carry the canopy.
        let shortPosts = sheltered ? 2 : bays+1
        let postSpacing = (end-start)/Float(shortPosts-1)
        func post(_ z: Float,height: Float) {
            steel.box(point(edge,y+height/2,z),along:along,size:[0.15,height,0.15],slot: .cream,divisions:[1,3,1])
        }
        steel.array(count:shortPosts,translation:along*postSpacing) {
            post(start,height:1.16)
        }
        steel.array(count:bays,translation:spacing) {
            steel.box(point(edge,y+0.58,start+pitch/2),along:along,size:[0.07,1.16,0.07],slot: .green)
        }
        if sheltered {
            let z = start+pitch
            steel.array(count:bays-1,translation:spacing) {
                let inner = x-side*(deck.width/2+0.18)
                post(z,height:2.86)
                steel.beam(point(edge,y+2.01,z),point(x,y+2.78,z),width:0.11,depth:0.14,slot: .cream)
                steel.beam(point(edge+side*0.25,y+2.78,z),point(inner,y+2.78,z),
                           width:0.13,depth:0.16,slot: .cream,capped:false)
                let lamp = point(x,y+2.65,z)
                steel.box(lamp,along:along,size:[0.24,0.12,1.63],slot: .green)
                steel.box(lamp-SIMD3(0,0.075,0),along:along,size:[0.17,0.05,1.48],slot: .diffuser)
            }
            // One windbreak every third bay, starting in the first sheltered bay.
            steel.array(count:bays/3,translation:spacing*3) {
                steel.box(point(edge+side*0.095,y+1.18,z+pitch/2),along:along,
                          size:[0.08,2.24,pitch],slot: .tile,divisions:[1,2,2])
            }
            let half = deck.width/2+0.25, length = end-start-2*pitch+0.42
            let bottom = y+2.87
            steel.array(count:2,translation:across*(2*half)) {
                steel.box(point(x-half,bottom-0.05,middle),along:along,
                          size:[0.13,0.21,length],slot: .green,divisions:[1,1,bays])
            }
            for offset in [-half,half] {
                steel.beam(point(x+offset,bottom,middle),point(x,bottom+0.23,middle),
                           width:length,depth:0.10,slot: .roof,segments:2)
            }
            steel.box(point(x,bottom+0.20,middle),along:along,size:[0.16,0.17,length],slot: .cream)
        }
        let count = max(1,Int((end-start)/22))
        let interval = (end-start)/Float(count), width = min(3.2,interval)
        let bracket = along*(width*0.41)
        let first = point(edge+side*0.045,y+1.87,start+interval/2)
        let signSpacing = along*interval
        steel.array(count:count,translation:signSpacing) {
            steel.array(count:2,translation:bracket*2) {
                steel.box(first-bracket-SIMD3(0,0.40,0),along:along,size:[0.066,0.88,0.07],slot: .green)
            }
        }
        plates(at:first,right:along*side,width:width,count:count,translation:signSpacing,steel,signs)
    }

    private func flight(_ stair: ElevatedRail.Station.Stair,_ steel: RailSteelwork,_ signs: CityBatch) {
        let delta = stair.high-stair.low, run = length(delta), u = delta/run
        let forward = SIMD3<Float>(u.x,0,u.y), side = SIMD3<Float>(u.y,0,-u.x)
        let origin = SIMD3<Float>(stair.low.x,0.13,stair.low.y)
        let rise = topOfStairs-origin.y, steps = 24
        func step(_ x: Float,_ t: Float,_ clearance: Float = 0) -> SIMD3<Float> {
            origin+forward*(run*t)+side*x+SIMD3(0,rise*t+clearance,0)
        }
        let tread = run/Float(steps), riser = rise/Float(steps)
        let advance = forward*tread+SIMD3<Float>(0,riser,0)
        steel.array(count:steps,translation:advance) {
            steel.box(origin+advance/2,along:forward,size:[stair.width,riser,tread],slot: .tread)
        }
        // A tiled service enclosure fits inside the solid stair footprint.
        let wallLength = min(4.4,run*0.48)
        let wall = origin+forward*(run-wallLength/2)
        steel.box(wall+SIMD3(0,1.04,0),along:forward,size:[stair.width-0.08,1.94,wallLength],
                  slot: .wall,divisions:[1,3,4])
        let base: Float = 0.05, cap: Float = 2.04
        steel.array(count:2,translation:[0,cap-base,0]) {
            steel.box(wall+SIMD3(0,base,0),along:forward,size:[stair.width,0.16,wallLength],slot: .green)
        }
        steel.array(count:2,translation:side*stair.width) {
            let edge = -stair.width/2
            // Carry the upper landing down to the tiled plinth.
            let column = topOfStairs-cap-origin.y
            steel.box(step(edge,1,-column/2)-forward*0.09,along:forward,size:[0.17,column,0.18],
                      slot: .green,divisions:[1,3,1])
            steel.beam(step(edge,0,-0.09),step(edge,1,-0.09),width:0.16,depth:0.35,slot: .green,segments:6)
            steel.beam(step(edge,0,1.04),step(edge,1,1.04),width:0.09,depth:0.09,slot: .cream,segments:6)
            steel.beam(step(edge,0.01,0.47),step(edge,0.99,0.47),width:0.05,depth:0.79,slot: .roof,segments:5)
            steel.beam(step(edge,0,2.88),step(edge,1,2.88),width:0.14,depth:0.18,slot: .green,segments:5)
            let first = step(edge,0.035,1.44), last = step(edge,0.99,1.44)
            steel.array(count:4,translation:(last-first)/3) {
                steel.box(first,along:forward,size:[0.12,2.88,0.12],slot: .green,divisions:[1,3,1])
            }
        }
        steel.beam(step(0,0,2.96),step(0,1,2.96),width:stair.width+0.45,depth:0.095,slot: .roof,segments:5)
        // The entire nameplate sits in front of the sloped eave beams.
        let width = stair.width+0.27
        plates(at:step(0,0,2.91-width/8)-forward*0.14,right:-side,width:width,steel,signs)
    }

    private func plates(at first: SIMD3<Float>,right: SIMD3<Float>,width: Float,
                        count: Int = 1,translation: SIMD3<Float> = .zero,
                        _ steel: RailSteelwork,_ batch: CityBatch) {
        let up = SIMD3<Float>(0,1,0), forward = simd_cross(right,up)
        steel.array(count:count,translation:translation) {
            steel.box(first,along:forward,size:[width+0.06,width/4+0.06,0.22],slot: .green)
        }
        // The printed faces share a separate material for each station name.
        for side: Float in [-1,1] {
            let n = forward*side, start = first+n*0.117
            let w = right*(side*width/2), h = up*(width/8)
            for i in 0..<count {
                let p = start+translation*Float(i)
                batch.vertex(p-w-h,n,[0,1],1)
                batch.vertex(p+w-h,n,[1,1],1)
                batch.vertex(p+w+h,n,[1,0],1)
                batch.vertex(p-w+h,n,[0,0],1)
                batch.quad(0)
            }
        }
    }
}
