import simd

/// The front edge runs from the viewer's right to left. Use its arc length
/// for the lettering so it stays continuous over a faceted nose.
enum MarqueeStyle {
    case deco, rounded, hotel, weathered

    static let weatheredEdge: Float = 0.065
}

extension ElevationBuilder {
    private func rim(_ a: Vec,_ b: Vec,_ bottom: Float,_ top: Float,_ slot: Int,
                     size: Vec? = nil,origin: Vec = .zero) {
        let v = b-a, width = length(v)
        guard width>0.001, top>bottom else { return }
        let n = Point(v.y,0,-v.x)/width
        face(upper,slot,[a.x,bottom,a.y],[a.x,top,a.y],[b.x,top,b.y],[b.x,bottom,b.y],
             n,size ?? Vec(width,top-bottom),origin)
    }

    /// The two caps share the same convex outline. Wall contact darkens
    /// the first course of the soffit and the back of the zinc roof.
    private func caps(_ outline: [Vec],_ bottom: Float,_ top: Float,_ depth: Float) {
        for lid in [true,false] {
            let normal = Point(0,lid ? 1 : -1,0)
            let slot = lid ? CityMesh.marqueeRoof : CityMesh.blackAwning
            let first = upper.vertexCount
            for (i,p) in outline.enumerated() {
                let v = Point(p.x,lid ? top : bottom,p.y)
                let light: Float = i==0 || i==outline.count-1 ? 0.44 : (lid ? 1 : 0.83)
                let index = upper.vertex(origin+world(v),world(normal),p+[0,depth],light*shade(v,normal))
                if i>=2 {
                    if lid { upper.triangle(slot,first,index,index-1) }
                    else { upper.triangle(slot,first,index-1,index) }
                }
            }
        }
    }

    func marquee(_ rect: FacadeRect,_ depth: Float,_ style: MarqueeStyle,_ art: ShopPrint,show: Int) {
        let l = rect.l, r = rect.r, b = rect.b, t = rect.t, span = rect.width
        let a = Vec(l,0), d = Vec(r,0)
        if close { contacts?.solids.append(HarborAOBox(low:[l,b,-depth],high:[r,t,0])) }
        let path: [Vec]
        switch style {
        case .deco:
            let cut = depth*0.44
            path = [a,[l+cut,-depth],[r-cut,-depth],d]
        case .rounded:
            path = (0...6).map { i in
                let angle = Float(i)*Float.pi/6
                if i==0 { return a }
                if i==6 { return d }
                return Vec(l+span*0.5*(1-cos(angle)),-depth*sin(angle))
            }
        case .hotel:
            hotelCanopy(rect,depth,art)
            return
        case .weathered:
            let edge = detail == .skyline ? 0 : rect.height*MarqueeStyle.weatheredEdge
            let u = Vec(l,-depth), v = Vec(r,-depth)
            path = [a,u,v,d]
            caps(path,b,t,depth)
            for (p,q) in zip(path,path.dropFirst()) {
                rim(p,q,b,b+edge,CityMesh.guardCap)
                rim(p,q,t-edge,t,CityMesh.guardCap)
            }
            let (size,start) = art.uv()
            rim(a,u,b+edge,t-edge,art.paint)
            rim(u,v,b+edge,t-edge,CityMesh.fadedPrint,size:size,origin:start)
            rim(v,d,b+edge,t-edge,art.paint)
            return
        }
        caps(path,b,t,depth)
        // Each show has a complete print in both finishes. Carry the same
        // texel across a fold so the rows of bulbs meet at every joint.
        let row = show + (style == .rounded ? 4 : 0)
        let y = Float(row*64+4)
        let lengths = zip(path,path.dropFirst()).map { distance($0,$1) }
        let total = lengths.reduce(0,+)
        var covered: Float = 0, start: Float = 508
        for (i,length) in lengths.enumerated() {
            covered += length
            let end = 508 - 504*(covered/total)
            rim(path[i],path[i+1],b,t,CityMesh.cinemaPrint,
                size:Vec(end-start,56)/512,origin:Vec(start,y)/512)
            start = end
        }
        guard close else { return }
        for (p,q) in zip(path,path.dropFirst()) {
            let n = normalize(Vec(q.y-p.y,p.x-q.x))
            let center = Vec(l+span/2,0)
            let u = center+(p-center)*0.87, v = center+(q-center)*0.87
            let y0 = b-0.009
            face(upper,CityMesh.deckLight,[u.x,y0,u.y],[u.x+n.x*0.09,y0,u.y+n.y*0.09],
                 [v.x+n.x*0.09,y0,v.y+n.y*0.09],[v.x,y0,v.y],[0,-1,0],[distance(u,v),0.09])
        }
    }

