import Foundation
import simd

// Survey accents also identify bright enamel on signs and fuel stations.
// Keep residential frames neutral.
private extension RegionalBuilding.Frontage {
    var frame: Int {
        guard shop == nil else { return trim }
        switch trim {
        case 38: return CityMesh.windowRecess
        case 40: return 7 // limewash
        case 6,52: return 8 // concrete
        default: return trim
        }
    }
}

extension ElevationBuilder {
    func residentialFrame(_ bay: WindowBay.Rect,_ finish: RegionalBuilding.Frontage) {
        let trim = finish.frame
        let jamb: Float = 0.065
        if bay.l >= jamb { fin(upper,trim,bay.l-jamb,bay.l,bay.b,bay.t,-0.035,0) }
        if bay.r+jamb <= width { fin(upper,trim,bay.r,bay.r+jamb,bay.b,bay.t,-0.035,0) }
        if (plan.seed >> 11)%3==0 {
            for i in 1...4 {
                let h = bay.b+Float(i)*bay.height/5
                ledge(upper,bay.l,bay.r,h,0.065,0.025,0,trim)
            }
        }
    }

    func ground(_ front: RegionalBuilding.Front,_ head: Float) {
        var shop = self
        let depth = wall.shopProjection(plan)
        if depth>0 {
            shop.projection = depth
            shop.contacts = detail == .skyline ? nil : WallContacts()
            side(shell,plan.storefrontWallSlot,0,wall.base,head,0,-depth)
            side(shell,plan.storefrontWallSlot,width,wall.base,head,-depth,0)
            slab(shell,CityMesh.stone,0,width,head,-depth,0,light:[1,0.52])
        }
        let shops = shop.storefronts(front,head)
        let builder = shop.shopBuilder(trade:shops.first?.trade ?? "")
        if detail == .skyline { builder.shopBays(head,shops) }
        else { builder.shopOpenings(front,head,shops) }
        if depth>0 { shop.finishWall() }
    }

    func shopBays(_ head: Float,_ shops: [ShopFront] = []) {
        facadePanel(0,width,wall.base,plan.street,part:.foot)
        if shops.isEmpty {
            facadePanel(0,width,plan.street,head,part:.bay)
        } else {
            for shop in shops {
                facadePanel(shop.left,shop.right,plan.street,head,part:.bay,trade:shop.trade)
            }
        }
    }

    private func shopOpenings(_ front: RegionalBuilding.Front,_ head: Float,_ shops: [ShopFront]) {
        let z: Float = recessed ? front.recess.depth : 0
        let l: Float = recessed ? 0.4 : 0, r = width-l
        let base = wall.base, lintel = front.lintel
        if recessed {
            facadePanel(0,l,base,head)
            facadePanel(r,width,base,head)
            side(shell,masonrySlot,l,base,head,0,z)
            side(shell,masonrySlot,r,base,head,z,0)
            // The sign band hangs from the slab over a recessed shop.
            let ceiling = wall.frontage?.shop == nil ? head : lintel
            slab(shell,8,l,r,ceiling,z,0)
            if front.recess == .arcade {
                let count = max(2,Int(((width-2)/4).rounded(.toNearestOrEven)))
                for i in 0...count {
                    let x = 1.05+Float(i)*(width-2.1)/Float(count)
                    post(x-0.27,x+0.27,base,head,-0.255,0.285)
                }
            }
            if close { ledge(shell,0.03,width-0.03,head+0.16,0.27,0.16) }
        }
        facadePanel(l,r,lintel,head,wall.frontage?.shop == nil ? z : 0,part:.head)
        var band = FacadeBand(.init(l:l,r:r,b:base,t:lintel))
        for (index,opening) in front.openings.enumerated() {
            let a = opening.left, b = opening.right, low = opening.sill, k = opening.layout
            // The transom surround is masonry. Cut only the glass out of it.
            let bay = WindowBay.front(opening,lintel)
            let tenant = shops.first { (a+b)*0.5 <= $0.right }
            let builder = shopBuilder(index,trade:tenant?.trade ?? "")
            builder.subtract(bay.cut(),from:&band,at:z)
            if k == RegionalBuilding.Opening.revolving {
                revolvingDoor(a,b,low,lintel,z)
                continue
            }
            if k == RegionalBuilding.Opening.openPassage {
                // A doorless entrance is a recess. It supplies no interior route.
                let back = z+0.38
                side(shell,8,a,low,lintel,z,back)
                side(shell,8,b,low,lintel,back,z)
                slab(shell,8,a,b,low,z,back)
                slab(shell,8,a,b,lintel,back,z)
                panel(shell,11,a,b,low,lintel,back,[1,1])
                continue
            }
            if k == RegionalBuilding.Opening.sliding {
                let center = (a+b)/2
                panel(shell,5,a,center,low,lintel,z,[1,1])
                panel(shell,5,center,b,low,lintel,z-0.04,[1,1])
                panel(shell,7,center-0.03,center+0.03,low,lintel,z-0.05)
                panel(shell,7,a,b,lintel-0.12,lintel,z-0.09)
                continue
            }
            if k == RegionalBuilding.Opening.shopShutter {
                shopShutter(a,b,low,lintel)
                continue
            }
            if close && k>=12 && k != 32 {
                slab(street,CityMesh.stone,a-0.09,b+0.09,low,z-0.32,z)
                fin(street,CityMesh.stone,a-0.09,b+0.09,low-0.38,low,z-0.32,z)
            }
            if k>=16 {
                if k==32 || k==RegionalBuilding.Opening.service {
                    let seed = plan.seed+index
                    let doors = k==32 ? StreetBay.shutters : StreetBay.services
                    let door = doors[(seed >> 1)%doors.count]
                    panel(shell,door.slot,a,b,low,lintel,z,door.size,door.origin)
                } else {
                    let tile = k-16
                    let origin = Vec(Float(tile%4)+0.03125,Float(tile/4)+0.015625)/4
                    panel(shell,CityMesh.entrance,a,b,low,lintel,z,[0.234375,0.2421875],origin)
                }
                if close {
                    panel(upper,7,a-0.09,a,low,lintel,z-0.045)
                    panel(upper,7,b,b+0.09,low,lintel,z-0.045)
                }
                continue
            }
            let glazedShop = (1...14).contains(k)
            let display = glazedShop ? tenant : nil
            builder.window(street,bay,z,opening.room,opening.tile,ground:true,display:display)
        }
        masonryPanel(band.remaining,at:z)
    }
}

