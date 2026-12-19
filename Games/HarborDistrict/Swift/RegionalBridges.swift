import Foundation
import simd

/// A route carries the cross-section through bends, ramps and cell boundaries.
/// Use its two edges for wheel contact, guardrail collision and the visible deck.
struct BridgeSpan {
    struct Station {
        let center, right: Vec
        let level, rise: Float
        let pier: Bool

        init(_ reader: inout MeshReader) throws {
            center = try reader.position()
            level = try reader.meters()
            right = try reader.position()
            rise = try reader.meters()
            pier = try reader.byte()==1
            guard abs(length(right)-1)<0.01, rise>=0 else { throw CocoaError(.fileReadCorruptFile) }
        }

        func point(_ offset: Float,_ up: Float = 0) -> SIMD3<Float> {
            let p = center+right*offset
            return [p.x,level+up,p.y]
        }
    }

    let start, end: Station
    let width, distanceAlong, extent: Float
    let lanes, surface: Int
    var guarded: Bool { min(start.rise,end.rise)>=0.2 }

    static func route(_ reader: inout MeshReader) throws -> [BridgeSpan] {
        let count = try reader.short(), width = try reader.meters()
        let lanes = try reader.byte(), surface = try reader.byte()
        guard count>=2, width>0, width<=20, (1...6).contains(lanes),
              [1,11,35,36,CityMesh.cycleway].contains(surface) else { throw CocoaError(.fileReadCorruptFile) }
        var a = try Station(&reader), spans = [BridgeSpan]()
        var d: Float = 0
        for _ in 1..<count {
            let b = try Station(&reader)
            let extent = distance(a.center,b.center)
            guard extent>0 else { throw CocoaError(.fileReadCorruptFile) }
            spans.append(BridgeSpan(start:a,end:b,width:width,distanceAlong:d,extent:extent,
                                    lanes:lanes,surface:surface))
            d += extent
            a = b
        }
        return spans
    }

    var deck: [CityTriangle] {
        let l = -width/2, r = width/2
        return [CityTriangle(a:start.point(l),b:start.point(r),c:end.point(r)),
                CityTriangle(a:start.point(l),b:end.point(r),c:end.point(l))]
    }

    var support: CityMap.Building? {
        guard start.pier else { return nil }
        let f = Vec(start.right.y,-start.right.x)*0.6
        let l = start.point(-width*0.24).xz, r = start.point(width*0.24).xz
        let outline = [l-f,r-f,r+f,l+f]
        return CityMap.Building(points:outline,ends:[4],bottom:start.level-start.rise-1,
                                 top:start.level-0.5,low:outline.reduce(l,simd_min),high:outline.reduce(r,simd_max))
    }

    func draw(_ batch: CityBatch) {
        let half = width/2
        let a = start.point(-half), b = start.point(half), c = end.point(half), d = end.point(-half)
        let up = SIMD3<Float>(0,1,0)
        func quad(_ slot: Int,_ p: SIMD3<Float>,_ q: SIMD3<Float>,_ r: SIMD3<Float>,_ s: SIMD3<Float>) {
            let normal = simd_normalize(simd_cross(q-p,r-p))
            let w = simd_distance(p,q), h = simd_distance(p,s)
            batch.vertex(p,normal,[0,0],1)
            batch.vertex(q,normal,[w,0],1)
            batch.vertex(r,normal,[w,h],1)
            batch.vertex(s,normal,[0,h],1)
            batch.quad(slot)
        }
        let count = Float(lanes)
        func stripe(_ slot: Int,_ x: Float,_ y: Float,_ lift: Float,_ from: Float = 0,_ to: Float = 1) {
            func vertex(_ offset: Float,_ t: Float) {
                let p = start.point(offset,lift), q = end.point(offset,lift)
                let v = p+(q-p)*t
                let station = distanceAlong+t*extent
                if slot==CityMesh.pavers {
                    _ = batch.walkVertex(v,up,[station,offset+half],1,lawn:5,verge:5,course:station)
                } else if slot==1 || slot==9 {
                    batch.stripVertex(v,up,[station,offset*count/width],1,count)
                } else {
                    batch.vertex(v,up,v.xz,1)
                }
            }
            vertex(x,from)
            vertex(y,from)
            vertex(y,to)
            vertex(x,to)
            batch.quad(slot)
        }
        stripe(surface == CityMesh.cycleway ? 1 : surface,-half,half,0)
        if surface==1 && width>=4 {
            stripe(9,-half+0.20,-half+0.32,0.015)
            stripe(9,half-0.32,half-0.20,0.015)
            var dash = floor(distanceAlong/8)*8
            while dash<distanceAlong+extent {
                let from = max(0,(dash-distanceAlong)/extent)
                let to = min(1,(dash+3-distanceAlong)/extent)
                if to>from {
                    for i in 1..<lanes {
                        let offset = width*Float(i)/count-half
                        stripe(9,offset-0.06,offset+0.06,0.018,from,to)
                    }
                }
                dash += 8
            }
        }
        let depth = up*0.52
        quad(8,d-depth,c-depth,b-depth,a-depth)
        for (p,q) in [(d,a),(b,c)] {
            quad(8,p-depth,q-depth,q,p)
            if guarded {
                let inset = simd_normalize(simd_cross(up,q-p))*0.16
                let u = p+up*0.8, v = q+up*0.8
                quad(8,p,q,v,u)
                quad(8,q+inset,p+inset,u+inset,v+inset)
                quad(11,u,v,v+inset,u+inset)
            }
        }
        if let support {
            let base = up*(support.top-support.bottom)
            let corners = support.points.map { SIMD3<Float>($0.x,support.top,$0.y) }
            var p = corners.last!
            for q in corners {
                quad(8,q,p,p-base,q-base)
                p = q
            }
        }
    }
}
