import SceneKit
import simd

/// Bake AO from the assembled steel volumes into metre-mapped mesh sections.
final class RailSteelwork {
    private struct Ends {
        let startAcross, endAcross: SIMD3<Float>
    }

    private struct Member {
        var center: SIMD3<Float>
        let size: SIMD3<Float>
        let axes: simd_float3x3
        let divisions: SIMD3<Int>
        let slot: RailFinish
        let capped: Bool
        let ends: Ends?

        var occluder: HarborRailOccluder {
            HarborRailOccluder(center:center,half:size/2,worldToMember:axes.transpose)
        }

        var extent: SIMD3<Float> {
            let (x,y,z) = axes.columns
            return (simd_abs(x)*size.x+simd_abs(y)*size.y+simd_abs(z)*size.z)/2
        }

        func draw(_ batch: CityBatch,visibility: (SIMD3<Float>,SIMD3<Float>) -> Float) {
            let (x,y,z) = axes.columns
            // Use opposite winding on the paired faces and preserve metric
            // UVs through the AO subdivisions.
            for (n,u,v,depth,width,height,columns,rows) in [
                (x,y,z,size.x,size.y,size.z,divisions.y,divisions.z),
                (-x,-y,z,size.x,size.y,size.z,divisions.y,divisions.z),
                (y,z,x,size.y,size.z,size.x,divisions.z,divisions.x),
                (-y,-z,x,size.y,size.z,size.x,divisions.z,divisions.x),
                (z,x,y,size.z,size.x,size.y,divisions.x,divisions.y),
                (-z,-x,y,size.z,size.x,size.y,divisions.x,divisions.y),
            ] {
                if !capped && abs(simd_dot(n,z))>0.99 { continue }
                let side = simd_dot(n,x)
                let painted = slot == .wall && abs(side)>0.99
                let finish: RailFinish
                switch slot {
                case .wall where !painted: finish = .tile
                case .tread where simd_dot(n,y)<0.99: finish = .boards
                default: finish = slot
                }
                let origin = center+(n*depth-u*width-v*height)/2
                let stride = UInt32(columns+1)
                var start: UInt32 = 0
                for row in 0...rows {
                    let b = Float(row)*height/Float(rows)
                    for column in 0...columns {
                        let a = Float(column)*width/Float(columns)
                        let q = origin+u*a+v*b
                        let p: SIMD3<Float>
                        if let ends {
                            let local = q-center
                            let t = simd_dot(local,z)/size.z+0.5
                            let across = ends.startAcross+(ends.endAcross-ends.startAcross)*t
                            p = q+(across-x)*simd_dot(local,x)
                        } else {
                            p = q
                        }
                        // Side faces run up the member first. Keep the grout level
                        // and the two prints upright on opposite sides of the stairs.
                        var uv = Vec(a,b)
                        if painted {
                            let s = b/height, t = a/width
                            uv = side>0 ? [1-s,(1-t)/2] : [s,(1+t)/2]
                        } else if finish == .tile {
                            uv = abs(side)>0.99 ? [b,a] : uv
                        }
                        let index = batch.vertex(p,n,uv,visibility(p,n))
                        if row==0 && column==0 { start=index }
                    }
                }
                for row in 0..<rows {
                    for column in 0..<columns {
                        let a = start+UInt32(row)*stride+UInt32(column)
                        batch.triangle(finish.rawValue,a,a+1,a+stride+1)
                        batch.triangle(finish.rawValue,a,a+stride+1,a+stride)
                    }
                }
            }
        }
    }

    private var members = [Member]()
    private(set) var overheadCover = [RailCameraClearance.Cover]()

    /// Repeat a group before spatial partitioning so each copy gets local AO and camera clearance.
    func array(count: Int,translation: SIMD3<Float>,_ build: () -> Void) {
        guard count>0 else { return }
        let first = members.count, firstCover = overheadCover.count
        build()
        let group = first..<members.count, covers = firstCover..<overheadCover.count
        for i in 1..<count {
            let delta = translation*Float(i)
            for index in group {
                var copy = members[index]
                copy.center += delta
                members.append(copy)
            }
            for index in covers {
                let cover = overheadCover[index]
                overheadCover.append(.init(center:cover.center+delta.xz,along:cover.along,half:cover.half,
                                           underside:cover.underside+delta.y))
            }
        }
    }

