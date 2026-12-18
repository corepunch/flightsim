import Foundation
import simd

/// Square perspective views from the CC0 panoramas in pack_storefronts.py.
/// The border gives the mip filter room before it reaches the next room.
private enum ShopDisplay {
    static func fit(_ rect: WindowBay.Rect,kind: RegionalBuilding.Shop.Kind,seed: Int) -> (Vec,Vec) {
        let options: [Int]
        switch kind {
        case .dining: options = [0,3,2,4,1]
        case .bakery: options = [9,0,1]
        case .retail: options = [5,6,7,8]
        case .hotel: options = [10,11,12]
        case .services: options = [12,13,9,15,14]
        }
        let cell = options[seed%options.count]
        let ratio = rect.width/rect.height
        let span = Vec(min(1,ratio),min(1,1/ratio))*0.24
        let center = (Vec(Float(cell%4),Float(cell/4))+0.5)/4
        let size = Vec(-span.x,span.y)
        return (size,center-size*0.5)
    }
}

extension ElevationBuilder {
    func window(_ batch: CityBatch,_ bay: WindowBay,_ z: Float,_ room: Int,_ tile: Int,
                ground: Bool = false,display: ShopFront? = nil,privacy: Bool = false,balcony: Bool = false) {
        let rect = bay.rect, layout = bay.layout
        let l = rect.l, r = rect.r, b = rect.b, t = rect.t
        guard rect.width>0.0001, rect.height>0.0001 else { return }
        let seed = plan.seed+Int(round(l*13))+Int(round(b*17))
        let wear = privacy ? 3 : max(0,plan.wear-(seed%6==0 ? 1 : 0)-(ground && layout != 0 ? 1 : 0))
        let damage = broken.isEmpty ? nil : broken[bay.id(wall)]
        let depth = bay.inset(plan.style,ground:ground)
        // Keep the original opening coordinates when damage splits the sheet.
        // Green and blue carry the span in units of reveal depth, so the same
        // contact falloff fits a narrow casement and a wide shop window.
        let span = Vec(rect.width,rect.height)
        let scale = depth>0 ? span/depth : .zero
        let offset = Point(wall.start.x,0,wall.start.y)
        let normal = Point(0,0,-1)
        let outward = world(normal)
        func glazingVertex(_ point: Vec,_ at: Float,_ size: Vec,_ origin: Vec) {
            let p = Point(point.x,point.y,at)
            let uv = Vec(point.x-l,t-point.y)/span
            let color = SIMD4(shade(p,normal),scale.x,scale.y,1)
            batch.vertex(offset+world(p),outward,origin+uv*size,color)
        }
        func glazing(_ slot: Int,_ piece: WindowBay.Rect,_ at: Float,_ size: Vec,_ origin: Vec = .zero) {
            glazingVertex([piece.l,piece.b],at,size,origin)
            glazingVertex([piece.l,piece.t],at,size,origin)
            glazingVertex([piece.r,piece.t],at,size,origin)
            glazingVertex([piece.r,piece.b],at,size,origin)
            batch.quad(slot)
        }

        // The printed display sits inside the existing reveal and frame.
        // Leave the door and broken panes to their normal geometry.
        if ground, layout<12, damage==nil, let shop = wall.frontage?.shop,
           let front = wall.front {
            // Use one photographed display on either side of the door.
            // Alternate with the original glazed rooms on long storefronts.
            let display = front.openings.lazy.filter { $0.layout<12 && $0.left<l-0.1 }.count
            if display%2==0 {
                let inset: Float = close ? min(0.12,bay.depth) : 0
                let back = z+inset
                lining(bay.cut(depth:inset),batch,11,at:z,sill:7,contact:0.28)
                let column = shop.photo%4
                let row = shop.photo/4
                // Crop the door leaf from the red and green window photos.
                let span = shop.photo==3 || shop.photo==0 ? 168 : 252
                let uv = Vec(Float(column*256+2+span),Float(row*256+2))/1024
                panel(batch,CityMesh.storefront,l,r,b,t,back,[-Float(span)/1024,252.0/1024],uv)
                if close {
                    bay.bars { bar,_ in panel(batch,11,bar.l,bar.r,bar.b,bar.t,z-0.012) }
                }
                return
            }
        }
        // The integer U selects the photo. Keep the fractional UVs inside
        // the cell, including the outer vertices of a shattered window.
        let glassScale = Vec(repeating:0.75)
        let printUV = display.map { shop -> (Vec,Vec) in
            // A compact storefront has one interior behind its doors and
            // windows. Long walls retain separate photos to preserve detail.
            let height = t-plan.street
            if shop.left<=l && r<=shop.right && b>=plan.street && shop.right-shop.left<=height*3.5 {
                let whole = WindowBay.Rect(l:shop.left,r:shop.right,b:plan.street,t:t)
                let (size,origin) = ShopDisplay.fit(whole,kind:shop.kind,seed:plan.seed+Int(shop.left.rounded()))
                let scale = size/Vec(whole.width,whole.height)
                return (span*scale,origin+Vec(l-whole.l,0)*scale)
            }
            return ShopDisplay.fit(rect,kind:shop.kind,seed:seed+tile)
        }
        func photo(_ piece: WindowBay.Rect,_ at: Float) {
            if let (size,origin) = printUV {
                // The photo uses plain vertex lighting. Only the reflective
                // pane above it decodes reveal dimensions from green and blue.
                let uv = origin+Vec(piece.l-l,t-piece.t)*size/span
                panel(batch,CityMesh.shopGlass,piece.l,piece.r,piece.b,piece.t,
                      at,Vec(piece.width,piece.height)*size/span,uv)
            } else {
                glazing(close ? 31 : CityMesh.streetWindow,piece,at,glassScale,Vec(Float(tile%6),0)+0.125)
            }
        }
        if !close {
            if let damage {
                for piece in bay.panes() {
                    if damage.contains(piece) {
                        panel(batch,CityMesh.windowRecess,piece.l,piece.r,piece.b,piece.t,z)
                    } else {
                        photo(piece,z)
                    }
                }
                bay.bars { bar,_ in panel(batch,11,bar.l,bar.r,bar.b,bar.t,z-0.01) }
            } else {
                photo(rect,z)
            }
            return
        }
        let inset = z+depth
        let pane = inset-0.008
        let exposure = ground ? (recessed ? 32 : 64) : privacy ? 58 : 45+10*(room%5)
        let shift = (plan.seed+Int(round(l*7))+Int(round(t*11))) & 7
        let code = WindowBay.glassCode(exposure:exposure,shift:shift,wear:wear)
        let material: Int
        if let display {
            material = display.frame
        } else {
            switch layout {
            case 0,5,14: material = 7
            case 6,12: material = 50
            case 4: material = 6
            default: material = 11
            }
        }

        // Respect surveyed clearance on thin walls and on adjacent corners.
        // Leave the photographic backing in shadow behind the reflective sheet.
        let back = min(z+bay.depth,inset+(damage == nil ? 0.24 : 1.65))
        let reveal = damage == nil ? back : inset
        lining(bay.cut(depth:reveal-z),batch,material,at:z,
               sill:layout != 0 || balcony ? material : nil,contact:0.28,
               headLight:bay.french ? Self.lintelLight : 1)
        if let damage {
            // Light the sill and the inner returns separately from the back wall.
            lining(bay.cut(depth:back-inset),batch,CityMesh.windowRecess,at:inset,sill:8)
            panel(batch,CityMesh.windowRecess,l,r,b,t,back)
            if back-inset>0.42 {
                // A partially lowered blind casts a dark strip across the top.
                let end = inset+0.29
                let low = t-min(0.56,rect.height*0.23)
                panel(batch,32,l,r,low,t,end,[1,1])
                fin(batch,11,l,r,low-0.032,low,end-0.02,end)
            }
            for piece in bay.panes() {
                if damage.contains(piece) {
                    Self.splinters(batch,piece,seed) { glazingVertex($0,pane,glassScale,code) }
                } else {
                    if back>inset { photo(piece,inset) }
                    glazing(45,piece,pane,glassScale,code)
                }
            }
        } else {
            photo(rect,back)
            glazing(45,rect,pane,glassScale,code)
        }
        if layout == 0 && !balcony {
            if ground && recessed {
                // Keep the sill with the glazing behind the overhang.
                slab(batch,CityMesh.stone,l-0.065,r+0.065,b,z-0.16,reveal)
                fin(batch,CityMesh.stone,l-0.065,r+0.065,b-0.105,b,z-0.16,z)
            } else if ground, let finish = wall.frontage, finish.shop == nil {
                residentialFrame(rect,reveal,finish)
            } else {
                ledge(batch,l-0.065,r+0.065,b,0.16,0.105,reveal)
            }
        }
        // Upper windows read as a single photographed sheet. Keep physical
        // dividers at street level and wherever a broken pane exposes them.
        if layout == 0 && !ground && b >= plan.street+floorHeight && damage == nil { return }
        let front = pane-0.035
        let contact: Float = 0.45
        bay.bars { bar,vertical in
            if layout == 0 && (vertical ? bar.width<0.06 : bar.height<0.06) {
                panel(batch,material,bar.l,bar.r,bar.b,bar.t,front,light:depth>0 ? 0.52 : 1)
            } else if vertical {
                fin(batch,material,bar.l,bar.r,bar.b,bar.t,front,pane,contact:contact)
            } else {
                let edge = front-0.025
                panel(batch,material,l,r,bar.b,bar.t,edge)
                slab(batch,material,l,r,bar.b,pane,edge,light:[contact,1])
                slab(batch,material,l,r,bar.t,edge,pane,light:[1,contact])
            }
        }
        if layout>=12 {
            let offsets: [Float] = layout==13 ? [-0.025,0.025] : [layout==14 ? 0.025 : -0.04]
            for offset in offsets {
                let x = l+bay.meeting+offset, finish = material==7 ? 11 : 7
                fin(batch,finish,x-0.014,x+0.014,b+0.82,b+1.23,front-0.055,front)
                slab(batch,finish,x-0.014,x+0.014,b+0.82,front,front-0.055)
                slab(batch,finish,x-0.014,x+0.014,b+1.23,front,front-0.055)
            }
        }
    }

