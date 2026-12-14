import Foundation
import SceneKit
import CoreGraphics
import simd

/// Batches the triangulated ground and raised boundary of an irregular city block.
enum BlockPavementRenderer {
    private struct Mesh {
        var positions = [SCNVector3]()
        var normals = [SCNVector3]()
        var uv = [CGPoint]()
        var floor = [UInt32]()
        var curb = [UInt32]()
        var floorVertices = [Vec:UInt32]()

        mutating func floorVertex(_ p: Vec, height: Float) -> UInt32 {
            if let index = floorVertices[p] { return index }
            let index = UInt32(positions.count)
            positions.append(SCNVector3(p.x,height,p.y))
            normals.append(SCNVector3(0,1,0))
            uv.append(CGPoint(x:CGFloat(p.x),y:CGFloat(p.y)))
            floorVertices[p] = index
            return index
        }

        mutating func triangle(_ a: Vec, _ b: Vec, _ c: Vec, height: Float) {
            let area = (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
            guard abs(area) > 0.000001 else { return }
            let ia = floorVertex(a,height:height), ib = floorVertex(b,height:height)
            let ic = floorVertex(c,height:height)
            // In X/Z coordinates positive polygon area points down in 3D.
            floor += area > 0 ? [ia,ic,ib] : [ia,ib,ic]
        }

        mutating func quad(_ points: [SIMD3<Float>], normal: SIMD3<Float>, uv coords: [CGPoint]) {
            guard points.count == 4, coords.count == 4 else { return }
            let first = UInt32(positions.count)
            for (point,coordinate) in zip(points,coords) {
                positions.append(SCNVector3(point.x,point.y,point.z))
                normals.append(SCNVector3(normal.x,normal.y,normal.z))
                uv.append(coordinate)
            }
            let cross = simd_cross(points[1]-points[0],points[2]-points[0])
            let order: [UInt32] = simd_dot(cross,normal) >= 0
                ? [0,1,2,0,2,3] : [0,3,2,0,2,1]
            curb += order.map { first+$0 }
        }
    }

    private static let up = SIMD3<Float>(0,1,0)
    private static let maximumStep: Float = 1.25
    private static let maximumCells = 18_000

    static func make(_ block: HarborRoads.Block, lots: [Lot]) -> SCNNode {
        let root = SCNNode()
        root.name = "BlockPavement"
        guard valid(block) else { return root }

        let xBounds = (block.outline.map(\.x).min()!,block.outline.map(\.x).max()!)
        let zBounds = (block.outline.map(\.y).min()!,block.outline.map(\.y).max()!)
        guard xBounds.1 > xBounds.0, zBounds.1 > zBounds.0 else { return root }
        let low = Vec(xBounds.0,zBounds.0), high = Vec(xBounds.1,zBounds.1)
        let occluders = HarborVertexAO.nearby(lots,low:low,high:high)
        let visibility = HarborVertexAO.field(for:occluders)
        var xs = cuts(axis:0,low:xBounds.0,high:xBounds.1,lots:occluders)
        var zs = cuts(axis:1,low:zBounds.0,high:zBounds.1,lots:occluders)
        if (xs.count-1)*(zs.count-1) > maximumCells {
            let area = (xBounds.1-xBounds.0)*(zBounds.1-zBounds.0)
            let step = max(maximumStep,sqrt(area/Float(maximumCells))*1.02)
            xs = uniformCuts(xBounds.0,xBounds.1,step:step)
            zs = uniformCuts(zBounds.0,zBounds.1,step:step)
        }

        var mesh = Mesh()
        for indices in block.triangles {
            var triangle = indices.map { block.inner[$0] }
            if area2(triangle) < 0 { triangle.swapAt(1,2) }
            let minX = triangle.map(\.x).min()!, maxX = triangle.map(\.x).max()!
            let minZ = triangle.map(\.y).min()!, maxZ = triangle.map(\.y).max()!
            let xCells = overlappingCells(xs,low:minX,high:maxX)
            let zCells = overlappingCells(zs,low:minZ,high:maxZ)
            for ix in xCells {
                for iz in zCells {
                    let rect = [Vec(xs[ix],zs[iz]),Vec(xs[ix+1],zs[iz]),
                                Vec(xs[ix+1],zs[iz+1]),Vec(xs[ix],zs[iz+1])]
                    let clipped = clip(rect,to:triangle)
                    guard clipped.count >= 3, abs(area2(clipped)) > 0.000001 else { continue }
                    for i in 1..<(clipped.count-1) {
                        mesh.triangle(clipped[0],clipped[i],clipped[i+1],height:HarborPavement.slab)
                    }
                }
            }
        }

        curbRing(block.outline,block.inner,mesh:&mesh)
        guard !mesh.floor.isEmpty, !mesh.curb.isEmpty else { return root }
        let geometry = SCNGeometry(sources:[.init(vertices:mesh.positions),.init(normals:mesh.normals),
                                               .init(textureCoordinates:mesh.uv),
                                               HarborVertexAO.source(mesh.positions.map {
                                                   visibility(SIMD3<Float>($0))
                                               })],
                                   elements:[SCNGeometryElement(indices:mesh.floor,primitiveType:.triangles),
                                             SCNGeometryElement(indices:mesh.curb,primitiveType:.triangles)])
        geometry.materials = [StreetBlockRenderer.concrete,StreetBlockRenderer.curb]
        let floor = SCNNode(geometry:geometry)
        floor.name = "BlockPavement:surface-and-curb"
        floor.castsShadow = false
        root.addChildNode(floor)
        return root
    }