    func box(_ center: SIMD3<Float>,along forward: SIMD3<Float>,size: SIMD3<Float>,
             slot: RailFinish,divisions: SIMD3<Int> = [1,1,1],capped: Bool = true,overhead: Bool = false) {
        let z = simd_normalize(forward)
        let x = simd_normalize(simd_cross(SIMD3<Float>(0,1,0),z))
        let axes = simd_float3x3(x,simd_cross(z,x),z)
        members.append(Member(center:center,size:size,axes:axes,divisions:divisions,slot:slot,capped:capped,ends:nil))
        if overhead {
            overheadCover.append(.init(center:center.xz,along:z.xz,half:Vec(size.x,size.z)/2,
                                       underside:center.y-size.y/2))
        }
    }

    func beam(_ a: SIMD3<Float>,_ b: SIMD3<Float>,width: Float,depth: Float,slot: RailFinish = .girder,
              segments: Int = 1,capped: Bool = true,overhead: Bool = false) {
        guard distance(a,b)>0.01 else { return }
        box((a+b)/2,along:b-a,size:[width,depth,distance(a,b)],slot:slot,divisions:[1,1,segments],
            capped:capped,overhead:overhead)
    }

    /// Extrude to a shared cross-section at each bend so adjacent plates meet.
    func strip(_ a: SIMD3<Float>,_ b: SIMD3<Float>,startAcross: SIMD3<Float>,endAcross: SIMD3<Float>,
               width: Float,depth: Float,overhead: Bool = false) {
        let length = distance(a,b)
        guard length>0.01 else { return }
        let z = (b-a)/length, y = SIMD3<Float>(0,1,0)
        let axes = simd_float3x3(simd_cross(y,z),y,z)
        members.append(Member(center:(a+b)/2,size:[width,depth,length],axes:axes,divisions:[1,1,1],
                              slot: .girder,capped:false,ends:Ends(startAcross:startAcross,endAcross:endAcross)))
        if overhead {
            let x = axes.columns.0
            let side = max(abs(simd_dot(x,startAcross)),abs(simd_dot(x,endAcross)))
            let end = max(abs(simd_dot(z,startAcross)),abs(simd_dot(z,endAcross)))
            overheadCover.append(.init(center:(a.xz+b.xz)/2,along:z.xz,half:[side*width/2,(length+end*width)/2],
                                       underside:a.y-depth/2))
        }
    }

    func node(_ palette: [SCNMaterial]) -> SCNNode {
        func cell(_ p: SIMD3<Float>,pitch: Float) -> SIMD2<Int> {
            SIMD2(Int(floor(p.x/pitch)),Int(floor(p.z/pitch)))
        }
        // A sample can only reach members whose expanded bounds reach its cell.
        let pitch: Float = 2
        var neighbors = [SIMD2<Int>:[HarborRailOccluder]]()
        var sections = [SIMD2<Int>:[Member]]()
        for member in members {
            let extent = member.extent+HarborRailContactRadius
            let low = cell(member.center-extent,pitch:pitch)
            let high = cell(member.center+extent,pitch:pitch)
            let volume = member.occluder
            for x in low.x...high.x {
                for z in low.y...high.y {
                    neighbors[[x,z],default:[]].append(volume)
                }
            }
            sections[cell(member.center,pitch:40),default:[]].append(member)
        }
        let root = SCNNode()
        root.name = "Elevated steelwork"
        for section in sections.values {
            let batch = CityBatch()
            for member in section {
                member.draw(batch) { p,n in
                    (neighbors[cell(p,pitch:pitch)] ?? []).withUnsafeBufferPointer { boxes in
                        HarborRailVisibility(p,n,boxes.baseAddress,Int32(boxes.count))
                    }
                }
            }
            if let mesh = batch.mesh() { root.addChildNode(mesh.node(palette)) }
        }
        return root
    }
}
