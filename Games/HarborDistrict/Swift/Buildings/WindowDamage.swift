import Foundation
import simd

/// Only touched windows need storage. Keys survive unloading a block and
/// reconstructing its plans at a different detail level.
struct WindowDamage {
    typealias Broken = LCBuildingGenerator.Damage
    struct Hit {
        let cell: Int
        let bay: WindowBay.ID
        let pane: WindowBay.Rect
        let point: SIMD3<Float>
        let time: Float
    }
    private(set) var cells = [Int:Broken]()
    private(set) var hits = [Hit]()

    mutating func strike(city: CityMap, origin: Vec, direction: Vec, reach: Float,
                         height: Float, time: Float) {
        var nearest = reach, obstacleLimit = reach
        var target: Hit?
        for key in city.facadeCells(near:origin,radius:reach) {
            guard let plans = try? city.architecture.plans(key) else { continue }
            for plan in plans where height>plan.bottom && height<plan.top {
                for wall in plan.walls where !wall.runs.isEmpty {
                    let inward = Vec(-wall.along.y,wall.along.x)
                    let incidence = dot(direction,inward)
                    guard incidence>0.15 else { continue }
                    let offset = wall.start-origin
                    let setback = height<plan.floorBase(1) ? (wall.front?.recess.depth ?? 0)-wall.shopProjection(plan) : 0
                    let distance = (dot(offset,inward)+setback)/incidence
                    guard distance>0 && distance<=nearest else { continue }
                    let x = dot(direction*distance-offset,wall.along)
                    guard x>0 && x<wall.width else { continue }
                    guard let bay = wall.window(at:[x,height],plan:plan) else { continue }
                    // Measure reach at the wall. Continue through the reveal to
                    // resolve angled hits on the recessed glass and its bars.
                    let ground = (wall.front != nil || wall.hasBase(plan)) && height<plan.floorBase(1)
                    let inset = bay.inset(plan.style,ground:ground)
                    let along = dot(direction,wall.along)/incidence
                    let local = Vec(x+along*(inset-0.008),height)
                    guard let pane = bay.panes().first(where:{ $0.contains(local) }),
                          pane.contains(local-[along*0.035,0]) else { continue }
                    nearest = distance
                    obstacleLimit = distance
                    let p = origin+direction*(distance+(inset-0.008)/incidence)
                    target = Hit(cell:key,bay:bay.id(wall),pane:pane,point:[p.x,height,p.y],time:time)
                }
            }
        }
        guard let hit = target, cells[hit.cell]?[hit.bay]?.contains(hit.pane) != true else { return }
        // Stop at masonry, balustrades, fixtures and columns before the reveal.
        for d in stride(from:Float(0.06),to:obstacleLimit-0.045,by:0.08) {
            if city.blocks(origin+direction*d,radius:0.025,altitude:height) { return }
        }
        cells[hit.cell,default:[:]][hit.bay,default:[]].insert(hit.pane)
        hits.append(hit)
    }
}

extension WindowDamage.Hit {
    /// One transient batch for all loose shards. Evaluate from the impact time
    /// so the arc and spin stay the same at different render frame rates.
    func debris(_ batch: CityBatch,age: Float) {
        let u = SIMD3<Float>(bay.along.x,0,bay.along.y)
        let up = SIMD3<Float>(0,1,0)
        let normal = simd_cross(up,u)
        let width = min(pane.width,1.3), height = min(pane.height,1.4)
        // Loose glass reflects the street without the window reveal around it.
        let uv = WindowBay.glassCode(exposure:100)+0.375
        let light = SIMD4<Float>(1,0,0,1)
        for i in 0..<24 {
            let phase = Float(i)*2.39996323
            let a = sin(phase), b = cos(phase)
            let radius = sqrt(Float(i+1)/24)
            let velocity = u*(a*1.4)+up*(b*1.6+0.34)+normal*(0.6+radius)
            let origin = point+(u*(a*width)+up*(b*height))*(radius*0.35)
            let center = origin+velocity*age-up*(4.905*age*age)
            let rotation = simd_quatf(angle:phase+age*(8+Float(i)),axis:simd_normalize(u*a+up*b+normal*0.3))
            let size = (0.045+0.108*radius)*min(1,max(0,(0.9-age)*5))
            let n = rotation.act(normal)
            let x = rotation.act(u)*size, y = rotation.act(up)*size
            let start = batch.vertex(center-x*0.45,n,uv,light)
            batch.vertex(center+y,n,uv,light)
            batch.vertex(center+x*0.56-y*0.54,n,uv,light)
            batch.triangle(45)
            batch.triangle(45,start+2,start+1,start)
        }
    }
}

/// The game and its tools resolve the same packaged catalogue.
enum LCBuildingResources {
    static let directory = try! HarborData.dataDirectory().appendingPathComponent("Architecture",isDirectory:true)
}
