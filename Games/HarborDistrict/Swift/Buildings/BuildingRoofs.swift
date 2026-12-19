import simd

/// Horizontal decks, roof contours and pitched surfaces.
extension CityBatch {
    func roof(_ plan: RegionalBuilding) {
        func surface(_ slot: Int,_ y: Float,_ light: Float) {
            let start = vertexCount
            for p in plan.outline { vertex([p.x,y,p.y],[0,1,0],p,light) }
            appendTriangles(plan.roof,slot:slot,offset:start)
        }
        if let details = plan.roofDetails {
            finishedRoof(details,plan)
        } else {
            surface(4,plan.top,1)
        }
        if plan.use == .garage {
            // A single two-sided surface separates each pair of storeys.
            surface(7,plan.street,0.34)
            for floor in 0..<plan.floors { surface(7,plan.parkingCeiling(floor),0.34) }
        }
        if plan.use.open || plan.use == .skybridge {
            let below = vertexCount
            for p in plan.outline { vertex([p.x,plan.bottom,p.y],[0,-1,0],p,0.64) }
            appendTriangles(plan.roof.reversed(),slot:7,offset:below)
        }
    }

    private func finishedRoof(_ details: RegionalBuilding.Roof,_ plan: RegionalBuilding) {
        // A zero alpha on the roof slot carries a local finish in RGB.
        // Plain decks keep their weathered concrete and vertex lighting.
        let color: SIMD4<Float>
        switch details.finish {
        case .unknown:
            let shade = Float(plan.seed%7)*0.018
            color = [0.115+shade,0.153+shade,0.204+shade,0]
        case .zinc: color = [0.21,0.26,0.32,0]
        case .slate: color = [0.062,0.082,0.11,0]
        case .tile: color = [0.37,0.11,0.058,0]
        case .glass: color = [0.27,0.38,0.45,0]
        case .planted: color = [0.10,0.20,0.06,0]
        }
        let slot = 4
        if details.vertices.isEmpty {
            let start = vertexCount
            for p in plan.outline { vertex([p.x,plan.top,p.y],[0,1,0],p,color) }
            appendTriangles(plan.roof,slot:slot,offset:start)
            return
        }
        // The plan stores CCW triangles in XZ. Reverse them for +Y.
        let offset = SIMD3<Float>(0,plan.top,0)
        for i in stride(from:0,to:details.vertices.count,by:3) {
            let a = details.vertices[i], b = details.vertices[i+2], c = details.vertices[i+1]
            let normal = simd_cross(b-a,c-a)
            guard simd_length_squared(normal)>1e-10 else { continue }
            let n = simd_normalize(normal)
            let end = abs(n.y)<0.001
            if end {
                // A vertical gable continues the blind wall beneath the roof.
                let along = simd_normalize(Vec(-n.z,n.x))
                for point in [a,b,c] {
                    let uv = Vec(simd_dot(point.xz,along),-point.y)
                    vertex(point+offset,n,uv,1)
                }
                triangle(plan.blindWallSlot)
            } else {
                for point in [a,b,c] { vertex(point+offset,n,point.xz,color) }
                triangle(slot)
            }
        }
    }
}

