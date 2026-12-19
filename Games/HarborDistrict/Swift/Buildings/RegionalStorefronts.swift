import Foundation
import simd

/// The same boundaries drive lettering, glazing and door surrounds. Snap to
/// the pier between two openings so a tenant change never bisects a pane.
struct ShopFront {
    enum Sign { case marquee, canvas, portico, plaque }
    let kind: RegionalBuilding.Shop.Kind
    let art: ShopPrint
    let trade: String
    let left, right: Float
    let sign: Sign
    var paint: Int { art.paint }

    var frame: Int {
        switch sign {
        case .marquee, .canvas, .plaque: return CityMesh.guardCap
        case .portico: return 7
        }
    }

    static func layout(_ shops: [RegionalBuilding.Shop],ends: [Float],
                       front: RegionalBuilding.Front,seed: Int,offset: Int = 0,
                       printed: (String) -> ShopPrint.Face? = { _ in nil }) -> [Self] {
        guard !shops.isEmpty else { return [] }
        let openings = front.openings
        let joints = zip(openings,openings.dropFirst()).map { ($0.right+$1.left)*0.5 }
        var left: Float = 0, first = 0
        return shops.enumerated().map { i,shop in
            var right = ends[i]
            // Reserve at least one opening per business when possible.
            if openings.count>=shops.count && i+1<shops.count {
                let last = openings.count-(shops.count-i)
                // Match the cooker's half-open tenant spans. Snapping to
                // the closest pier can give a door to the shop next door.
                let split = openings[first...].firstIndex { ($0.left+$0.right)/2>=right } ?? openings.endIndex
                let joint = min(last,max(first,split-1))
                right = joints[joint]
                first = joint+1
            }
            defer { left = right }
            let variant = ((seed >> 4)+i+i/2)%2
            let sign: Sign
            switch shop.kind {
            case .dining: sign = variant == 0 || right-left>14 ? .marquee : .canvas
            case .bakery: sign = .canvas
            case .retail: sign = variant == 0 ? .marquee : .canvas
            case .hotel: sign = .portico
            case .services: sign = variant == 0 ? .canvas : .marquee
            }
            let art = ShopPrint(shop,seed:seed,ordinal:offset+i,printed:printed(shop.name))
            return Self(kind:shop.kind,art:art,trade:shop.name,left:left,right:right,sign:sign)
        }
    }
}

extension ElevationBuilder {
    var tenants: [RegionalBuilding.Shop] {
        wall.mainFront ? (plan.facade?.shops ?? []) : wall.shops
    }

    // Signs and window displays must use the same tenant boundaries.
    func storefronts(_ front: RegionalBuilding.Front,_ head: Float) -> [ShopFront] {
        let shops = ShopFront.layout(tenants,ends:tenants.map { $0.end*width },
                                     front:front,seed:plan.seed,offset:shopOffset) {
            plan.storefrontPhoto(at:0,trade:$0).printed
        }
        if detail != .skyline {
            shopSigns(shops,front,head)
            if let finish = wall.frontage { streetFinish(finish,front,head) }
        }
        return shops
    }

