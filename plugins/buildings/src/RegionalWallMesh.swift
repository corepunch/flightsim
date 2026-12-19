import Foundation
import simd

/// Keep receivers and projecting solids together until the whole elevation exists.
/// Each wall and detail level gets its own list, even in a shared cell batch.
final class WallContacts {
    struct Panel {
        let slot: Int
        let l,r,b,t: Float
        let uvOrigin,uvSize: Vec
    }
    var panels = [Panel]()
    var solids = [HarborAOBox]()
}

extension ElevationBuilder {
    func world(_ p: Point) -> Point {
        let u = wall.along
        return [u.x*p.x-u.y*p.z,p.y,u.y*p.x+u.x*p.z]
    }

    // Cosine-weighted hemisphere, shared with the pavement survey.
    private static let hemisphere: [Point] = (0..<64).map { i in
        let t = (Float(i)+0.5)/64
        let angle = Float(i)*2.39996323
        return Point(sqrt(t)*cos(angle),sqrt(t)*sin(angle),sqrt(1-t))
    }

    func shade(_ p: Point,_ n: Point) -> Float {
        let v = wall.light
        let x = p.x/width
        let y = clamp((p.y-wall.base)/(wall.top-wall.base),0,1)
        let base = (v.x+(v.y-v.x)*x)*(1-y)+(v.z+(v.w-v.z)*x)*y
        var light = base*(n.y < 0 ? 0.75 : 1)
        guard recessed, p.y<=plan.street+floorHeight+0.001 else { return light }
        // The covered walk loses sky towards the back and at the jambs.
        let height = p.y-plan.street-0.13
        let jamb = min(p.x,width-p.x)-0.4
        let edge = max(0,min(jamb,height,floorHeight-0.13-height))
        let contact = max(0,1-edge/0.72)
        light *= 1-0.52*contact*contact
        guard p.z>0.008 else { return light }
        let axis = simd_cross(abs(n.z)<0.9 ? Point(0,0,-1) : Point(1,0,0),n)
        let tangent = simd_cross(n,axis)
        var visible: Float = 0, total: Float = 0
        for ray in Self.hemisphere {
            let d = axis*ray.x+tangent*ray.y+n*ray.z
            let weight: Float = d.y>=0 ? 1 : 0.24
            total += weight
            guard d.z < -0.0001 else { continue }
            let x = p.x-p.z*d.x/d.z
            let y = max(0,height)-p.z*d.y/d.z
            if x>=0.385 && x<=width-0.385 && y >= -0.015 && y<=floorHeight-0.115 {
                visible += weight
            }
        }
        // The street samples are taken at the outer wall. Under the slab
        // the soffit also blocks the high sky above the aperture.
        let rise = max(0,floorHeight-0.13-height)
        let sky = 1-0.66*p.z/hypot(p.z,rise)
        return light*sky*(0.16+0.84*visible/total)
    }

    func finishWall() {
        guard let contacts, !contacts.panels.isEmpty else { return }
        let radius = HarborContactRadius
        if close && !recessed && wall.base<=plan.street {
            // The pavement belongs to the terrain batch. Include its opaque
            // half-space here so the wall still meets the ground in shade.
            contacts.solids.append(HarborAOBox(low:[-radius,wall.base-radius,-radius],
                                               high:[width+radius,plan.street,0]))
        }
        let normal = Point(0,0,-1), outward = world(normal)
        let offset = self.origin
        for panel in contacts.panels {
            let slot = panel.slot
            let l = panel.l, r = panel.r, b = panel.b, t = panel.t
            let nearby = contacts.solids.filter {
                $0.high.y>b-radius && $0.low.y<t+radius && $0.high.x>l-radius && $0.low.x<r+radius
            }
            let origin = panel.uvOrigin
            guard !nearby.isEmpty else {
                face(shell,slot,[l,b,0],[l,t,0],[r,t,0],[r,b,0],normal,panel.uvSize,origin)
                continue
            }
            // Sample the contact and its falloff. Corners alone miss a slab
            // halfway up a panel or spread its shadow across a whole storey.
            var xs: Set<Float> = [l,r], ys: Set<Float> = [b,t]
            for box in nearby {
                // Shallow trim loses most of its influence within two
                // depths. Deep projections need a midpoint sample too.
                let reach = min(radius,-2.4*box.low.z)
                let step = min(0.30,-box.low.z)
                for x in [box.low.x,box.high.x] {
                    for u in [x-step,x+step] where u>l && u<r { xs.insert(u) }
                }
                let distances: [Float] = reach == radius ? [0,radius/2,radius] : [0,reach]
                for d in distances {
                    for y in [box.low.y-d,box.high.y+d] where y>b && y<t { ys.insert(y) }
                }
            }
            // Keep the same columns through the falloff. A long diagonal
            // from a ledge corner to a bare wall spreads shadow past its edge.
            let columns = xs.sorted(), stride = UInt32(columns.count)
            let uvScale = panel.uvSize/Vec(r-l,t-b)
            nearby.withUnsafeBufferPointer { boxes in
                for y in ys.sorted() {
                    for x in columns {
                        let p = Point(x,y,0)
                        let visibility = HarborContactVisibility(p,normal,boxes.baseAddress,Int32(boxes.count))
                        let light = shade(p,normal)*visibility
                        let i = shell.vertex(offset+world(p),outward,origin+Vec(x-l,t-y)*uvScale,light)
                        if x>l && y>b {
                            shell.triangle(slot,i-stride-1,i-1,i)
                            shell.triangle(slot,i-stride-1,i,i-stride)
                        }
                    }
                }
            }
        }
    }

