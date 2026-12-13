import Foundation
import simd

/// Walking, swimming and the visible sand all use the same height field.
enum Coast {
    static let seaLevel: Float = -1.15
    static let beaches: [(center:Vec,yaw:Float)] = [
        (Vec(-48,-138),0),(Vec(0,-138),0),(Vec(48,-138),0),
        (Vec(138,0),.pi/2),(Vec(0,138),.pi),(Vec(-138,48),-.pi/2)
    ]
    static let umbrellas = beaches.flatMap { p,yaw -> [Vec] in
        let sea = forward(yaw), along = Vec(-sea.y,sea.x)
        return [p-along*12-sea*8,p-along*6-sea*5,p+along*6-sea*8,p+along*13-sea*6]
    }
    static let trees = beaches.flatMap { p,yaw -> [Vec] in
        let sea = forward(yaw), along = Vec(-sea.y,sea.x)
        return [p-along*17-sea*10,p+along*9-sea*11,p+along*20-sea*9]
    }

    static func outsideCity(_ p: Vec) -> Float {
        length(simd_max(simd_abs(p)-CityLayout.limit,.zero))
    }

    static func bed(_ p: Vec) -> Float {
        let d = outsideCity(p)
        if d == 0 { return 0 }
        if d < 48 {
            let width = 26 + 3*sin(p.x*0.09+p.y*0.057) + 2*cos(p.y*0.13-p.x*0.03)
            let slope = d/width
            return max(-4,seaLevel*slope - max(0,d-width)*0.20)
        }
        return -4
    }

    static func depth(_ p: Vec) -> Float { max(0,seaLevel-bed(p)) }
    static func swimBlend(_ p: Vec) -> Float { clamp((depth(p)-0.84)/0.42,0,1) }
    static func canRest(_ p: Vec) -> Bool { outsideCity(p)>2 && bed(p)>seaLevel+0.20 }
    static func open(_ p: Vec) -> Bool {
        !trees.contains { simd_length_squared(p-$0)<0.6*0.6 } &&
        !umbrellas.contains { simd_length_squared(p-$0)<0.40*0.40 }
    }

    /// Keep a clear path along the tideline, below the umbrellas.
    static func visitors() -> [Pedestrian] {
        let cast: [Appearance] = [.woman,.street,.local,.woman]
        var result: [Pedestrian] = []
        for (start,yaw) in beaches {
            let sea = forward(yaw), along = Vec(-sea.y,sea.x)
            for i in cast.indices {
                let p = start + along*Float(7*i-11) - sea*Float(i%3)
                var person = Pedestrian(id:"beach-\(result.count)",position:p,yaw:yaw,appearance:cast[i])
                if i.isMultiple(of:2) {
                    let route = [p,p+along*9,p+along*9+sea*2,p+sea*2]
                    person.patrol(Patrol(route:route,speed:1.04+Float(i)*0.09,next:1))
                }
                result.append(person)
            }
        }
        return result
    }
}