    /// Tapered steel brackets meet the wall at their deep end. The cloth
    /// closes the upper face and its folded edge covers the tips.
    private func canvas(_ l: Float,_ r: Float,_ seam: Float,_ lip: Float,_ depth: Float,
                        _ cloth: Int,_ trim: Int) {
        let rise = seam-lip, slope = hypot(depth,rise)
        guard depth>0, rise>0 else { return }
        face(upper,cloth,[l,lip,-depth],[l,seam,0],[r,seam,0],[r,lip,-depth],
             simd_normalize(Point(0,depth,-rise)),[r-l,slope],[l,-slope],[1,0.65,0.65,1])
        panel(upper,cloth,l,r,lip-0.15,lip,-depth,nil,[l,0])
        guard close else { return }
        panel(upper,trim,l,r,lip-0.13,lip-0.09,-depth-0.006)
        let steel = CityMesh.guardCap
        let spans = max(1,Int(ceil((r-l-0.20)/3)))
        let root = seam-min(0.30,rise+0.12), tip = lip-0.075
        let underside = simd_normalize(Point(0,-depth,root-tip))
        for i in 0...spans {
            let x = l+0.10+(r-l-0.20)*Float(i)/Float(spans)
            let a = x-0.035, b = x+0.035
            face(upper,steel,[a,root,0],[a,seam,0],[a,lip,-depth],[a,tip,-depth],
                 [-1,0,0],[depth,seam-root],.zero,[0.42,0.42,0.85,0.85])
            face(upper,steel,[b,tip,-depth],[b,lip,-depth],[b,seam,0],[b,root,0],
                 [1,0,0],[depth,seam-root],.zero,[0.85,0.85,0.42,0.42])
            face(upper,steel,[a,root,0],[a,tip,-depth],[b,tip,-depth],[b,root,0],
                 underside,[b-a,hypot(depth,root-tip)],.zero,[0.42,0.85,0.85,0.42])
        }
    }

    private func canProject(_ front: RegionalBuilding.Front) -> Bool {
        front.recess == .flush && plan.use != .garage
    }

    private func streetFinish(_ finish: RegionalBuilding.Frontage,_ front: RegionalBuilding.Front,_ head: Float) {
        let y = front.lintel
        if let shop = finish.shop {
            let span = min(width-0.18,7.2)
            let h = min(1.05,span/4.5,max(0.43,head-y-0.12))
            let w = min(span,h*6.2)
            let center = width/2, bottom = min(y+0.12,head-h-0.03)
            let l = center-w/2, r = center+w/2
            let depth: Float = recessed ? front.recess.depth : 0
            if !recessed {
                let lip = max(plan.street+2.32,bottom-0.35)
                if bottom-lip>0.12 {
                    let cloth = [CityMesh.redAwning,CityMesh.bistroAwning,CityMesh.ochreAwning][plan.seed%3]
                    canvas(0.04,width-0.04,bottom,lip,min(1.48,width*0.42),cloth,CityMesh.guardCap)
                }
            }
            // The first wall vertex is on the viewer's right.
            let slot, row: Int
            switch shop.sign {
            case 0..<16: (slot,row) = (CityMesh.storefront,12+shop.sign/4)
            case 16..<80: (slot,row) = (CityMesh.districtSign,(shop.sign-16)/4)
            case 80..<112: (slot,row) = (CityMesh.localSign,(shop.sign-80)/4)
            default: (slot,row) = (CityMesh.capitalSign,(shop.sign-112)/4)
            }
            let height: Float = slot==CityMesh.capitalSign ? 2048 : (slot==CityMesh.localSign ? 512 : 1024)
            let uv = Vec(Float(shop.sign%4*256+254)/1024,Float(row*64+2)/height)
            func sign(_ z: Float) {
                panel(upper,slot,l,r,bottom,bottom+h,z,[-252.0/1024,60/height],uv)
            }
            if canProject(front) {
                let projection = min(1.05,w*0.24)
                ledge(upper,l,r,bottom+h,projection,h,0,finish.trim) { sign(-projection) }
            } else {
                sign(depth-0.036)
            }
        }
    }
}