    func face(_ batch: CityBatch,_ slot: Int,_ a: Point,_ b: Point,_ c: Point,_ d: Point,
              _ normal: Point,_ size: Vec,_ origin: Vec = .zero,_ tint: SIMD4<Float> = .one,
              subdivide: Bool = false) {
        let normalWorld = world(normal)
        let offset = self.origin
        func add(_ p: Point,_ uv: Vec,_ factor: Float) {
            let light = factor*shade(p,normal)
            batch.vertex(offset+world(p),normalWorld,origin+uv*size,light)
        }
        if close && subdivide && recessed {
            let nx = max(1,Int(ceil(simd_length(d-a)/0.55)))
            let ny = max(1,Int(ceil(simd_length(b-a)/0.55)))
            func corner(_ i: Int,_ j: Int) {
                let u = Float(i)/Float(nx), v = Float(j)/Float(ny)
                let point = a+(d-a)*u+(b-a)*v
                add(point,[u,1-v],1)
            }
            for j in 0..<ny {
                for i in 0..<nx {
                    corner(i,j); corner(i,j+1); corner(i+1,j+1); corner(i+1,j)
                    batch.quad(slot)
                }
            }
        } else {
            add(a,[0,1],tint.x); add(b,[0,0],tint.y)
            add(c,[1,0],tint.z); add(d,[1,1],tint.w)
            batch.quad(slot)
        }
    }

    // Anchor metre-scale tiles to the wall plane so adjacent panels and
    // vertical roof ends share a continuous course at every detail level.
    func blindUV(_ x: Float,_ y: Float) -> Vec {
        Vec(simd_dot(wall.start,wall.along)+x,plan.top-y)
    }

    var masonrySlot: Int { storefront == nil ? plan.blindWallSlot : plan.storefrontWallSlot }

    /// Fit the storefront photo to the bay and keep blind walls continuous.
    func facadePanel(_ l: Float,_ r: Float,_ b: Float,_ t: Float,_ z: Float = 0,
                     part: StorefrontPhoto.Part = .pier,trade: String = "") {
        guard r-l>0.0001, t-b>0.0001 else { return }
        if let shop = storefront, part != .pier || r-l <= floorHeight*0.25 {
            if part == .bay {
                let span = t-b
                var x = l
                let run = plan.storefrontRun(width:r-l,height:span,trade:trade)
                for bay in run {
                    let room = r-x
                    guard room>0.02 else { break }
                    let natural = max(span*bay.photo.sourceAspect,0.001)
                    let w = min(bay.width,room)
                    let coverage = min(1,w/natural)
                    let fraction = bay.photo.fasciaFraction
                    let seam = t-span*fraction
                    if seam>b+0.02 {
                        panel(shell,bay.photo.slot,x,x+w,b,seam,z,
                              [-coverage,max(0.001,1-fraction)],[1,fraction])
                    }
                    if t>seam+0.02 {
                        panel(shell,masonrySlot,x,x+w,seam,t,z,nil,blindUV(x,t),blind:true)
                    }
                    x += w
                }
                if r-x>0.02 {
                    panel(shell,masonrySlot,x,r,b,t,z,nil,blindUV(x,t),blind:true)
                }
                return
            }
            let repeatPhoto = part == .head || (part == .foot && t>plan.street)
            let count = repeatPhoto ? shop.repeats(width:r-l,height:floorHeight) : 1
            let pitch = (r-l)/Float(count)
            if let uv = shop.uv(part,span:[pitch,t-b]) {
                for i in 0..<count {
                    panel(shell,shop.slot,l+Float(i)*pitch,l+Float(i+1)*pitch,b,t,z,uv.size,uv.origin)
                }
                return
            }
        }
        panel(shell,masonrySlot,l,r,b,t,z,nil,blindUV(l,t),blind:true)
    }

