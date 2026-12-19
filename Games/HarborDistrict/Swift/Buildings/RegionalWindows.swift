import Foundation
import simd

/// The first wall vertex is on the viewer's right. Keep all samples
/// inside their cell so adjacent signs stay out of the filtered image.
enum ShopDisplay {
    static let darkGlass = 33
    static let garageDoors = [48,49,50,51,52,53,56,57,58,59,60]
    static let serviceDoors = [54,55,61,62,63]

    static func uv(_ cell: Int, aspect: Float? = nil) -> (size: Vec,origin: Vec) {
        // The second row of each shop group starts with two double-width displays.
        let wide = cell < 48 && (cell%16 == 8 || cell%16 == 10)
        let width: Float = wide ? 2 : 1
        let ratio = (aspect ?? width)/width
        let crop = Vec(min(1,ratio),min(1,1/ratio))
        let size = Vec(-width,1)*crop*0.96/8
        let center = Vec(Float(cell%8)+width/2,Float(cell/8)+0.5)/8
        return (size,center-size*0.5)
    }

    static func fit(_ bay: WindowBay,kind: RegionalBuilding.Shop.Kind,seed: Int) -> (Vec,Vec) {
        let options: [Int]
        if bay.layout>=12 {
            // Preserve the full threshold and transom. Side doors include a sidelight.
            switch bay.layout {
            case 12: options = kind == .hotel ? [38,46,47,6] : [5,6,12,13,14,21,22,28,29,46]
            case 13: options = kind == .hotel ? [37,39,44,45,31] : [7,15,23,30,31,37,44]
            default: options = [39,23,30]
            }
            return uv(options[seed%options.count])
        }
        let ratio = bay.rect.width/bay.rect.height
        let wide = ratio>=1.4
        switch kind {
        case .dining: options = wide ? [8,42,4,0] : [0,1,2,4,32]
        case .bakery: options = wide ? [8,24,1,4] : [0,2,1,4,20]
        case .retail: options = wide ? [10,26,16,3] : [3,16,18,19,4]
        case .hotel: options = wide ? [40,42,34,35] : [34,35,36,20]
        case .services: options = wide ? [24,26,10,17] : [17,3,16,20,19]
        }
        return uv(options[seed%options.count],aspect:ratio)
    }
}

extension ElevationBuilder {
    func windowPhoto(_ layout: Int) -> Int {
        if layout<12 { return (facadeBay?.image ?? plan.facadeImage).windowSlot }
        return close ? 31 : CityMesh.streetWindow
    }

    func window(_ batch: CityBatch,_ bay: WindowBay,_ z: Float,_ room: Int,_ tile: Int,
                ground: Bool = false,display: ShopFront? = nil,displayIndex: Int = 0,
                privacy: Bool = false,photoCell: Vec? = nil) {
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
        let offset = self.origin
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
        // A missing tenant name still has a photographic display. Do not
        // assign a sign or a business to an unlabelled ground-floor bay.
        let kind = display?.kind ?? (plan.use == .hotel ? .hotel : .retail)
        let printUV = ground ? ShopDisplay.fit(bay,kind:kind,seed:plan.seed+displayIndex) : nil
        func photo(_ piece: WindowBay.Rect,_ at: Float) {
            if let (size,origin) = printUV {
                // The photo uses plain vertex lighting. Only the reflective
                // pane above it decodes reveal dimensions from green and blue.
                let uv = origin+Vec(piece.l-l,t-piece.t)*size/span
                panel(batch,CityMesh.shopGlass,piece.l,piece.r,piece.b,piece.t,
                      at,Vec(piece.width,piece.height)*size/span,uv)
            } else {
                glazing(windowPhoto(layout),piece,at,glassScale,(photoCell ?? Vec(Float(tile),0))+0.125)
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
                if layout>=12, let display {
                    bay.bars { bar,_ in panel(batch,display.frame,bar.l,bar.r,bar.b,bar.t,z-0.01) }
                }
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
        let gap: Float = printUV == nil ? 0.24 : 0.025
        let back = min(z+bay.depth,inset+(damage == nil ? gap : 1.65))
        let reveal = damage == nil ? back : inset
        lining(bay.cut(depth:reveal-z),batch,material,at:z,
               sill:layout>=12 ? CityMesh.stone : material,contact:0.28,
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
        if layout == 0 && ground && !recessed,
           let finish = wall.frontage, finish.shop == nil {
            residentialFrame(rect,finish)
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
            let offsets: [Float] = layout==13 ? [-0.105,0.105] : [layout==14 ? 0.11 : -0.115]
            let metal = display == nil ? (material == 7 ? 11 : 7) : 39
            for offset in offsets {
                let x = l+bay.meeting+offset
                let bottom = b+0.78, top = b+1.39
                let grip = front-0.087
                fin(batch,metal,x-0.023,x+0.023,bottom,top,grip,grip+0.037,contact:0.65)
                for y in [bottom,top-0.045] {
                    fin(batch,metal,x-0.023,x+0.023,y,y+0.045,grip+0.037,front,contact:0.55)
                }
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
