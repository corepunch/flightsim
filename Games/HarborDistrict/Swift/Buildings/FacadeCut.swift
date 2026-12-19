import simd

/// Metres in the wall plane. Glass damage and masonry share these exact edges.
struct FacadeRect: Hashable {
    var l,r,b,t: Float
    var width: Float { r-l }
    var height: Float { t-b }
    var center: Vec { [(l+r)/2,(b+t)/2] }
    func contains(_ p: Vec) -> Bool { p.x>l && p.x<r && p.y>b && p.y<t }
}

/// A prism cut into a wall along local +Z. The caller supplies the back
/// surface (glass, a door or a rear wall), or leaves a through passage.
struct FacadeCut {
    let rect: FacadeRect
    let depth: Float
    var arched = false

    enum Edge { case left, right, head, sill }
    typealias Point = SIMD3<Float>
    struct Surface {
        let edge: Edge
        let origin, across, up: Point
        var normal: Point { simd_normalize(simd_cross(up,across)) }
    }

    private var spring: Float { arched ? rect.t-min(rect.height,rect.width/2) : rect.t }

    // Emit both endpoints exactly so the soffit and the wall share a seam.
    fileprivate func crown(_ span: (Vec,Vec) -> Void) {
        let y = spring
        var start = Vec(rect.l,y)
        if arched {
            let radius = Vec(rect.width/2,rect.t-y)
            for i in 1..<12 {
                let angle = Float(i)*Float.pi/12
                let end = i==6 ? Vec(rect.center.x,rect.t) : Vec(rect.center.x,y)+radius*Vec(-cos(angle),sin(angle))
                span(start,end)
                start = end
            }
        }
        span(start,[rect.r,y])
    }

    func reveals(_ emit: (Surface) -> Void) {
        guard depth>0, rect.width>0, rect.height>0 else { return }
        let inward = Point(0,0,depth), vertical = Point(0,spring-rect.b,0)
        if vertical.y>0 {
            emit(Surface(edge:.left,origin:[rect.l,rect.b,0],across:inward,up:vertical))
            emit(Surface(edge:.right,origin:[rect.r,rect.b,depth],across:-inward,up:vertical))
        }
        crown { a,b in
            emit(Surface(edge:.head,origin:[a.x,a.y,depth],across:[b.x-a.x,b.y-a.y,0],up:-inward))
        }
        emit(Surface(edge:.sill,origin:[rect.l,rect.b,0],across:[rect.width,0,0],up:inward))
    }
}

/// Subtract one storey's ordered, disjoint openings left to right. Full
/// courses above and below a row stay continuous across all its windows.
struct FacadeBand {
    private(set) var remaining: FacadeRect

    init(_ wall: FacadeRect) { remaining = wall }

    mutating func subtract(_ cut: FacadeCut, panel: (FacadeRect,Bool) -> Void,
                           spandrel: (Vec,Vec,Float) -> Void) {
        let wall = remaining, hole = cut.rect
        if hole.l>wall.l { panel(.init(l:wall.l,r:hole.l,b:wall.b,t:wall.t),false) }
        if hole.b>wall.b { panel(.init(l:hole.l,r:hole.r,b:wall.b,t:hole.b),true) }
        if hole.t<wall.t { panel(.init(l:hole.l,r:hole.r,b:hole.t,t:wall.t),false) }
        if cut.arched { cut.crown { a,b in spandrel(a,b,hole.t) } }
        remaining.l = hole.r
    }
}

extension ElevationBuilder {
    func masonryPanel(_ rect: FacadeRect, at z: Float = 0) {
        facadePanel(rect.l,rect.r,rect.b,rect.t,z)
    }

    /// Keep rectangular remnants in the wall contact pass. At a curved
    /// head the triangles follow the same chords as the vaulted ceiling.
    func subtract(_ cut: FacadeCut, from band: inout FacadeBand, at z: Float = 0) {
        band.subtract(cut) { rect,below in
            facadePanel(rect.l,rect.r,rect.b,rect.t,z,part:below ? .foot : .pier)
        } spandrel: { a,b,top in
            let normal = Point(0,0,-1), offset = self.origin
            func point(_ v: Vec) {
                let p = Point(v.x,v.y,z)
                let u = (v.x-cut.rect.l)/cut.rect.width
                let uv = plan.facadeFit.pierUV(u,(plan.top-v.y)/floorHeight)
                shell.vertex(offset+world(p),world(normal),uv,shade(p,normal))
            }
            if a.y<top {
                point(a); point([a.x,top]); point([b.x,top])
                shell.triangle(plan.facadeImage.wallSlot)
            }
            if b.y<top {
                point(a); point([b.x,top]); point(b)
                shell.triangle(plan.facadeImage.wallSlot)
            }
        }
    }

    func windowBand(_ l: Float,_ r: Float,_ y: Float,_ sill: Float,_ head: Float) -> FacadeBand {
        facadePanel(l,r,y,sill,part:.foot)
        facadePanel(l,r,head,y+floorHeight,part:.head)
        return FacadeBand(.init(l:l,r:r,b:sill,t:head))
    }

    /// Recesses share the same winding and metre-scale UVs.
    func lining(_ cut: FacadeCut,_ batch: CityBatch,_ slot: Int, at z: Float = 0,
                sill: Int? = nil, contact: Float = 1, headLight: Float = 1) {
        cut.reveals { surface in
            let material: Int, tint: SIMD4<Float>
            switch surface.edge {
            case .left: material = slot; tint = [1,1,contact,contact]
            case .right: material = slot; tint = [contact,contact,1,1]
            case .head:
                material = slot; tint = [contact,headLight,headLight,contact]
            case .sill:
                guard let sill else { return }
                material = sill; tint = [1,contact,contact,1]
            }
            let a = surface.origin+Point(0,0,z), d = a+surface.across
            face(batch,material,a,a+surface.up,d+surface.up,d,surface.normal,
                 [simd_length(surface.across),simd_length(surface.up)],.zero,tint)
        }
    }
}
