import Foundation
import simd

/// The same boundaries drive lettering, glazing and door surrounds. Snap to
/// the pier between two openings so a tenant change never bisects a pane.
struct ShopFront {
    enum Sign { case marquee, board }
    let kind: RegionalBuilding.Shop.Kind
    let art: ShopPrint
    let trade: String
    let left, right: Float
    let sign: Sign
    var frame: Int { kind == .hotel ? 7 : CityMesh.guardCap }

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
            // The survey stores trade categories, never business names.
            let theatre = ["cinema","theatre"].contains(shop.name.lowercased())
            let grandEntrance = shop.kind == .hotel && right-left>=22
            let sign: Sign = theatre || grandEntrance ? .marquee : .board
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
                let projection = min(0.26,w*0.1)
                ledge(upper,l,r,bottom+h,projection,h,0,CityMesh.blackAwning) { sign(-projection) }
            } else {
                sign(depth-0.036)
            }
        }
    }
}

extension ElevationBuilder {
    private func shopSigns(_ shops: [ShopFront],_ front: RegionalBuilding.Front,_ head: Float) {
        let low = max(plan.street+2.32,front.lintel+0.02)
        let high = min(head-0.04,low+1.36)
        guard high-low>0.20 else { return }
        let seed = FacadeImage.mix(plan.seed)
        func mount(_ l: Float,_ r: Float,_ door: RegionalBuilding.Opening?,
                   _ index: Int,_ art: ShopPrint,_ sign: ShopFront.Sign) {
            let anchor = door.map { ($0.left+$0.right)/2 } ?? (l+r)/2
            let available = r-l
            if sign == .marquee, canProject(front), available>=2.6, high-low>=0.44 {
                let size = LCMarqueeDimensions(seed,UInt32(shopOffset+index))
                let half = min(available,size.width)/2
                let axis = min(r-half,max(l+half,anchor))
                let height = min(high-low,size.height,2*half/(ShopPrint.aspect*0.84))
                marquee(axis-half,axis+half,low,low+height,min(half,size.depth),.printed(art))
                return
            }
            // Keep the entire print at its native aspect on a shallow, closed board.
            let height = min(high-low,0.84,available/ShopPrint.aspect)
            let half = height*ShopPrint.aspect/2
            let axis = min(r-half,max(l+half,anchor))
            let a = axis-half, b = axis+half
            let top = (high+low+height)/2
            let depth = LCPlate.Sign.boardDepth(height)
            var board = self
            if recessed { board.projection -= front.recess.depth }
            board.ledge(upper,a,b,top,depth,height,0,art.paint) {
                board.printSign(art,[a,-depth],[b,-depth],top-height,top)
            }
        }
        if shops.isEmpty, wall.frontage?.shop == nil, front.displayRow,
           let first = front.openings.first, let last = front.openings.last,
           last.right-first.left>=2.6 {
            let art = ShopPrint(nil,seed:plan.seed,ordinal:shopOffset,printed:plan.storefrontPhoto.printed)
            let door = front.openings.first { (12...14).contains($0.layout) }
            mount(first.left,last.right,door,0,art,.board)
        }
        for (index,shop) in shops.enumerated() {
            let l = shop.left+0.08, r = shop.right-0.08
            guard r-l>0.55 else { continue }
            let door = front.openings.first {
                let customer = ((12..<32).contains($0.layout) && $0.layout != RegionalBuilding.Opening.service)
                    || $0.layout == RegionalBuilding.Opening.revolving || $0.layout == RegionalBuilding.Opening.sliding
                return customer && $0.left>=shop.left && $0.right<=shop.right
            }
            let secondaryHotel = shop.kind == .hotel && (!wall.mainFront || door == nil)
            mount(l,r,door,index,shop.art,secondaryHotel ? .board : shop.sign)
            guard let door, front.recess == .flush else { continue }
            guard close else { continue }
            for x in [door.left-0.055,door.right+0.055] {
                fin(street,shop.frame,x-0.055,x+0.055,door.sill,low,-0.18,0,contact:0.54)
                panel(street,39,x-0.019,x+0.019,door.sill+0.19,low-0.15,-0.19)
            }
        }
    }

    /// Square returns carry the trade badge. Both street LODs share the same box.
    func marquee(_ l: Float,_ r: Float,_ b: Float,_ t: Float,_ depth: Float,
                         _ finish: LCPlate.Sign) {
        let paint = finish.paint
        let a = Vec(l,0), u = Vec(l,-depth), v = Vec(r,-depth), d = Vec(r,0)
        func at(_ p: Vec,_ y: Float) -> Point { [p.x,y,p.y] }
        if close { contacts?.solids.append(HarborAOBox(low:[l,b,-depth],high:[r,t,0])) }
        face(upper,finish.roof,at(u,t),at(a,t),at(d,t),at(v,t),[0,1,0],[r-l,depth],.zero,[1,0.5,0.5,1])
        face(upper,finish.underside,at(a,b),at(u,b),at(v,b),at(d,b),[0,-1,0],[r-l,depth],.zero,[0.38,0.78,0.78,0.38])
        if close, case .printed = finish {
            slab(upper,CityMesh.deckLight,u.x+0.16,v.x-0.16,b-0.009,-depth+0.35,-depth+0.21)
        }
        let edge = (t-b)*0.08
        for (start,end) in [(a,u),(u,v),(v,d)] {
            let delta = end-start, length = simd_length(delta)
            let normal = Point(delta.y,0,-delta.x)/length
            func band(_ slot: Int,_ low: Float,_ high: Float) {
                face(upper,slot,at(start,low),at(start,high),at(end,high),at(end,low),normal,[length,high-low])
            }
            guard case .printed(let art) = finish else {
                if start == u, case let .photo(print,_,cap) = finish {
                    panel(upper,print.slot,l,r,b,t-cap,-depth,print.size,print.origin)
                    if cap>0 { band(paint,t-cap,t) }
                } else {
                    band(paint,b,t)
                }
                continue
            }
            band(finish.underside,b,b+edge)
            band(finish.roof,t-edge,t)
            if start == u {
                // A long canopy spans more than one display. Frame the
                // 320 x 64 print with painted wings instead of stretching it.
                let inset = max(0,(length-(t-b-2*edge)*ShopPrint.aspect)/2)
                if inset>0 {
                    panel(upper,paint,u.x,u.x+inset,b+edge,t-edge,-depth)
                    panel(upper,paint,v.x-inset,v.x,b+edge,t-edge,-depth,nil,[length-inset,0])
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