extension ElevationBuilder {
    private func revolvingDoor(_ l: Float,_ r: Float,_ low: Float,_ high: Float,_ z: Float) {
        let center = (l+r)/2, radius = (r-l)/2
        panel(shell,5,l,r,low,high,z,[1,1])
        guard close else { return }
        // Glazed drum with a central spindle and a curved overhead rail.
        let depth = min(radius,0.64)
        func point(_ angle: Float,_ y: Float) -> Point {
            [center+radius*cos(angle),y,z-depth*sin(angle)]
        }
        for i in 0..<8 {
            let a = Float(i)*Float.pi/8, b = Float(i+1)*Float.pi/8
            let mid = (a+b)/2
            let normal = simd_normalize(Point(depth*cos(mid),0,-radius*sin(mid)))
            face(street,7,point(b,high-0.18),point(b,high),point(a,high),point(a,high-0.18),
                 normal,[radius*Float.pi/8,0.18])
            if i<2 || i>=6 {
                face(street,5,point(b,low),point(b,high-0.18),point(a,high-0.18),point(a,low),normal,[0.25,1])
            }
        }
        fin(street,7,center-0.04,center+0.04,low,high,z-depth,z)
        panel(street,5,l+radius*0.4,r-radius*0.4,low,high-0.18,z-depth*0.65,[1,1])
    }

