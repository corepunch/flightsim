import SceneKit
import simd

/// Estimate the sky blocked by nearby floor pans at the receiving surface.
/// The receiver can be sloping, stepped or on a bridge above another road.
final class VehicleOcclusion {
    struct Pan {
        let center: SIMD3<Float>
        let extent: SIMD2<Float>

        init(bounds: (min: SCNVector3, max: SCNVector3)) {
            let low = SIMD3<Float>(bounds.min), high = SIMD3<Float>(bounds.max)
            // The rear apron kicks up above the flat underside.
            let midpoint = (low+high)*0.5
            center = SIMD3(midpoint.x,low.y,midpoint.z)
            extent = (high-low).xz*0.5
        }
    }

    private static let limit = 4
    private var receivers = [SCNMaterial]()
    private var previous = [simd_float4x4]()

    func bind(to palette: inout [SCNMaterial]) {
        // Keep per-scene uniforms off the shared source materials. Include
        // paint and repairs so lane markings take the same shade as asphalt.
        let ground = [0,1,2,3,9,10,CityMesh.pavers,CityMesh.cycleway,46,47,48,
                      CityMesh.groundConcrete,CityMesh.yellowPaint,CityMesh.warning,CityMesh.soil]
        for slot in ground + Array(CityMesh.brickWalk...CityMesh.verge) {
            let surface = palette[slot].copy() as! SCNMaterial
            var modifiers = surface.shaderModifiers ?? [:]
            precondition(modifiers[.fragment] == nil)
            modifiers[.fragment] = Self.occlusion
            surface.shaderModifiers = modifiers
            palette[slot] = surface
            receivers.append(surface)
        }
    }

    func update(poses: [(simd_float4x4,Pan)], eye: SIMD3<Float>) {
        let nearby = poses.compactMap { pose,pan -> (Float,simd_float4x4,Pan)? in
            let d = simd_distance(pose.columns.3, SIMD4(eye,1))
            return d < 42 ? (d,pose,pan) : nil
        }.sorted { $0.0 < $1.0 }
        // Fade before the next car takes a slot in dense traffic.
        let range = nearby.count > Self.limit ? nearby[Self.limit].0 : 42
        for i in 0..<Self.limit {
            var transform = simd_float4x4(diagonal:.zero)
            if i < nearby.count {
                let (distance,pose,pan) = nearby[i]
                transform = simd_inverse(pose)
                transform.columns.3 -= SIMD4(pan.center,0)
                // Pack the extent and fade into the unused last row of
                // the affine matrix. Each receiver needs one uniform per car.
                transform.columns.0.w = pan.extent.x
                transform.columns.2.w = pan.extent.y
                transform.columns.3.w = min(1,(range-distance)/max(0.1,min(range*0.15,6)))
            }
            if previous.count == i { previous.append(transform) }
            else if simd_equal(previous[i],transform) { continue }
            else { previous[i] = transform }
            let value = NSValue(scnMatrix4:SCNMatrix4(transform))
            for receiver in receivers { receiver.setValue(value,forKey:"floorPan\(i)") }
        }
    }

    // Integrate the projected widths of the pan along its two axes. The
    // opening angle shrinks as clearance increases and softens both edges.
    private static let occlusion = """
    #pragma arguments
    \((0..<limit).map { "float4x4 floorPan\($0);" }.joined(separator:"\n"))
    #pragma body
    float4 roadPoint = scn_frame.inverseViewTransform * float4(_surface.position,1.0);
    float visibility = 1.0;
    \((0..<limit).map { i in """
    if (floorPan\(i)[3].w > 0.0) {
        float4 local = floorPan\(i) * roadPoint;
        float gap = -local.y;
        float2 halfPan = float2(floorPan\(i)[0].w,floorPan\(i)[2].w);
        if (gap > 0.0 && gap < 1.3 && all(abs(local.xz) < halfPan+1.1)) {
            float4 edge = float4(halfPan-local.xz,halfPan+local.xz);
            float4 span = edge * rsqrt(edge*edge + max(0.004,gap*gap));
            float2 cover = 0.5 * (span.xy + span.zw);
            float blocked = cover.x * cover.y * (1.0-smoothstep(0.3,1.3,gap));
            visibility *= 1.0-floorPan\(i)[3].w*(1.0-pow(1.0-saturate(blocked),1.6));
        }
    }
    """ }.joined(separator:"\n"))
    _output.color.rgb *= max(0.025,visibility);
    """
}
