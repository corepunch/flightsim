import simd

extension ElevationBuilder {
    func masonryPanel(_ rect: FacadeRect, at z: Float = 0) {
        facadePanel(rect.l,rect.r,rect.b,rect.t,z)
    }

    /// Keep rectangular remnants in the wall contact pass. At a curved
    /// head the triangles follow the same chords as the vaulted ceiling.
    func subtract(_ cut: FacadeCut, from band: inout FacadeBand, at z: Float = 0) {
        band.subtract(cut) { rect,part in
            facadePanel(rect.l,rect.r,rect.b,rect.t,z,part:part)
        } spandrel: { a,b,top in
            let normal = Point(0,0,-1), offset = self.origin
            func point(_ v: Vec) {
                let p = Point(v.x,v.y,z)
                let uv = blindUV(v.x,v.y)
                shell.vertex(offset+world(p),world(normal),uv,shade(p,normal))
            }
            if a.y<top {
                point(a); point([a.x,top]); point([b.x,top])
                shell.triangle(masonrySlot)
            }
            if b.y<top {
                point(a); point([b.x,top]); point(b)
                shell.triangle(masonrySlot)
            }
        }
    }

    func windowBand(_ l: Float,_ r: Float,_ y: Float,_ top: Float,_ sill: Float,_ head: Float) -> FacadeBand {
        facadePanel(l,r,y,sill,part:.foot)
        facadePanel(l,r,head,top,part:.head)
        return FacadeBand(.init(l:l,r:r,b:sill,t:head))
    }

    func lining(_ cut: FacadeCut,_ batch: CityBatch,_ slot: Int, at z: Float = 0,
                contact: Float = 1, photoUV: ((Point,Point) -> Vec)? = nil) {
        cut.reveals { surface in
            let tint: SIMD4<Float>
            switch surface.edge {
            case .left: tint = [1,1,contact,contact]
            case .right: tint = [contact,contact,1,1]
            case .head: tint = [contact,1,1,contact]
            case .base: tint = .one
            }
            let a = surface.origin+Point(0,0,z), d = a+surface.across
            let b = a+surface.up
            if let photoUV {
                let origin = photoUV(b,surface.normal)
                let size = photoUV(d,surface.normal)-origin
                face(batch,slot,a,b,d+surface.up,d,surface.normal,size,origin,tint)
                return
            }
            let origin: Vec
            let size = Vec(simd_length(surface.across),simd_length(surface.up))
            let edge = blindUV(b.x,b.y)
            switch surface.edge {
            case .right: origin = edge-Vec(size.x,0)
            case .base: origin = edge-Vec(0,size.y)
            case .left, .head: origin = edge
            }
            face(batch,slot,a,b,d+surface.up,d,surface.normal,size,origin,tint)
        }
    }
}