extension ElevationBuilder {
    /// Find a seat on the actual roof triangles. A frontage can cross several
    /// pitches, including hips and valleys on either side of the same bay.
    func roofFittings(_ roof: RegionalBuilding.Roof,_ front: RegionalBuilding.Front) {
        func height(_ x: Float,_ z: Float) -> Float? {
            let p = (origin+world([x,0,z])).xz
            let points = roof.vertices
            for i in stride(from:0,to:points.count,by:3) {
                let triangle = CityTriangle(a:points[i],b:points[i+1],c:points[i+2])
                if let h = triangle.height(at:p) { return plan.top+h }
            }
            return nil
        }
        func seat(_ x: Float,_ half: Float,_ z: Float) -> Float? {
            guard let l = height(x-half,z), let m = height(x,z), let r = height(x+half,z),
                  max(l,m,r)-min(l,m,r)<0.48 else { return nil }
            return min(l,m,r)
        }
        for run in wall.runs where run.count>0 {
            let pitch = (run.right-run.left)/Float(run.count)
            let half = min(0.73,pitch*0.32)
            guard half>=0.5 else { continue }
            for i in 0..<run.count {
                let x = run.left+(Float(i)+0.5)*pitch
                if front.hasCore && x+half>front.core.x && x-half<front.core.y { continue }
                // Leave a strip of roofing below the sill even on a shallow pitch.
                guard let start = seat(x,half,0.15), start>plan.top else { continue }
                let z = clamp(0.15*0.34/(start-plan.top),0.15,0.8)
                guard let foot = seat(x,half,z), foot-plan.top<0.6 else { continue }
                // Stop as soon as both cheeks and the cap disappear into the slope.
                for end: Float in [1.05,1.45,2,2.7,3.55,4.35,5] {
                    guard let back = seat(x,half,end) else { break }
                    if back-foot<1.6 { continue }
                    dormer(i,x,half,foot,z,end,gable:back-foot>=1.8 && plan.seed%3==0)
                    break
                }
            }
            // Stacks stand between bays, clear of the dormer cheeks.
            guard wall.mainFront, run.count>=2, pitch>2*(half+0.58) else { continue }
            let ends = run.count>=6 ? [1,run.count-1] : [plan.seed%2==0 ? 1 : run.count-1]
            for i in ends {
                let x = run.left+Float(i)*pitch
                for z: Float in [4.6,3.4,2.2] {
                    guard let a = seat(x,0.52,z), let b = seat(x,0.52,z+0.58),
                          min(a,b)>plan.high.y-1.05 else { continue }
                    chimney(x,min(a,b)-0.1,z,plan.seed+i)
                    break
                }
            }
        }
    }

    private func dormer(_ bay: Int,_ x: Float,_ half: Float,_ foot: Float,_ z: Float,_ end: Float,gable: Bool) {
        let l = x-half, r = x+half, b = foot-0.06, t = foot+1.46
        let zinc = CityMesh.guardCap
        let image = FacadeImage.named("buff"), fit = image.fit
        let cell = plan.facadeOrigin(for:image)+Vec(Float(bay),0)
        let inset = Vec(fit.left,fit.head)-Vec(repeating:0.1)
        panel(shell,image.wallSlot,l,r,b,t,z,(1-2*inset)/fit.grid,(cell+inset)/fit.grid)
        side(shell,zinc,l,b,t,end,z,light:[0.6,1])
        side(shell,zinc,r,b,t,z,end,light:[1,0.6])
        if close && gable {
            let ridge = t+0.3
            for p: Point in [[l,t,z],[x,ridge,z],[r,t,z]] {
                shell.vertex(origin+world(p),world([0,0,-1]),[p.x-l,ridge-p.y],shade(p,[0,0,-1]))
            }
            shell.triangle(7)
            let left = simd_normalize(Point(-0.3,half,0))
            let right = simd_normalize(Point(0.3,half,0))
            face(shell,zinc,[l,t,z],[l,t,end],[x,ridge,end],[x,ridge,z],left,[half,end-z])
            face(shell,zinc,[x,ridge,z],[x,ridge,end],[r,t,end],[r,t,z],right,[half,end-z])
        } else {
            slab(shell,zinc,l,r,t,z,end)
        }
        if close {
            panel(shell,7,l-0.05,r+0.05,t-0.08,t+0.02,z-0.05)
            slab(shell,7,l-0.05,r+0.05,t+0.02,z-0.05,z+0.05)
        }
    }

    private func chimney(_ x: Float,_ base: Float,_ z: Float,_ seed: Int) {
        let l = x-0.52, r = x+0.52, end = z+0.58
        let top = plan.high.y+0.82+Float(seed%5)*0.14
        post(l,r,base,top,z,end,slot:seed%3==0 ? 36 : 7)
        let iron = CityMesh.guardCap
        let lip: Float = close ? 0.07 : 0
        slab(shell,iron,l-lip,r+lip,top,z-lip,end+lip)
        guard close else { return }
        post(l-lip,r+lip,top-0.12,top,z-lip,end+lip,slot:iron)
        let count = 2+seed%2
        for i in 0..<count {
            let center = l+(Float(i)+0.5)*(r-l)/Float(count)
            let rim = top+0.42+Float((seed+i)%3)*0.09
            post(center-0.12,center+0.12,top,rim,z+0.17,end-0.17,slot:6)
            slab(shell,iron,center-0.12,center+0.12,rim,z+0.17,end-0.17)
        }
    }
}
