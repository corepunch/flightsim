import Foundation
import simd

/// A window in wall coordinates. The collision query and both mesh levels
/// use the same apertures, including the masonry around shop transoms.
struct WindowBay {
    typealias Rect = FacadeRect

    struct ID: Hashable {
        let start,along: Vec
        let rect: Rect
    }
    let rect: Rect
    let depth: Float
    var layout = 0

    func cut(depth limit: Float? = nil) -> FacadeCut {
        FacadeCut(rect:rect,depth:limit ?? depth)
    }

    func id(_ wall: RegionalBuilding.Wall) -> ID {
        ID(start:wall.start,along:wall.along,rect:rect)
    }

    func inset(_ style: RegionalBuilding.Style,ground: Bool) -> Float {
        if depth==0 { return 0 }
        // The renderer and angled hits use the same setback for glazed doors.
        if ground && (12...14).contains(layout) { return min(0.42,depth) }
        if ground { return 0.14 }
        return style == .historic || style == .office || style == .tenement ? 0.22 : 0.16
    }

    // The glass shader reads exposure and wear from the integer UV coordinates.
    static func glassCode(exposure: Int,shift: Int = 0,wear: Int = 0) -> Vec {
        Vec(Float(exposure),Float(shift*4+wear))+0.125
    }

    static func front(_ opening: RegionalBuilding.Opening,_ lintel: Float) -> Self {
        var rect = Rect(l:opening.left,r:opening.right,b:opening.sill,t:lintel)
        if opening.layout == 1 || opening.layout == 2 {
            let w = rect.width, h = rect.height
            rect.l += w*0.11
            rect.r = opening.left+w*0.89
            rect.b = lintel-h*0.96
            rect.t = lintel-h*0.22
        }
        return Self(rect:rect,depth:opening.depth,layout:opening.layout)
    }

    struct Row {
        let run: RegionalBuilding.Run
        let floor: Int
        let secondary: Bool
        let pitch,inset,sill,head: Float

        init(_ plan: RegionalBuilding,_ run: RegionalBuilding.Run,_ floor: Int,secondary: Bool) {
            self.run = run
            self.floor = floor
            self.secondary = secondary
            pitch = (run.right-run.left)/Float(run.count)
            let base = plan.floorBase(floor), height = plan.floorBase(floor+1)-base
            let fit = plan.facadeFit
            if floor==0 && plan.bottom<plan.street && plan.use != .garage {
                inset = 0.055
                sill = plan.street+0.46
                head = plan.street+min(height-0.34,2.78)
                return
            }
            inset = fit.left
            // Keep masonry between guest rooms while fitting the complete photo to the reveal.
            let trim = plan.use == .hotel ? max(0,fit.sill-fit.head-0.55)*0.5 : 0
            sill = base+(1-fit.sill+trim)*height
            head = base+(1-fit.head-trim)*height
        }

        func bay(_ i: Int) -> WindowBay? {
            let index = secondary ? i*2+(floor==0 ? 1 : 0) : i
            let depth = Float(run.clearance[index])/80
            if depth==0 && floor==0 && secondary { return nil }
            let a = run.left+(Float(i)+inset)*pitch
            let b = run.left+(Float(i+1)-inset)*pitch
            return WindowBay(rect:Rect(l:a,r:b,b:sill,t:head),depth:depth)
        }
    }

    /// The frame defines the glass cuts. Intact windows use one continuous
    /// sheet under the bars. Only a hit or a damaged bay needs the pieces.
    func panes() -> [Rect] {
        var pieces = [rect]
        bars { bar,vertical in
            var next = [Rect]()
            for part in pieces {
                if vertical && bar.b <= part.b && bar.t >= part.t && bar.r>part.l && bar.l<part.r {
                    if part.l<bar.l { next.append(Rect(l:part.l,r:bar.l,b:part.b,t:part.t)) }
                    if part.r>bar.r { next.append(Rect(l:bar.r,r:part.r,b:part.b,t:part.t)) }
                } else if !vertical && bar.t>part.b && bar.b<part.t {
                    if part.b<bar.b { next.append(Rect(l:part.l,r:part.r,b:part.b,t:bar.b)) }
                    if part.t>bar.t { next.append(Rect(l:part.l,r:part.r,b:bar.t,t:part.t)) }
                } else {
                    next.append(part)
                }
            }
            pieces = next
        }
        return pieces.filter { $0.width>0.001 && $0.height>0.001 }
    }