    /// Keep a jagged edge anchored to all four sides after the loose glass falls.
    private static func splinters(_ batch: CityBatch,_ rect: WindowBay.Rect,_ seed: Int,
                                  vertex: (Vec) -> Void) {
        let corners: [Vec] = [[rect.l,rect.b],[rect.l,rect.t],[rect.r,rect.t],[rect.r,rect.b]]
        // A shared corner inset joins the two strips on the diagonal.
        let span = min(0.24,min(rect.width,rect.height)*0.25)
        var state = UInt32(truncatingIfNeeded:seed)
        func random() -> Float {
            state = state &* 1664525 &+ 1013904223
            return Float(state>>8)/16777216
        }
        let pads = corners.map { _ in span*(0.29+0.55*random()) }
        for i in corners.indices {
            let j = (i+1)%4
            let a = corners[i], edge = corners[j]-a, tangent = simd_normalize(edge)
            let inward = Vec(tangent.y,-tangent.x)
            let count = max(4,min(20,Int(length(edge)*8)))
            var last = a, tip = a+(inward+tangent)*pads[i]
            for k in 1...count {
                let t = (Float(k)-0.37+random()*0.74)/Float(count)
                let end = k==count ? corners[j] : a+edge*t
                let depth = span*(0.025+random()*random())
                let next = k==count ? end+(inward-tangent)*pads[j] :
                    a+tangent*(pads[i]+(length(edge)-pads[i]-pads[j])*t)+inward*depth
                vertex(last)
                vertex(end)
                vertex(next)
                vertex(tip)
                batch.quad(45)
                last = end
                tip = next
            }
        }
    }
}
