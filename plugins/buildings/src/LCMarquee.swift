import simd

/// The front edge runs from the viewer's right to left. Use its arc length
/// for the lettering so it stays continuous over a faceted nose.
enum MarqueeStyle {
    case deco, rounded, hotel, weathered

    var edge: Float { self == .deco || self == .rounded ? 0.105 : 0.065 }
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
        let cinema = style == .deco || style == .rounded
        let edge = detail == .skyline ? 0 : rect.height*style.edge
        let trim: Int
        switch style {
        case .deco: trim = CityMesh.redAwning
        case .rounded: trim = CityMesh.greenAwning
        case .hotel: trim = CityMesh.ochreAwning
        case .weathered: trim = CityMesh.guardCap
        }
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
        case .hotel, .weathered:
            path = [a,[l,-depth],[r,-depth],d]
        }
        if close { contacts?.solids.append(HarborAOBox(low:[l,b,-depth],high:[r,t,0])) }
        caps(path,b,t,depth)
        let lengths = zip(path,path.dropFirst()).map { distance($0,$1) }
        let total = lengths.reduce(0,+)
        var covered: Float = 0
        for (i,length) in lengths.enumerated() {
            let p = path[i], q = path[i+1]
            rim(p,q,b,b+edge,trim)
            rim(p,q,t-edge,t,trim)
            let low = b+edge, high = t-edge
            if cinema {
                let short = style == .deco && i != 1
                let pixels: Float = short ? 120 : 376
                let offset = style == .rounded ? pixels*covered/total : 0
                let extent = style == .rounded ? pixels*length/total : pixels
                let slot = style == .rounded ? CityMesh.theatrePrint : CityMesh.cinemaPrint
                rim(p,q,low,high,slot,size:[-extent/512,56/256],
                    origin:[((short ? 508 : 380)-offset)/512,Float(show*64+4)/256])
                covered += length
            } else if i == 1 && style == .weathered {
                let (size,start) = art.uv(side:false)
                if close {
                    // Replacement panels sit slightly out of register. Keep
                    // the offset inside the four-pixel bleed on the print.
                    let cuts: [Float] = [0,0.31,0.62,1]
                    let shifts: [Float] = [0,2,-1]
                    for j in shifts.indices {
                        let x = l+cuts[j]*span, next = l+cuts[j+1]*span
                        let uv = start+Vec(size.x*cuts[j],shifts[j]/1024)
                        let seam: Float = j==0 ? 0 : 0.026
                        if j>0 { panel(upper,CityMesh.blackAwning,x,x+seam,low,high,-depth) }
                        panel(upper,CityMesh.fadedPrint,x+seam,next,low,high,-depth,
                              [size.x*(cuts[j+1]-cuts[j]),size.y],uv,light:[0.82,1,0.72][j])
                    }
                } else { rim(p,q,low,high,CityMesh.fadedPrint,size:size,origin:start) }
            } else if i == 1 {
                let half = min(span,rect.height*(1-2*style.edge)*ShopPrint.aspect)/2
                let u = Vec(l+span/2-half,-depth), v = Vec(l+span/2+half,-depth)
                printSign(art,u,v,low,high)
                for (left,right) in [(p,u),(v,q)] {
                    if detail == .skyline {
                        rim(left,right,low,high,CityMesh.blackAwning)
                        continue
                    }
                    let mid = (low+high)/2
                    rim(left,right,low,mid-0.025,CityMesh.blackAwning)
                    rim(left,right,mid-0.025,mid+0.025,trim)
                    rim(left,right,mid+0.025,high,CityMesh.blackAwning)
                }
            } else {
                rim(p,q,low,high,style == .hotel ? CityMesh.blackAwning : art.paint)
                if close && style == .hotel {
                    let center = (p+q)/2+Vec(i==0 ? -0.009 : 0.009,0)
                    let half = normalize(q-p)*(high-low)*0.4
                    printSign(art,center-half,center+half,low+edge,high-edge,side:true)
                }
            }
        }
        guard close else { return }
        switch style {
        case .hotel:
            // Inset lamps sit inside a dark, continuous ceiling.
            let count = max(2,Int(span/1.6))
            for i in 0..<count {
                let x = l+span*(Float(i)+0.5)/Float(count)
                for z in [-depth*0.28,-depth*0.77] {
                    slab(upper,CityMesh.deckLight,x-0.14,x+0.14,b-0.009,z+0.14,z-0.14)
                }
            }
        case .deco, .rounded:
            for (p,q) in zip(path,path.dropFirst()) {
                let n = normalize(Vec(q.y-p.y,p.x-q.x))
                let strip = n*0.012, y = t-edge/2
                rim(p+strip,q+strip,y-0.018,y+0.018,CityMesh.deckLight)
                let center = Vec(l+span/2,0)
                let u = center+(p-center)*0.87, v = center+(q-center)*0.87
                let y0 = b-0.009
                face(upper,CityMesh.deckLight,[u.x,y0,u.y],[u.x+n.x*0.09,y0,u.y+n.y*0.09],
                     [v.x+n.x*0.09,y0,v.y+n.y*0.09],[v.x,y0,v.y],[0,-1,0],[distance(u,v),0.09])
            }
        case .weathered: break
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
        let edge = detail == .skyline ? 0 : (t-b)*0.08, low = b+edge, high = t-edge
        func strip(_ p: Vec,_ q: Vec,print: Bool = false) {
            let axis = normalize(q-p), center = (p+q)/2
            let length = distance(p,q)
            if print {
                rim(p,q,b,low,shop.art.paint)
                rim(p,q,high,t,shop.art.paint)
                let half = axis*min(length,(t-b)*0.84*ShopPrint.aspect*1.12)/2
                let (size,start) = shop.art.uv(side:false)
                rim(p,center-half,low,high,shop.art.paint)
                rim(center-half,center+half,low,high,CityMesh.litPrint,size:size,origin:start)
                rim(center+half,q,low,high,shop.art.paint)
            } else {
                rim(p,q,b,t,shop.art.paint)
                if close && length>depth+0.01 {
                    let mid = center+Vec(axis.y,-axis.x)*0.01
                    let half = axis*min(length,high-low)*0.47
                    printSign(shop.art,mid-half,mid+half,low,high,side:true)
                }
            }
        }
        strip(u,v,print:true)
        if corner.atEnd {
            strip(a,u)
            strip(v,q)
            strip(q,tip,print:true)
            strip(tip,end)
        } else {
            strip(end,tip)
            strip(tip,q,print:true)
            strip(q,u)
            strip(v,d)
        }
    }
}