    private static func valid(_ block: HarborRoads.Block) -> Bool {
        guard block.outline.count >= 3, block.inner.count == block.outline.count,
              block.triangles.allSatisfy({ $0.count == 3 && $0.allSatisfy { block.inner.indices.contains($0) } })
        else { return false }
        return block.triangles.contains { triangle in
            let a = block.inner[triangle[0]], b = block.inner[triangle[1]], c = block.inner[triangle[2]]
            return abs((b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)) > 0.000001
        }
    }

    private static func cuts(axis: Int, low: Float, high: Float, lots: [Lot]) -> [Float] {
        let walls = lots.flatMap { [$0.lower[axis],$0.upper[axis]] }.filter { low < $0 && $0 < high }
        let boundaries = ([low] + Set(walls).sorted() + [high]).sorted()
        var values = [boundaries[0]]
        for (a,b) in zip(boundaries,boundaries.dropFirst()) {
            let step: Float = b-a <= 4 ? 0.5 : maximumStep
            let count = max(1,Int(ceil((b-a)/step)))
            for i in 1...count { values.append(a+(b-a)*Float(i)/Float(count)) }
        }
        return values
    }

    private static func uniformCuts(_ low: Float, _ high: Float, step: Float) -> [Float] {
        let count = max(1,Int(ceil((high-low)/step)))
        return (0...count).map { low+(high-low)*Float($0)/Float(count) }
    }

    private static func lowerBound(_ values: [Float], _ value: Float) -> Int {
        var low = 0, high = values.count
        while low < high {
            let middle = (low+high)/2
            if values[middle] < value { low = middle+1 } else { high = middle }
        }
        return low
    }

    private static func overlappingCells(_ cuts: [Float], low: Float, high: Float) -> Range<Int> {
        let first = max(0,lowerBound(cuts,low)-1)
        let end = min(cuts.count-1,lowerBound(cuts,high))
        return first..<max(first,end)
    }

    private static func area2(_ polygon: [Vec]) -> Float {
        zip(polygon,polygon.dropFirst()+polygon.prefix(1)).reduce(0) {
            $0 + $1.0.x*$1.1.y - $1.1.x*$1.0.y
        }
    }

