import SceneKit
import simd

/// Cut a mesh at the same radial planes on both levels of detail. Every
/// wedge maps linearly, so the edges of a hole and its glass stay coincident.
struct RoundedFacade {
    typealias V = SIMD3<Float>
    private let arc: HarborCornerArc
    private let wallScale: Float
    init(_ arc: HarborCornerArc) {
        self.arc = arc
        let length = (0..<16).reduce(Float(0)) { sum, i in
            sum + distance(arc.boundary(Float(i) / 16), arc.boundary(Float(i + 1) / 16))
        }
        wallScale = length / (2 * arc.radius)
    }

    private struct Vertex {
        var p, n: V
        var uv: Vec
        var color: SIMD4<Float>
        func mix(_ b: Vertex, _ t: Float) -> Vertex {
            Vertex(
                p: p + (b.p - p) * t, n: n + (b.n - n) * t, uv: uv + (b.uv - uv) * t,
                color: color + (b.color - color) * t)
        }
    }

    private func split(_ triangle: [Vertex], emit: ([Vertex]) -> Void) {
        var rest = triangle
        func cut(_ axis: Vec, _ poly: [Vertex]) -> ([Vertex], [Vertex]) {
            var out = [Vertex]()
            var inside = [Vertex]()
            var prev = poly.last!
            func side(_ v: Vertex) -> Float { simd_dot(arc.local([v.p.x, v.p.z]), axis) }
            var a = side(prev)
            for v in poly {
                let b = side(v)
                if (a < 0 && b > 0) || (a > 0 && b < 0) {
                    let p = prev.mix(v, a / (a - b))
                    out.append(p)
                    inside.append(p)
                }
                if b <= 0 { out.append(v) }
                if b >= 0 { inside.append(v) }
                prev = v
                a = b
            }
            if poly.allSatisfy({ side($0) == 0 }) { return ([], inside) }
            return (out, inside)
        }
        let coords = triangle.map { arc.local([$0.p.x, $0.p.z]) }
        if coords.allSatisfy({ $0.x <= 0 }) || coords.allSatisfy({ $0.y <= 0 }) {
            emit(triangle)
            return
        }
        for axis: Vec in [[1, 0], [0, 1]] {
            let (outside, part) = cut(axis, rest)
            if outside.count >= 3 { emit(outside) }
            guard part.count >= 3 else { return }
            rest = part
        }
        // The square corner supplies two sets of eight equal-angle sectors.
        for j in 1..<16 {
            let s = Float(j) / 8
            let axis = Vec(-min(1, s), min(1, 2 - s))
            let (wedge, part) = cut(axis, rest)
            if wedge.count >= 3 { emit(wedge) }
            guard part.count >= 3 else { return }
            rest = part
        }
        emit(rest)
    }

    private func project(_ v: Vertex, wall: Bool) -> Vertex {
        var out = v
        let p = Vec(v.p.x, v.p.z)
        let q = arc.local(p)
        if min(q.x, q.y) <= 0 { return out }
        let position = arc.bend(p)
        if wall && abs(v.n.y) < 0.001 {
            // Advance the horizontal UV by the distance along the arc.
            let axis = Vec(v.n.z, -v.n.x)
            out.uv.x += simd_dot(arc.sign, axis) * min(q.x, q.y) * (wallScale - 1)
        }
        out.p = [position.x, v.p.y, position.y]
        let normal = Vec(v.n.x, v.n.z) * arc.sign
        let radial = simd_normalize(arc.local(position))
        let xFace = abs(q.x - q.y) < 0.0001 ? abs(normal.x) > abs(normal.y) : q.x > q.y
        let outward = arc.roadCenter.map { simd_normalize($0 - arc.local(position)) } ?? radial
        let h = xFace ? normal.x + q.y / q.x * normal.y : normal.y + q.x / q.y * normal.x
        let along = (xFace ? normal.y : -normal.x) * (4 / Float.pi)
        let n = (h * outward + along * Vec(-radial.y, radial.x)) * arc.sign
        out.n = simd_normalize([n.x, v.n.y, n.y])
        return out
    }