extension ElevationBuilder {
    private func shopSigns(_ shops: [ShopFront],_ front: RegionalBuilding.Front,_ head: Float) {
        let low = max(plan.street+2.32,front.lintel+0.02)
        // Use the masonry below the first window without covering its sill.
        var ceiling = head
        if plan.floors>1, front.recess == .flush,
           let run = wall.runs.first(where:{ $0.count>0 }) {
            ceiling = WindowBay.Row(plan,run,1,secondary:false).sill
        }
        let high = min(ceiling-0.04,low+1.36)
        guard high-low>0.20 else { return }
        let projects = canProject(front) && high-low>=0.44
        // A continuous display row gets one print even without a tenant record.
        if shops.isEmpty, projects, wall.frontage?.shop == nil,
           let first = front.openings.first, let last = front.openings.last,
           front.openings.contains(where:{ (1...9).contains($0.layout) }),
           front.openings.allSatisfy({ (1...9).contains($0.layout) || (12...14).contains($0.layout) }),
           last.right-first.left>=2.6 {
            let art = ShopPrint(nil,seed:plan.seed,ordinal:shopOffset,printed:plan.storefrontPhoto.printed)
            let half = min(7.5,(last.right-first.left)/2)
            let door = front.openings.first { (12...14).contains($0.layout) }
            let center = door.map { ($0.left+$0.right)/2 } ?? (first.left+last.right)/2
            let axis = min(last.right-half,max(first.left+half,center))
            marquee(axis-half,axis+half,low,high,min(half,1.45),art)
        }
        for shop in shops {
            let l = shop.left+0.08, r = shop.right-0.08
            guard r-l>0.55 else { continue }
            let center = (l+r)/2
            let door = front.openings.first {
                let customer = ((12..<32).contains($0.layout) && $0.layout != RegionalBuilding.Opening.service)
                    || (RegionalBuilding.Opening.revolving...RegionalBuilding.Opening.sliding).contains($0.layout)
                return customer && $0.left>=shop.left && $0.right<=shop.right
            }
            // Only project over the footway on a flush frontage. An arcade
            // already shelters the entrance and its columns occupy the returns.
            let shallow = !projects || r-l<2.6
            let half = min((r-l)/2,shop.sign == .portico ? 4 : 7.5)
            let axis = min(r-half,max(l+half,door.map { ($0.left+$0.right)/2 } ?? center))
            let paint = shop.paint
            switch shallow ? .plaque : shop.sign {
            case .marquee, .portico:
                let depth = min(half,shop.sign == .portico ? 2.8 : 2.4)
                marquee(axis-half,axis+half,low,high,depth,shop.art)
            case .canvas:
                // A long ground floor can belong to a single business.
                // Keep the fabric and lettering together above its entrance.
                let halfCloth = min(7,(r-l)/2)
                let anchor = min(r-halfCloth,max(l+halfCloth,axis))
                let l = anchor-halfCloth, r = anchor+halfCloth
                let cloth = shop.kind == .bakery ? CityMesh.bistroAwning : paint
                let lip = max(plan.street+2.32,low-0.12)
                let seam = min(high-0.24,max(low+(high-low)*0.28,lip+0.24))
                let depth = min(1.48,(r-l)*0.42,(seam-lip)*4)
                canvas(l,r,seam,lip,depth,cloth,39)
                let halfSign = min((r-l)/2,max(1.6,(high-seam)*ShopPrint.aspect/2))
                let box = min(1.05,depth*0.7)
                let a = anchor-halfSign, b = anchor+halfSign
                ledge(upper,a,b,high,box,high-seam,0,paint) {
                    printSign(shop.art,[a,-box],[b,-box],seam,high)
                }
            case .plaque:
                let bottom = low+(high-low)*0.16
                let w = min((r-l)/2,(high-bottom)*3.1)
                let depth = min(0.35,w*0.24)
                if canProject(front) {
                    ledge(upper,axis-w,axis+w,high,depth,high-bottom,0,paint) {
                        printSign(shop.art,[axis-w,-depth],[axis+w,-depth],bottom,high)
                    }
                } else {
                    printSign(shop.art,[axis-w,-0.055],[axis+w,-0.055],bottom,high)
                }
            }
            guard let door, front.recess == .flush else { continue }
            guard close else { continue }
            for x in [door.left-0.055,door.right+0.055] {
                fin(street,shop.frame,x-0.055,x+0.055,door.sill,low,-0.18,0,contact:0.54)
                panel(street,39,x-0.019,x+0.019,door.sill+0.19,low-0.15,-0.19)
            }
        }
    }