    /// Clips a grid cell against a positively wound triangulation face.
    private static func clip(_ subject: [Vec], to triangle: [Vec]) -> [Vec] {
        var polygon = subject
        for i in triangle.indices {
            let a = triangle[i], b = triangle[(i+1)%triangle.count], edge = b-a
            func side(_ p: Vec) -> Float { edge.x*(p.y-a.y)-edge.y*(p.x-a.x) }
            var result = [Vec]()
            var previous = polygon.last!, previousSide = side(previous)
            for current in polygon {
                let currentSide = side(current)
                if (previousSide < -0.00001 && currentSide > 0.00001) ||
                    (previousSide > 0.00001 && currentSide < -0.00001) {
                    result.append(previous+(current-previous)*(previousSide/(previousSide-currentSide)))
                }
                if currentSide >= -0.00001 { result.append(current) }
                previous = current
                previousSide = currentSide
            }
            polygon = result
            if polygon.isEmpty { break }
        }
        var compact = [Vec]()
        for point in polygon where compact.last.map({ simd_length_squared(point-$0) > 0.00000001 }) ?? true {
            compact.append(point)
        }
        if compact.count > 1, simd_length_squared(compact[0]-compact.last!) <= 0.00000001 { compact.removeLast() }
        return compact
    }

    private static func curbRing(_ outline: [Vec], _ inner: [Vec], mesh: inout Mesh) {
        let slab = HarborPavement.slab, lip = HarborPavement.lip
        var travel: Float = 0
        for i in outline.indices {
            let j = (i+1)%outline.count
            let a = outline[i], b = outline[j], c = inner[j], d = inner[i]
            let length = simd_length(b-a)
            guard length > 0.0001 else { continue }
            let tangent = (b-a)/length
            let outward = SIMD3<Float>(tangent.y,0,-tangent.x)
            let segments = max(1,Int(ceil(length/maximumStep)))
            for part in 0..<segments {
                let t0 = Float(part)/Float(segments), t1 = Float(part+1)/Float(segments)
                let oa = a+(b-a)*t0, ob = a+(b-a)*t1
                let ia = d+(c-d)*t0, ib = d+(c-d)*t1
                let start = travel+length*t0, end = travel+length*t1
                mesh.quad([SIMD3<Float>(oa.x,lip,oa.y),SIMD3<Float>(ia.x,lip,ia.y),
                           SIMD3<Float>(ib.x,lip,ib.y),SIMD3<Float>(ob.x,lip,ob.y)],normal:up,
                          uv:[CGPoint(x:CGFloat(oa.x),y:CGFloat(oa.y)),CGPoint(x:CGFloat(ia.x),y:CGFloat(ia.y)),
                              CGPoint(x:CGFloat(ib.x),y:CGFloat(ib.y)),CGPoint(x:CGFloat(ob.x),y:CGFloat(ob.y))])
                mesh.quad([SIMD3<Float>(oa.x,0,oa.y),SIMD3<Float>(oa.x,lip,oa.y),
                           SIMD3<Float>(ob.x,lip,ob.y),SIMD3<Float>(ob.x,0,ob.y)],normal:outward,
                          uv:[CGPoint(x:CGFloat(start),y:0),CGPoint(x:CGFloat(start),y:CGFloat(lip)),
                              CGPoint(x:CGFloat(end),y:CGFloat(lip)),CGPoint(x:CGFloat(end),y:0)])
                mesh.quad([SIMD3<Float>(ib.x,slab,ib.y),SIMD3<Float>(ib.x,lip,ib.y),
                           SIMD3<Float>(ia.x,lip,ia.y),SIMD3<Float>(ia.x,slab,ia.y)],normal:-outward,
                          uv:[CGPoint(x:CGFloat(end),y:CGFloat(slab)),CGPoint(x:CGFloat(end),y:CGFloat(lip)),
                              CGPoint(x:CGFloat(start),y:CGFloat(lip)),CGPoint(x:CGFloat(start),y:CGFloat(slab))])
            }
            travel += length
        }
    }
}