    func apply(to parent: SCNNode, distant: SCNNode? = nil) {
        for node in parent.childNodes(passingTest: { node, _ in node.geometry != nil }) {
            // Fixtures are placed in the straight part of the final floor plan.
            if node.name == "Facade:rooms" || node.name == "Interior doors"
                || node.name?.hasPrefix("Fixture:") == true { continue }
            guard let mesh = node.geometry else { continue }
            let other =
                node.name == "Facade:openings"
                ? distant?.childNode(withName: "Facade:openings", recursively: false) : nil
            let transform = node.simdConvertTransform(matrix_identity_float4x4, to: parent)
            let inverse = transform.inverse
            guard let positions = mesh.sources(for: .vertex).first,
                let normals = mesh.sources(for: .normal).first
            else { continue }
            let tex = mesh.sources(for: .texcoord).first
            let colors = mesh.sources(for: .color).first
            func value(_ s: SCNGeometrySource, _ index: Int, _ c: Int) -> Float {
                let offset = s.dataOffset + index * s.dataStride + c * s.bytesPerComponent
                return s.data.withUnsafeBytes { bytes in
                    if s.bytesPerComponent == 1 { return Float(bytes[offset]) / 255 }
                    if s.bytesPerComponent == 2 {
                        return Float(
                            Float16(bitPattern: bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self)))
                    }
                    if s.bytesPerComponent == 8 {
                        return Float(bytes.loadUnaligned(fromByteOffset: offset, as: Double.self))
                    }
                    return bytes.loadUnaligned(fromByteOffset: offset, as: Float.self)
                }
            }
            func xyz(_ v: SIMD4<Float>) -> V { [v.x, v.y, v.z] }
            func vec3(_ s: SCNGeometrySource, _ i: Int) -> V {
                [value(s, i, 0), value(s, i, 1), value(s, i, 2)]
            }
            let input = (0..<positions.vectorCount).map { i in
                Vertex(
                    p: xyz(transform * SIMD4(vec3(positions, i), 1)),
                    n: xyz(transform * SIMD4(vec3(normals, i), 0)),
                    uv: tex.map { Vec(value($0, i, 0), value($0, i, 1)) } ?? .zero,
                    color: colors.map { SIMD4(vec3($0, i), 1) } ?? SIMD4(repeating: 1))
            }
            if input.allSatisfy({ arc.local([$0.p.x, $0.p.z]).x <= 0 })
                || input.allSatisfy({ arc.local([$0.p.x, $0.p.z]).y <= 0 })
            {
                continue
            }
            var points = [SCNVector3]()
            var ns = [SCNVector3]()
            var uv = [CGPoint]()
            var light = [SIMD4<Float>]()
            var parts = [SCNGeometryElement]()
            let extras = other?.geometry.map { Array($0.elements.dropFirst()) } ?? []
            for part in mesh.elements + extras {
                guard part.primitiveType == .triangles else { continue }
                var indices = [UInt32]()
                part.data.withUnsafeBytes { bytes in
                    func index(_ i: Int) -> Int {
                        switch part.bytesPerIndex {
                        case 1: return Int(bytes[i])
                        case 2: return Int(bytes.loadUnaligned(fromByteOffset: 2 * i, as: UInt16.self))
                        default: return Int(bytes.loadUnaligned(fromByteOffset: 4 * i, as: UInt32.self))
                        }
                    }
                    for j in 0..<part.primitiveCount {
                        split([input[index(j * 3)], input[index(j * 3 + 1)], input[index(j * 3 + 2)]]) {
                            polygon in
                            let base = UInt32(points.count)
                            for source in polygon {
                                let v = project(source, wall: node.name == "Facade:openings")
                                points.append(SCNVector3(xyz(inverse * SIMD4(v.p, 1))))
                                ns.append(SCNVector3(xyz(inverse * SIMD4(v.n, 0))))
                                uv.append(CGPoint(x: CGFloat(v.uv.x), y: CGFloat(v.uv.y)))
                                light.append(v.color)
                            }
                            for i in 2..<polygon.count {
                                indices += [base, base + UInt32(i - 1), base + UInt32(i)]
                            }
                        }
                    }
                }
                parts.append(SCNGeometryElement(indices: indices, primitiveType: .triangles))
            }
            guard !points.isEmpty else { continue }
            var output: [SCNGeometrySource] = [
                .init(vertices: points), .init(normals: ns), .init(textureCoordinates: uv),
            ]
            if colors != nil {
                let data = light.withUnsafeBufferPointer { Data(buffer: $0) }
                output.append(
                    .init(
                        data: data, semantic: .color, vectorCount: light.count, usesFloatComponents: true,
                        componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16))
            }
            let result = SCNGeometry(sources: output, elements: Array(parts.prefix(mesh.elements.count)))
            if let other {
                let far = SCNGeometry(sources: output, elements: [parts[0]] + parts.suffix(extras.count))
                far.materials = mesh.materials
                other.geometry = far
            }
            result.materials = mesh.materials
            node.geometry = result
        }
    }
}