    /// Splayed returns carry the trade badge along the pavement. The underside
    /// and the broad silhouette survive until the storefront LOD drops out.
    private func marquee(_ l: Float,_ r: Float,_ b: Float,_ t: Float,_ depth: Float,
                         _ art: ShopPrint) {
        let paint = art.paint
        let bevel = min(depth*0.32,(r-l)*0.12)
        let a = Vec(l,0), u = Vec(l+bevel,-depth), v = Vec(r-bevel,-depth), d = Vec(r,0)
        func at(_ p: Vec,_ y: Float) -> Point { [p.x,y,p.y] }
        if close { contacts?.solids.append(HarborAOBox(low:[l,b,-depth],high:[r,t,0])) }
        // Keep the sign at its surveyed height. The hood slopes back toward
        // the wall and stops below the first row of glazing.
        let ceiling = plan.floors > 1 ? plan.floorBase(1) : plan.top
        let rise = min(0.55,depth*0.25)
        let hood = LCMarqueeRoof(t,depth,rise,0,max(t,ceiling-0.04))
        let slope = hood.back-hood.front
        let lip = slope>0 ? min(0.12,depth*0.2) : depth
        let start = u+(a-u)*(lip/depth), end = v+(d-v)*(lip/depth)
        face(upper,paint,at(u,t),at(start,t),at(end,t),at(v,t),[0,1,0],[r-l,lip])
        if slope>0 {
            let normal = simd_normalize(Point(0,depth-lip,-slope))
            face(upper,paint,at(start,t),at(a,hood.back),at(d,hood.back),at(end,t),
                 normal,[r-l,hypot(depth-lip,slope)],.zero,[1,0.5,0.5,1])
            func cheek(_ p: Vec,_ q: Vec,_ left: Bool) {
                let side = simd_normalize(Point(left ? -depth : depth,0,-bevel))
                let ridge = at(p,hood.back), tip = at(q,t)
                for corner in [at(p,t),left ? ridge : tip,left ? tip : ridge] {
                    upper.vertex(origin+world(corner),world(side),[corner.z,corner.y-t],shade(corner,side))
                }
                upper.triangle(paint)
            }
            cheek(a,start,true)
            cheek(d,end,false)
        }
        face(upper,CityMesh.guardCap,at(a,b),at(u,b),at(v,b),at(d,b),[0,-1,0],[r-l,depth],.zero,[0.38,0.78,0.78,0.38])
        if close {
            slab(upper,CityMesh.deckLight,u.x+0.16,v.x-0.16,b-0.009,-depth+0.35,-depth+0.21)
        }
        let edge = (t-b)*0.08
        for (start,end) in [(a,u),(u,v),(v,d)] {
            let delta = end-start, length = simd_length(delta)
            let normal = Point(delta.y,0,-delta.x)/length
            func band(_ slot: Int,_ low: Float,_ high: Float) {
                face(upper,slot,at(start,low),at(start,high),at(end,high),at(end,low),normal,[length,high-low])
            }
            band(CityMesh.guardCap,b,b+edge)
            band(7,t-edge,t)
            if start == u {
                // A long canopy spans more than one display. Frame the
                // 320 x 64 print with painted wings instead of stretching it.
                let inset = max(0,(length-(t-b-2*edge)*ShopPrint.aspect)/2)
                if inset>0 {
                    panel(upper,paint,u.x,u.x+inset,b+edge,t-edge,-depth)
                    panel(upper,paint,v.x-inset,v.x,b+edge,t-edge,-depth)
                }
                printSign(art,start+[inset,0],end-[inset,0],b+edge,t-edge)
            } else {
                let shade: SIMD4<Float> = start == a ? [0.46,0.42,0.86,1] : [1,0.86,0.42,0.46]
                face(upper,paint,at(start,b+edge),at(start,t-edge),at(end,t-edge),at(end,b+edge),
                     normal,[length,t-b-2*edge],.zero,shade)
                if close {
                    let center = (start+end)/2+Vec(normal.x,normal.z)*0.009
                    let half = delta/length*min(length,t-b)*0.39
                    printSign(art,center-half,center+half,b+edge*2.5,t-edge*2.5,side:true)
                }
            }
        }
    }
}
