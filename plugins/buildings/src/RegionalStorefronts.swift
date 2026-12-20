import Foundation
import simd

/// The same boundaries drive lettering, glazing and door surrounds. Snap to
/// the pier between two openings so a tenant change never bisects a pane.
struct ShopFront {
    enum Sign: Equatable { case marquee(MarqueeStyle), board }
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
            let art = ShopPrint(shop,seed:seed,ordinal:offset+i,printed:printed(shop.name))
            let grandEntrance = shop.kind == .hotel && right-left>=22 && art.collection == .hotels && art.row<8
            let landmark = right-left>=8 && (FacadeImage.mix(seed) &+ UInt32(offset+i))%4 == 1
            let sign: Sign
            if theatre { sign = .marquee(landmark ? .rounded : .deco) }
            else if grandEntrance { sign = .marquee(.hotel) }
            else { sign = .board }
            return Self(kind:shop.kind,art:art,trade:sign == .board ? shop.name : "lobby",left:left,right:right,sign:sign)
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
        shopSigns(shops,front,head)
        if detail != .skyline, let finish = wall.frontage { streetFinish(finish,front,head) }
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
                   _ art: ShopPrint,_ index: Int? = nil) {
            let anchor = door.map { ($0.left+$0.right)/2 } ?? (l+r)/2
            let available = r-l
            if let index, canProject(front), available>=3.8, high-low>=0.44 {
                let ordinal = shopOffset+index
                let tenant = shops[index]
                let style: MarqueeStyle
                switch tenant.sign {
                case .marquee(let design):
                    if design == .hotel && (!wall.mainFront || door == nil) { return board() }
                    style = design
                case .board:
                    guard tenant.kind != .hotel else { return board() }
                    if let corner = shopCorner(tenant,head:head) {
                        wrapSign(tenant,corner,head:head)
                        return
                    }
                    guard plan.style == .weathered || plan.wear>=2 else { return board() }
                    style = .weathered
                }
                let size = LCMarqueeDimensions(seed,UInt32(ordinal))
                let span, depth, height: Float
                switch style {
                case .deco, .rounded:
                    height = min(high-low,1.04+size.height*0.24,available/5.5)
                    span = min(available,height*8.6,8.4+size.width*0.3)
                    depth = min(span*0.35,2.1+size.depth*0.42)
                case .hotel:
                    span = 5.2+size.width*0.36
                    height = min(high-low,0.5+size.height*0.32)
                    depth = 2.85+size.depth*0.81
                case .weathered:
                    let aspect = ShopPrint.aspect*(1-2*MarqueeStyle.weatheredEdge)
                    height = min(high-low,1.05,available/aspect)
                    span = height*aspect
                    depth = 0.31+size.depth*0.07
                }
                let half = span/2
                let axis = min(r-half,max(l+half,anchor))
                let rect = FacadeRect(l:axis-half,r:axis+half,b:low,t:low+height)
                marquee(rect,depth,style,art,show:(Int(seed>>8)+ordinal)%4)
                return
            }
            board()

            func board() {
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
        }
        if shops.isEmpty, wall.frontage?.shop == nil, front.displayRow,
           let first = front.openings.first, let last = front.openings.last,
           last.right-first.left>=2.6 {
            let art = ShopPrint(nil,seed:plan.seed,ordinal:shopOffset,printed:plan.storefrontPhoto.printed)
            let door = front.openings.first { (12...14).contains($0.layout) }
            mount(first.left,last.right,door,art)
        }
        for (index,shop) in shops.enumerated() {
            let l = shop.left+0.08, r = shop.right-0.08
            guard r-l>0.55 else { continue }
            let door = front.openings.first {
                let customer = ((12..<32).contains($0.layout) && $0.layout != RegionalBuilding.Opening.service)
                    || $0.layout == RegionalBuilding.Opening.revolving || $0.layout == RegionalBuilding.Opening.sliding
                return customer && $0.left>=shop.left && $0.right<=shop.right
            }
            mount(l,r,door,shop.art,index)
            guard let door, front.recess == .flush else { continue }
            guard close else { continue }
            for x in [door.left-0.055,door.right+0.055] {
                fin(street,shop.frame,x-0.055,x+0.055,door.sill,low,-0.18,0,contact:0.54)
                panel(street,39,x-0.019,x+0.019,door.sill+0.19,low-0.15,-0.19)
            }
        }
    }
}
