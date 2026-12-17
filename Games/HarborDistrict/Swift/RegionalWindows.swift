import Foundation
import simd

extension ElevationBuilder {
    func window(_ batch: CityBatch,_ bay: WindowBay,_ z: Float,_ room: Int,_ tile: Int,
                ground: Bool = false,privacy: Bool = false,balcony: Bool = false) {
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
        func glazing(_ slot: Int,_ piece: WindowBay.Rect,_ at: Float,_ size: Vec,_ origin: Vec = .zero) {
            let span = Vec(rect.width,rect.height)
            let scale = depth>0 ? span/depth : .zero
            let offset = Point(wall.start.x,0,wall.start.y)
            let normal = Point(0,0,-1)
            let outward = world(normal)
            func corner(_ x: Float,_ y: Float) {
                let p = Point(x,y,at)
                let uv = Vec(x-l,t-y)/span
                let color = SIMD4(shade(p,normal),scale.x,scale.y,1)
                batch.vertex(offset+world(p),outward,origin+uv*size,color)
            }
            corner(piece.l,piece.b)
            corner(piece.l,piece.t)
            corner(piece.r,piece.t)
            corner(piece.r,piece.b)
            batch.quad(slot)
        }

        // At the mouth each return sees the street. At the back the frame
        // and the return meet in a corner. Interpolate along the existing quad.
        func returns(_ slot: Int,_ end: Float,_ sill: Int?) {
            guard end>z else { return }
            let contact: Float = 0.28
            side(batch,slot,l,b,t,z,end,light:[1,contact])
            side(batch,slot,r,b,t,end,z,light:[contact,1])
            slab(batch,slot,l,r,t,end,z,light:[contact,bay.french ? Self.lintelLight : 1])
            if let sill { slab(batch,sill,l,r,b,z,end,light:[1,contact]) }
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
                returns(11,back,7)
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
        if !close {
            let cell = Vec(Float(tile%8+8*(wear%2)),Float(tile/8+16*(wear/2)))
            let grid = Vec(16,32)
            if let damage {
                for piece in bay.panes() {
                    if damage.contains(piece) {
                        panel(batch,CityMesh.windowRecess,piece.l,piece.r,piece.b,piece.t,z)
                    } else {
                        glazing(CityMesh.streetWindow,piece,z,Vec(repeating:0.8125)/grid,(cell+0.09375)/grid)
                    }
                }
                bay.bars { bar,_ in panel(batch,11,bar.l,bar.r,bar.b,bar.t,z-0.01) }
            } else {
                glazing(CityMesh.streetWindow,rect,z,Vec(repeating:0.8125)/grid,(cell+0.09375)/grid)
            }
            return
        }
        let inset = z+depth
        let pane = inset-0.008
        let exposure = ground ? (recessed ? 32 : 64) : privacy ? 58 : 45+10*(room%5)
        let shift = (plan.seed+Int(round(l*7))+Int(round(t*11))) & 7
        let code = Vec(Float(exposure)+0.125,Float(shift*4+wear)+0.125)
        let material: Int
        switch layout {
        case 0,5,14: material = 7
        case 6,12: material = 50
        case 4: material = 6
        default: material = 11
        }

        // Respect surveyed clearance on thin walls and on adjacent corners.
        // Leave the photographic backing in shadow behind the reflective sheet.
        let back = min(z+bay.depth,inset+(damage == nil ? 0.24 : 1.65))
        let reveal = damage == nil ? back : inset
        returns(material,reveal,layout != 0 || balcony ? material : nil)
        if let damage {
            // Light the sill and the inner returns separately from the back wall.
            if back>inset {
                side(batch,CityMesh.windowRecess,l,b,t,inset,back)
                side(batch,CityMesh.windowRecess,r,b,t,back,inset)
                slab(batch,8,l,r,b,inset,back)
                slab(batch,CityMesh.windowRecess,l,r,t,back,inset)
            }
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
                    splinters(batch,piece,pane,seed)
                } else {
                    if back>inset { glazing(31,piece,inset,[1,1]) }
                    glazing(45,piece,pane,[0.75,0.75],code)
                }
            }
        } else {
            glazing(31,rect,back,[1,1])
            glazing(45,rect,pane,[0.75,0.75],code)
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
    private func splinters(_ batch: CityBatch,_ rect: WindowBay.Rect,_ z: Float,_ seed: Int) {
        let corners: [Vec] = [[rect.l,rect.b],[rect.l,rect.t],[rect.r,rect.t],[rect.r,rect.b]]
        let offset = Point(wall.start.x,0,wall.start.y)
        let normal = world([0,0,-1])
        // A shared corner inset joins the two strips on the diagonal. V runs
        // from the frame to the raw edge, where the shader catches a glint.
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
                func add(_ p: Vec,_ v: Float) {
                    batch.vertex(offset+world([p.x,p.y,z]),normal,[110.5,v],1)
                }
                add(last,0)
                add(end,0)
                add(next,1)
                add(tip,1)
                batch.quad(45)
                last = end
                tip = next
            }
        }
    }
}