    private func shopShutter(_ l: Float,_ r: Float,_ low: Float,_ high: Float) {
        let shutter = StreetBay.shutters[plan.seed%StreetBay.shutters.count]
        // The paint follows one uninterrupted shutter quad at both distances.
        face(shell,shutter.slot,[l,low,0],[l,high,0],[r,high,0],[r,low,0],[0,0,-1],shutter.size,shutter.origin)
        // Faded bands stop short of the adjoining storefronts.
        let stripe = plan.seed & 1 == 0 ? 50 : 6
        let band = high+0.32
        if plan.top-band>0.72 {
            let end = width-0.14
            if close {
                fin(street,7,0.14,end,band,band+0.54,-0.085,0)
                ledge(street,0.11,end+0.03,band+0.57,0.14,0.05,0,11)
            } else {
                panel(street,7,0.14,end,band,band+0.54,-0.07)
            }
            panel(street,stripe,0.14,end,band+0.04,band+0.13,-0.095)
            panel(street,stripe,0.14,end,band+0.19,band+0.50,-0.095)
        }
        guard close else { return }
        fin(street,11,l,l+0.075,low,high,-0.06,0)
        fin(street,11,r-0.075,r,low,high,-0.06,0)
        ledge(street,l,r,high+0.09,0.18,0.22,0,11)
        panel(street,11,l,r,low,low+0.085,-0.035)
        let w = r-l, h = high-low
        let scale = min(1.05,(w-0.32)/3,h/2.2)
        let x = l+0.16+(w-0.32-3*scale)*Float((plan.seed>>6)%5)/4
        let y = low+h*0.36
        // Keep the shutter's corrugations continuous through each stroke.
        func stroke(_ start: Vec,_ end: Vec,_ thickness: Float,_ depth: Float,_ light: Float) {
            let axis = simd_normalize(end-start)*thickness/2
            let up = Vec(-axis.y,axis.x)
            let a = start-axis-up, b = start-axis+up, c = end+axis+up, d = end+axis-up
            for p in [a,b,c,d] {
                let local = Point(p.x,p.y,-depth)
                let pos = Point(wall.start.x,0,wall.start.y)+world(local)
                let uv = shutter.origin+Vec((p.x-l)/w,(high-p.y)/h)*shutter.size
                street.vertex(pos,world([0,0,-1]),uv,light*shade(local,[0,0,-1]))
            }
            street.quad(shutter.slot)
        }
        let variant = (plan.seed ^ (plan.seed>>16))%Self.tags.count
        func spray(_ index: Int,_ origin: Vec,_ size: Float,_ depth: Float,_ light: Float) {
            let slope = Float(((plan.seed>>5)+index)%9-4)*0.024
            func point(_ p: Vec) -> Vec {
                origin+Vec(p.x,p.y+(p.x-1.45)*slope)*size
            }
            for path in Self.tags[index] {
                for (a,b) in zip(path,path.dropFirst()) {
                    let weight = 0.053+0.021*abs(a.y-b.y)
                    stroke(point(a),point(b),weight*size,depth,light)
                }
            }
            for p in [Self.tags[index][0][2],Self.tags[index][1][2]] {
                let tip = point(p)
                stroke(tip,tip-[0,(0.18+p.y*0.32)*size],0.015*size,depth,light)
            }
        }
        if plan.wear>=2 {
            spray((variant+1)%Self.tags.count,[l+0.14,y-0.16],scale*0.64,0.007,0.46)
            stroke([l+0.46*scale,y+0.11],[l+1.6*scale,y+0.14],0.54*scale,0.012,1.45)
        }
        spray(variant,[x,y],scale,0.018,0.095)
    }

    private static let tags: [[[Vec]]] = [
        [
            [[0,0.82],[0.65,1],[0.08,0.11],[0.65,0.32],[0.48,0.04]],
            [[0.67,0.04],[0.94,1.14],[0.99,0.43],[1.35,0.94],[1.13,0.02]],
            [[1.63,1.07],[1.37,0.13],[1.88,0.5],[1.43,0.6],[2.04,0.94]],
            [[1.81,0.1],[2.23,1.19],[2.32,0.09],[2.61,0.77],[2.43,0.28]],
            [[0.32,-0.18],[1.14,-0.04],[2.92,0.04],[2.47,-0.12]]
        ], [
            [[0,0.46],[0.25,0.96],[0.57,0.87],[0.45,0.54],[0.02,0.23],[0.81,0.07]],
            [[0.6,0.33],[0.72,0.92],[1.15,1.03],[1.04,0.53],[0.78,0.1],[0.6,0.33]],
            [[1.09,0.15],[1.57,1.12],[1.47,0.13],[1.92,0.8],[1.82,0.16]],
            [[2.68,0.97],[2.2,0.91],[1.95,0.25],[2.27,0.08],[2.61,0.51],[2.15,0.46]],
            [[0.04,1.13],[1.9,1.31],[2.56,1.16]]
        ], [
            [[0.12,0.15],[0.46,0.99],[0,0.6],[0.79,0.72],[0.53,0.03]],
            [[0.5,0.37],[1.19,1.04],[0.82,0.09],[1.42,0.67],[1.22,0.04]],
            [[1.35,0.29],[1.95,1.09],[1.66,0.14],[2.47,0.74],[1.91,0.42],[2.61,0.12]],
            [[0.06,-0.06],[2.78,0.01],[1.48,-0.19]],
            [[2.52,0.65],[2.88,1.1]]
        ]
    ]
}