    var meeting: Float { layout==13 ? rect.width/2 : layout==14 ? rect.width-0.95 : rect.width }

    func bars(_ emit: (Rect,Bool) -> Void) {
        let w = rect.width, h = rect.height
        func stile(_ x: Float,_ width: Float = 0.064,_ low: Float = 0) {
            emit(Rect(l:rect.l+x-width/2,r:rect.l+x+width/2,b:rect.b+low,t:rect.t),true)
        }
        func rail(_ y: Float,_ height: Float = 0.065) {
            emit(Rect(l:rect.l,r:rect.r,b:rect.b+y,t:rect.b+y+height),false)
        }
        if layout==0 {
            let edge: Float = 0.055
            rail(0,edge)
            rail(h-edge,edge)
            stile(edge/2,edge)
            stile(w-edge/2,edge)
            if w>=1.5 && w>=h*0.7 { stile(w/2) }
            else if h>1.65 { rail(h*0.72) }
            return
        }
        if layout==1 || layout==2 {
            let n = layout==1 ? 3 : 2
            rail(h-0.38)
            for i in 1..<n { stile(w*Float(i)/Float(n)) }
            return
        }
        let door = layout>=12
        let jamb: Float = door ? 0.075 : 0.045
        rail(h-jamb,jamb)
        rail(0,door ? 0.18 : jamb)
        stile(jamb/2,jamb)
        stile(w-jamb/2,jamb)
        switch layout {
        case 4:
            let side = min(0.43,w*0.22)
            stile(side,0.055)
            stile(w-side,0.055)
        case 5:
            stile(w/2,0.085)
            rail(h*0.47,0.082)
        case 6,9:
            let cafe = layout==6
            let n = (cafe ? [3,5,7] : [2,3,5])[w<2.1 ? 0 : w<3.2 ? 1 : 2]
            if cafe { rail(h-0.44) }
            else { rail(h/3,0.042); rail(h*2/3,0.042) }
            for i in 1..<n { stile(w*Float(i)/Float(n),cafe ? 0.038 : 0.042,cafe ? h-0.41 : 0) }
        case 12...14:
            if layout != 12 { stile(meeting,0.09) }
            rail(h-0.33,0.08)
        default: break
        }
    }
}

extension RegionalBuilding.Wall {
    func window(at point: Vec, plan: RegionalBuilding) -> WindowBay? {
        guard !runs.isEmpty, !plan.use.open else { return nil }
        let floor = plan.floorIndex(at:point.y)
        if plan.use == .garage && (floor != 0 || front == nil) { return nil }
        guard floor<plan.floors, front != nil || floor>=firstFloor(plan) else { return nil }
        if roofBand(plan)?.contains(floor)==true { return nil }
        if let front, floor==0 {
            for opening in front.openings where opening.layout<16 {
                let bay = WindowBay.front(opening,front.lintel)
                if bay.rect.contains(point) { return bay }
            }
            return nil
        }
        for run in runs where run.count>0 && point.x>=run.left && point.x<run.right {
            let row = WindowBay.Row(plan,run,floor,secondary:front==nil)
            let i = min(run.count-1,Int((point.x-run.left)/row.pitch))
            if let bay = row.bay(i), bay.rect.contains(point) { return bay }
        }
        return nil
    }
}

/// Only touched windows need storage. Keys survive unloading a block and
/// reconstructing its plans at a different detail level.
struct WindowDamage {
    typealias Broken = [WindowBay.ID:Set<WindowBay.Rect>]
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
                    let setback = height<plan.floorBase(1) ? wall.front?.recess.depth ?? 0 : 0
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
