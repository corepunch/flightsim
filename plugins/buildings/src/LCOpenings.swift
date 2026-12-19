import simd

/// Metres in the wall plane. Glass damage and masonry share these exact edges.
struct FacadeRect: Hashable {
    var l,r,b,t: Float
    var panel: LCPanel { LCPanel(l:l,r:r,b:b,t:t) }
    var width: Float { r-l }
    var height: Float { t-b }
    var center: SIMD2<Float> { [(l+r)/2,(b+t)/2] }
    func contains(_ p: SIMD2<Float>) -> Bool { p.x>l && p.x<r && p.y>b && p.y<t }
}

/// A prism cut into a wall along local +Z. The caller supplies the back
/// surface (glass, a door or a rear wall), or leaves a through passage.
struct FacadeCut {
    let rect: FacadeRect
    let depth: Float
    var arched = false

    enum Edge { case left, right, head, base }
    typealias Point = SIMD3<Float>
    struct Surface {
        let edge: Edge
        let origin, across, up: Point
        var normal: Point { simd_normalize(simd_cross(up,across)) }
    }

    private var spring: Float { arched ? rect.t-min(rect.height,rect.width/2) : rect.t }

    // Emit both endpoints exactly so the soffit and the wall share a seam.
    fileprivate func crown(_ span: (SIMD2<Float>,SIMD2<Float>) -> Void) {
        let y = spring
        var start = SIMD2<Float>(rect.l,y)
        if arched {
            let radius = SIMD2<Float>(rect.width/2,rect.t-y)
            for i in 1..<12 {
                let angle = Float(i)*Float.pi/12
                let end = i==6 ? SIMD2<Float>(rect.center.x,rect.t) : SIMD2<Float>(rect.center.x,y)+radius*SIMD2<Float>(-cos(angle),sin(angle))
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
        emit(Surface(edge:.base,origin:[rect.l,rect.b,0],across:[rect.width,0,0],up:inward))
    }
}

/// Subtract one storey's ordered, disjoint openings left to right. Full
/// courses above and below a row stay continuous across all its windows.
struct FacadeBand {
    enum Part { case bay, glass, head, pier, foot }
    private(set) var remaining: FacadeRect

    init(_ wall: FacadeRect) { remaining = wall }

    mutating func subtract(_ cut: FacadeCut, panel: (FacadeRect,FacadeBand.Part) -> Void,
                           spandrel: (SIMD2<Float>,SIMD2<Float>,Float) -> Void) {
        let parts = LCCutPanel(remaining.panel,cut.rect.panel)
        func emit(_ p: LCPanel,_ part: FacadeBand.Part) {
            if LCPanelValid(p) { panel(.init(l:p.l,r:p.r,b:p.b,t:p.t),part) }
        }
        emit(parts.left,.pier)
        emit(parts.foot,.foot)
        emit(parts.head,.head)
        if cut.arched { cut.crown { a,b in spandrel(a,b,cut.rect.t) } }
        remaining.l = parts.right.l
    }
}