    /// The full-width sign includes its metal lips. Unlettered outer strips
    /// turn the corners at the same UVs as the ends of the front face.
    private func hotelCanopy(_ rect: FacadeRect,_ depth: Float,_ art: ShopPrint) {
        let l = rect.l, r = rect.r, b = rect.b, t = rect.t, span = rect.width
        let a = Vec(l,0), u = Vec(l,-depth), v = Vec(r,-depth), d = Vec(r,0)
        caps([a,u,v,d],b,t,depth)
        let y = Float(art.row*64+4)
        func fascia(_ p: Vec,_ q: Vec,_ start: Float,_ end: Float) {
            rim(p,q,b,t,CityMesh.hotelFascia,size:Vec(end-start,56)/512,origin:Vec(start,y)/512)
        }
        fascia(a,u,396,508)
        fascia(u,v,508,4)
        fascia(v,d,4,116)
        guard close else { return }
        // Inset lamps sit inside a dark, continuous ceiling.
        let count = max(2,Int(span/1.6))
        for i in 0..<count {
            let x = l+span*(Float(i)+0.5)/Float(count)
            for z in [-depth*0.28,-depth*0.77] {
                slab(upper,CityMesh.deckLight,x-0.14,x+0.14,b-0.009,z+0.14,z-0.14)
            }
        }
    }
}

extension ElevationBuilder {
    struct ShopCorner {
        let atEnd: Bool
        let along: Vec
        let span, bottom: Float
    }

    /// Only continue onto an exposed display wall with no independent
    /// entrance or tenant. The neighbouring glass must clear the sign.
    func shopCorner(_ shop: ShopFront,head: Float) -> ShopCorner? {
        guard let front = wall.front, front.displayRow, shop.right-shop.left<=14 else { return nil }
        for atEnd in [true,false] where atEnd ? shop.right==width : shop.left==0 {
            let joint = wall.start+wall.along*(atEnd ? width : 0)
            for other in plan.walls where other.front == nil && other.hasBase(plan) && other.width>=4 {
                let end = atEnd ? other.start : other.start+other.along*other.width
                guard distance(joint,end)<0.01, let run = other.runs.first, run.count>0 else { continue }
                let direction = atEnd ? other.along : -other.along
                let local = Vec(dot(direction,wall.along),dot(direction,Vec(-wall.along.y,wall.along.x)))
                guard local.y>0.92 else { continue }
                let bottom = max(front.lintel,WindowBay.ShopRow(plan,run).head,plan.street+2.32)+0.02
                if head-bottom>=0.58 {
                    return ShopCorner(atEnd:atEnd,along:local,span:min(6,other.width*0.48),bottom:bottom)
                }
            }
        }
        return nil
    }

    func wrapSign(_ shop: ShopFront,_ corner: ShopCorner,head: Float) {
        let depth: Float = 0.52, b = corner.bottom, t = min(b+1.12,head-0.04)
        let l = corner.atEnd ? shop.left+0.08 : 0
        let r = corner.atEnd ? width : shop.right-0.08
        let a = Vec(l,0), u = Vec(l,-depth), v = Vec(r,-depth), d = Vec(r,0)
        let joint = Vec(corner.atEnd ? width : 0,projection)
        let turn = Vec(corner.along.y,-corner.along.x)*(corner.atEnd ? depth : -depth)
        let q = joint+turn, end = joint+corner.along*corner.span, tip = end+turn
        if close { contacts?.solids.append(HarborAOBox(low:[l,b,-depth],high:[r,t,0])) }
        caps([a,u,v,d],b,t,depth)
        caps(corner.atEnd ? [joint,v,q] : [joint,q,u],b,t,depth)
        caps(corner.atEnd ? [joint,q,tip,end] : [end,tip,q,joint],b,t,depth)
        // A complete name faces each street. Fold the unlettered ends
        // over the bevel and returns, keeping the sheet borders off the bend.
        let (size,origin) = shop.art.uv()
        func strip(_ p: Vec,_ q: Vec,_ from: Float,_ to: Float) {
            rim(p,q,b,t,CityMesh.cornerFascia,size:Vec((to-from)*size.x,size.y),
                origin:origin+Vec(from*size.x,0))
        }
        let first = corner.atEnd ? [a,u,v] : [end,tip,q]
        let last = corner.atEnd ? [q,tip,end] : [u,v,d]
        let mid = (first[2]+last[0])/2
        let margin: Float = 0.06, inset: Float = 0.015
        strip(first[0],first[1],inset,margin)
        strip(first[1],first[2],margin,1-margin)
        strip(first[2],mid,1-margin,1-inset)
        strip(mid,last[0],inset,margin)
        strip(last[0],last[1],margin,1-margin)
        strip(last[1],last[2],1-margin,1-inset)
    }
}
