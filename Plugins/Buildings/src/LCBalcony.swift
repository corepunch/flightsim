import simd

/// One draw group for the slabs and one for the metalwork in each streamed cell.
enum BalconyFinish: Int, CaseIterable {
    case concrete, iron
}

extension ElevationBuilder {
    func balcony(_ door: FacadeRect,depth: Float) {
        let span = min(door.height,door.width,depth*3)
        let h = min(1.04,span*0.52)
        let thickness = min(0.17,span*0.085)
        // The photograph already carries the shadow under the sill.
        ledge(balconies,door.l,door.r,door.b,depth,thickness,0,BalconyFinish.concrete.rawValue,
              bakedShadow:true)
        guard detail != .skyline else { return }

        let slot = BalconyFinish.iron.rawValue
        let radius = h*0.028
        let inset = radius*2
        let l = door.l+inset, r = door.r-inset, z = inset-depth
        let floor = door.b, top = floor+h
        let path: [Point] = [[l,0,0],[l,0,z],[r,0,z],[r,0,0]]
        let corners: [Point] = [[-1,0,0],[-1,0,-1],[1,0,-1],[1,0,0]]
        let up = Point(0,1,0)

        // Mitre the handrail at the corners. The open ends meet the wall.
        func rail(_ i: Int,_ base: Float,_ size: Float) {
            let a = path[i]+base*up, b = path[i+1]+base*up
            let offset = up*(2*size)
            let outside = simd_normalize(simd_cross(up,b-a))
            let p = a+corners[i]*size, q = b+corners[i+1]*size
            let s = a-corners[i]*size, t = b-corners[i+1]*size
            let uv = Vec(simd_length(b-a),2*size)
            let start = Vec(a.x+a.z,base)
            face(balconies,slot,p,p+offset,q+offset,q,outside,uv,start)
            face(balconies,slot,t,t+offset,s+offset,s,-outside,uv,start)
            face(balconies,slot,p+offset,s+offset,t+offset,q+offset,up,uv,start)
            face(balconies,slot,s,p,q,t,-up,uv,start)
        }

        func upright(_ point: Point,_ half: Float,_ base: Float) {
            let a = point.x-half, b = point.x+half
            let front = point.z-half, back = point.z+half, end = top-2*radius
            let uv = Vec(2*half,end-base), origin = Vec(a+front,base)
            panel(balconies,slot,a,b,base,end,front,uv,origin)
            face(balconies,slot,[b,base,back],[b,end,back],[a,end,back],[a,base,back],[0,0,1],uv,origin)
            side(balconies,slot,a,base,end,back,front)
            side(balconies,slot,b,base,end,front,back)
        }

        for i in 0..<3 {
            rail(i,top-2*radius,radius)
            if i>0 { upright(path[i],radius,floor) }
            let delta = path[i+1]-path[i]
            let length = simd_length(delta)
            if close {
                rail(i,floor+0.09*h,radius*0.58)
                let count = max(1,Int(ceil(length/0.18)))
                for j in 1..<count {
                    let p = path[i]+delta*(Float(j)/Float(count))
                    upright(p,radius*0.47,floor+0.09*h+1.16*radius)
                }
            }
        }
    }
}
