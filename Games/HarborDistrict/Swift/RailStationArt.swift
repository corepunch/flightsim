import simd

/// Street entrances climb to a common mezzanine below the running rails.
/// The two platforms and their transfer bridges leave the train envelope clear.
struct RailStationArt {
    let station: ElevatedRail.Station
    let railHeight: Float
    private let roofMaterial = 8
    private let iron = 11
    private let wood = 7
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
        steel.box(point(middle.x,topOfStairs-0.16,middle.y),along:along,size:[span.x,0.32,span.y],slot:iron,
                  divisions:[8,1,4],overhead:true)
        for z in [middle.y-span.y/2,middle.y+span.y/2] {
            steel.box(point(middle.x,topOfStairs-0.26,z),along:along,size:[span.x,0.78,0.23],slot:iron,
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
        steel.box(point(x,y-0.19,(start+end)/2),along:along,size:[deck.width,0.38,end-start],slot:wood,divisions:[2,1,22],overhead:true)
        if deck.tactile {
            steel.box(point(x-side*(deck.width/2-0.09),y+0.012,(start+end)/2),along:along,
                      size:[0.18,0.03,end-start],slot:CityMesh.warning)
        }
        steel.beam(point(edge,y+1.16,start),point(edge,y+1.16,end),width:0.07,depth:0.07)
        steel.beam(point(edge,y+0.23,start),point(edge,y+0.23,end),width:0.065,depth:0.08)
        for z in stride(from:start,to:end,by:2.6) {
            steel.box(point(edge,y+0.62,z),along:along,size:[0.085,1.24,0.085],slot:iron,divisions:[1,3,1])
        }
        if deck.shelter {
            let roofBottom = y+2.86, half = deck.width/2+0.34
            let inset = (end-start)*0.1, roofStart = start+inset, roofEnd = end-inset
            for offset: Float in [-half,half] {
                let eave = x+offset, middle = (start+end)/2
                steel.beam(point(eave,roofBottom,roofStart),point(eave,roofBottom,roofEnd),width:0.17,depth:0.16)
                steel.beam(point(eave,roofBottom+0.06,middle),point(x,roofBottom+1.04,middle),
                           width:roofEnd-roofStart,depth:0.11,slot:roofMaterial,segments:3)
            }
            steel.beam(point(x,roofBottom+1.04,roofStart),point(x,roofBottom+1.04,roofEnd),width:0.13,depth:0.12)
            for z in stride(from:roofStart,to:roofEnd,by:5) {
                steel.box(point(edge,y+1.46,z),along:along,size:[0.16,2.92,0.18],slot:iron,divisions:[1,4,1])
                steel.beam(point(edge,y+2.12,z),point(x-side*0.52,roofBottom+0.13,z),width:0.12,depth:0.15)
                steel.beam(point(x-half,roofBottom,z),point(x+half,roofBottom,z),width:0.105,depth:0.14)
            }
        }
        let count = max(1,Int((end-start)/35))
        for i in 0..<count {
            let z = start+(Float(i)+0.5)*(end-start)/Float(count)
            let p = point(edge,y+1.79,z)
            steel.box(p,along:along,size:[0.095,0.43,3.8],slot:41)
            label(at:p+across*(side*0.053),right:along*(-side),width:3.8,height:0.30,signs)
        }
    }

    private func crossing(_ bridge: ElevatedRail.Station.Bridge,_ steel: RailSteelwork) {
        let z = bridge.offset, half = bridge.width/2
        let y = railHeight+4.18
        steel.box(point(0,y,z),along:along,size:[bridge.width,0.29,1.88],slot:iron)
        if bridge.covered {
            steel.box(point(0,y+2.44,z),along:along,size:[bridge.width+0.2,0.15,2.15],slot:roofMaterial)
        }
        for side: Float in [-1,1] {
            let edge = z+side*0.91
            for level in [y+0.20,y+1.04] {
                steel.beam(point(-half,level,edge),point(half,level,edge),width:0.095,depth:0.12)
            }
            let height: Float = bridge.covered ? 2.39 : 1.04
            for x in stride(from:-half,through:half,by:0.90) {
                steel.box(point(x,y+height/2,edge),along:along,size:[0.08,height,0.095],slot:iron)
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
            steel.box(step(0,t),along:forward,size:[stair.width,0.17,run/Float(steps)+0.06],slot:wood)
        }
        for edge in [-stair.width/2,stair.width/2] {
            steel.beam(step(edge,0,-0.09),step(edge,1,-0.09),width:0.16,depth:0.35,segments:6)
            steel.beam(step(edge,0,1.04),step(edge,1,1.04),width:0.074,depth:0.083,segments:6)
            for t in stride(from:Float(0),through:1.01,by:1/12) {
                steel.box(step(edge,t,0.55),along:forward,size:[0.066,1.10,0.066],slot:iron)
            }
            for t: Float in [0.06,0.54,0.98] {
                steel.box(step(edge,t,1.48),along:forward,size:[0.105,2.96,0.105],slot:iron,divisions:[1,3,1])
            }
        }
        steel.beam(step(0,0.015,2.96),step(0,1,2.96),width:stair.width+0.45,depth:0.095,slot:roofMaterial,segments:5)
        let sign = step(0,0.045,2.68), right = -side
        steel.box(sign,along:forward,size:[stair.width+0.24,0.54,0.14],slot:41)
        label(at:sign-forward*0.079,right:right,width:stair.width,height:0.36,signs)
        label(at:sign+forward*0.079,right:-right,width:stair.width,height:0.36,signs)
    }

    private func label(at center: SIMD3<Float>,right: SIMD3<Float>,width: Float,height limit: Float,_ batch: CityBatch) {
        let text = station.name.uppercased()
        let height = min(limit,width/(Float(text.count-1)*0.61+1))
        let normal = simd_cross(right,SIMD3<Float>(0,1,0)), grid = Vec(16,7)
        let pitch = height*0.61, h = SIMD3<Float>(0,height/2,0), w = right*height/2
        for (i,key) in text.enumerated() {
            let p = center+right*(Float(i)*pitch-Float(text.count-1)*pitch/2)
            let uv = RoadFace.glyphOrigin(key)
            batch.vertex(p-w-h,normal,(uv+[0,1])/grid,1)
            batch.vertex(p+w-h,normal,(uv+[1,1])/grid,1)
            batch.vertex(p+w+h,normal,(uv+[1,0])/grid,1)
            batch.vertex(p-w+h,normal,uv/grid,1)
            batch.quad(CityMesh.letters)
        }
    }
}