    func panel(_ batch: CityBatch,_ slot: Int,_ l: Float,_ r: Float,_ b: Float,_ t: Float,
               _ z: Float = 0,_ size: Vec? = nil,_ origin: Vec? = nil,light: Float = 1,blind: Bool = false) {
        guard r-l>0.0001, t-b>0.0001 else { return }
        let uvOrigin = origin ?? (slot == CityMesh.stone ? Vec(l,0) : .zero)
        let uvSize = size ?? Vec(r-l,t-b)
        // The recessed entrance already integrates its ceiling, jambs and floor.
        if let contacts, batch === shell, z==0, blind || CityMesh.isFittedFacade(slot) || CityMesh.isStorefront(slot) || CityMesh.isElevation(slot),
           !recessed || b>=plan.street+floorHeight-0.001 {
            contacts.panels.append(.init(slot:slot,l:l,r:r,b:b,t:t,uvOrigin:uvOrigin,uvSize:uvSize))
            return
        }
        face(batch,slot,[l,b,z],[l,t,z],[r,t,z],[r,b,z],[0,0,-1],
             uvSize,uvOrigin,SIMD4(repeating:light),
             subdivide:batch === shell && t<=plan.street+floorHeight+0.001)
    }

    // Visibility at the two depths, in the same order as the endpoints.
    func side(_ batch: CityBatch,_ slot: Int,_ x: Float,_ b: Float,_ t: Float,_ z: Float,_ end: Float,
              light: Vec = .one) {
        face(batch,slot,[x,b,z],[x,t,z],[x,t,end],[x,b,end],[end>z ? 1 : -1,0,0],
             [abs(end-z),t-b],.zero,[light.x,light.x,light.y,light.y])
    }

    func slab(_ batch: CityBatch,_ slot: Int,_ l: Float,_ r: Float,_ y: Float,_ z: Float,_ end: Float,
              light: Vec = .one) {
        face(batch,slot,[l,y,z],[l,y,end],[r,y,end],[r,y,z],[0,end>z ? 1 : -1,0],
             [r-l,abs(end-z)],.zero,[light.x,light.y,light.y,light.x])
    }

    func fin(_ batch: CityBatch,_ slot: Int,_ l: Float,_ r: Float,_ b: Float,_ t: Float,_ z: Float,_ end: Float,
             contact: Float = 1) {
        panel(batch,slot,l,r,b,t,z)
        side(batch,slot,l,b,t,end,z,light:[contact,1])
        side(batch,slot,r,b,t,z,end,light:[1,contact])
    }

    func ledge(_ batch: CityBatch,_ l: Float,_ r: Float,_ y: Float,_ depth: Float,
               _ thickness: Float,_ back: Float = 0,_ slot: Int = CityMesh.stone,
               bakedShadow: Bool = false, front: (() -> Void)? = nil) {
        let b = y-thickness
        // Keep the solid silhouette at street distance without subdividing
        // the wall behind it for close contact shadows.
        if close && !bakedShadow { contacts?.solids.append(HarborAOBox(low:[l,b,-depth],high:[r,y,0])) }
        // Unfold the nose and returns between the top and underside.
        let v = slot == CityMesh.stone ? depth+back : -y
        face(batch,slot,[l,y,-depth],[l,y,back],[r,y,back],[r,y,-depth],[0,1,0],
             [r-l,depth+back],[l,v-depth-back],[1,0.48,0.48,1])
        face(batch,slot,[l,b,0],[l,b,-depth],[r,b,-depth],[r,b,0],[0,-1,0],
             [r-l,depth],[l,v+thickness],[0.46,0.86,0.86,0.46])
        if let front {
            front()
        } else {
            panel(batch,slot,l,r,b,y,-depth,[r-l,thickness],[l,v])
        }
        face(batch,slot,[l,b,0],[l,y,0],[l,y,-depth],[l,b,-depth],[-1,0,0],[depth,thickness],[l-depth,v])
        face(batch,slot,[r,b,-depth],[r,y,-depth],[r,y,0],[r,b,0],[1,0,0],[depth,thickness],[r,v])
    }

    func post(_ l: Float,_ r: Float,_ b: Float,_ t: Float,_ z: Float,_ end: Float,slot: Int = 8) {
        fin(shell,slot,l,r,b,t,z,end)
        face(shell,slot,[r,b,end],[r,t,end],[l,t,end],[l,b,end],[0,0,1],[r-l,t-b])
    }
}
