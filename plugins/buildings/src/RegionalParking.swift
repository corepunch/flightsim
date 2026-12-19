import Foundation
import simd

struct LCGarage: Decodable {
    let center, inward: Vec
    let width, depth, lintel: Float
    let exit: Bool?
    let maxHeight: Float?
    let access: String?
    var across: Vec { [-inward.y,inward.x] }
}

// MARK: - Open parking structures

extension RegionalBuilding {
    // The highest fixtures hang from the underside of the roof slab.
    func parkingCeiling(_ floor: Int) -> Float {
        floor+1 == floors ? top-0.28 : street+Float(floor+1)*storey
    }

    /// Check the triangulated footprint as well as the exposed edges so
    /// equipment stays inside stepped wings and clear of courtyards.
    fileprivate func fitsDeck(_ p: Vec, clearance: Float) -> Bool {
        guard walls.allSatisfy({ wall in
            let d = p-wall.start
            return length(d-wall.along*clamp(dot(d,wall.along),0,wall.width))>clearance
        }) else { return false }
        for i in stride(from:0,to:roof.count,by:3) {
            func position(_ offset: Int) -> SIMD3<Float> {
                let q = outline[Int(roof[i+offset])]
                return [q.x,0,q.y]
            }
            let triangle = CityTriangle(a:position(0),b:position(1),c:position(2))
            if triangle.height(at:p) != nil { return true }
        }
        return false
    }
}

extension CityBatch {
    /// Lay out the internal supports parallel to the longest surveyed edge.
    func parkingColumns(_ plan: RegionalBuilding,_ detail: BuildingDetail,_ garages: [LCGarage]) {
        guard detail != .skyline, let spine = plan.walls.max(by:{ $0.width<$1.width }) else { return }
        let u = spine.along, v = Vec(-u.y,u.x)
        let points = plan.outline.map { Vec(dot($0,u),dot($0,v)) }
        let low = points.reduce(points[0],simd_min), high = points.reduce(points[0],simd_max)
        let count = simd_max(Vec(repeating:1),((high-low)/11).rounded(.toNearestOrAwayFromZero))
        let pitch = (high-low)/count
        for i in 1..<Int(count.x) {
            for j in 1..<Int(count.y) {
                let p = low+Vec(Float(i),Float(j))*pitch
                let center = u*p.x+v*p.y
                guard plan.fitsDeck(center,clearance:4) else { continue }
                // Keep the upper supports. A ground-floor column must not
                // pass through the driveable volume below its lintel.
                let bay = garages.first { gate in
                    let offset = center-gate.center
                    return abs(dot(offset,gate.across)) < gate.width/2+0.4 &&
                        (-0.4...gate.depth+0.4).contains(dot(offset,gate.inward))
                }
                let bottom = bay?.lintel ?? plan.street
                let a = u*0.28, b = v*0.28
                let ring: [Vec] = [center-a-b,center+a-b,center+a+b,center-a+b]
                for k in ring.indices {
                    let l = ring[k], r = ring[(k+1)%4]
                    let normal = simd_normalize(SIMD3<Float>(r.y-l.y,0,l.x-r.x))
                    func row(_ y: Float,_ shade: Float,_ slot: Int = 7) {
                        let index = vertex([l.x,y,l.y],normal,[0,-y],shade)
                        vertex([r.x,y,r.y],normal,[0.56,-y],shade)
                        if y>bottom {
                            triangle(slot,index-2,index,index+1)
                            triangle(slot,index-2,index+1,index-1)
                        }
                    }
                    if detail == .flat {
                        row(bottom,0.40)
                        row(plan.top,0.48)
                        continue
                    }
                    row(bottom,0.24)
                    for level in 0..<plan.floors {
                        let y = plan.street+Float(level)*plan.storey
                        if y+plan.storey*0.45>bottom { row(y+plan.storey*0.45,0.78,CityMesh.orange) }
                        if y+plan.storey>bottom { row(y+plan.storey,0.24) }
                    }
                }
            }
        }
    }
}

extension ElevationBuilder {
    func parkingBays() {
        let front = wall.front
        if let front {
            ground(front,plan.street+floorHeight)
        } else {
            facadePanel(0,width,wall.base,min(wall.top,plan.street))
        }
        let count = max(1,Int((width/7).rounded()))
        let step = width/Float(count), pier = min(step/2,0.26)
        let lights = (0..<count).compactMap { i -> Float? in
            guard detail != .skyline, step>=5.6 else { return nil }
            let x = (Float(i)+0.5)*step
            let center = wall.start+world([x,0,1.8]).xz
            return plan.fitsDeck(center,clearance:1.6) ? x : nil
        }
        for floor in (front == nil ? 0 : 1)..<plan.floors {
            let y = plan.street+Float(floor)*floorHeight
            let base = max(wall.base,y), top = min(wall.top,y+floorHeight)
            guard top>base else { continue }
            // The survey sets the ground floor at the lowest corner of the lot.
            let sill = max(base,y+min(floor == 0 ? 1.32 : 0.98,floorHeight*0.46))
            let beam = min(top,y+floorHeight-0.32)
            guard beam>sill, width>1.6 else {
                facadePanel(0,width,base,top)
                continue
            }
            facadePanel(0,width,base,sill)
            facadePanel(0,width,beam,top)
            // Share the pier between neighbouring bays. Leave the space
            // between posts open even when the narrow returns drop away.
            for i in 0...count {
                let x = Float(i)*step
                facadePanel(max(0,x-pier),min(width,x+pier),sill,beam)
            }
            if detail == .skyline { continue }
            // The diffuser folds down from the ceiling so it remains visible
            // from the pavement without a light source per fixture.
            let ceiling = plan.parkingCeiling(floor)
            if top+0.001>=ceiling {
                for (i,x) in lights.enumerated() where (i+plan.seed+floor*3)%5 != 0 {
                    face(shell,CityMesh.deckLight,[x-0.75,ceiling-0.12,1.91],[x-0.75,ceiling,1.69],
                         [x+0.75,ceiling,1.69],[x+0.75,ceiling-0.12,1.91],[0,-0.878,-0.479],[1.5,0.25])
                }
            }
            if floor==0 && beam-sill>0.6 {
                panel(shell,39,0,width,sill+0.37,sill+0.47,0.12)
                if close {
                    for i in 0..<count {
                        let x = (Float(i)+0.5)*step
                        panel(shell,39,x-0.035,x+0.035,sill,sill+0.37,0.12)
                    }
                }
            }
            guard close else { continue }
            slab(shell,7,0,width,sill,0,0.24)
            for i in 0..<count {
                let l = Float(i)*step+pier, r = Float(i+1)*step-pier
                side(shell,7,l,sill,beam,0,0.42)
                side(shell,7,r,sill,beam,0.42,0)
                slab(shell,8,l,r,beam,0.42,0)
            }
        }
    }
}
