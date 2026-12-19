import Metal
import SceneKit
import simd

/// Apply moving floor-pan shade and static rail cover on street materials.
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

    private static let cellSize: Float = 8
    private static let side = 32
    private static let margin: Float = 1.1
    private static let clearance: Float = 1.3
    private let device = MTLCreateSystemDefaultDevice()
    private var receivers = [SCNMaterial]()
    private var previous = [SIMD4<Float>]()

    func bind(to palette: inout [SCNMaterial]) {
        // Keep per-scene uniforms off the shared source materials. Include
        // paint and repairs so lane markings take the same shade as asphalt.
        let ground = [0,1,2,3,9,10,CityMesh.pavers,CityMesh.cycleway,CityMesh.bikeLane,46,47,48,
                      CityMesh.groundConcrete,CityMesh.yellowPaint,CityMesh.warning,CityMesh.soil]
        for slot in ground + Array(CityMesh.paverWalk...CityMesh.verge) {
            let surface = palette[slot].copy() as! SCNMaterial
            var modifiers = surface.shaderModifiers ?? [:]
            precondition(modifiers[.fragment] == nil)
            modifiers[.fragment] = Self.occlusion()
            surface.shaderModifiers = modifiers
            palette[slot] = surface
            receivers.append(surface)
        }
    }

    func shadeRail(_ covers: [RailCameraClearance.Cover]) {
        guard let device, let shade = RailGroundLight(covers,device:device) else { return }
        let map = SCNMaterialProperty(contents:shade.texture)
        let fragment = Self.occlusion(rail:shade)
        for receiver in receivers {
            receiver.setValue(map,forKey:"railCover")
            receiver.shaderModifiers?[.fragment] = fragment
        }
    }

    // Each 8 m square lists only the floor pans that can shade it. Distant
    // squares can share a bucket because the shader checks exact pan bounds.
    // The first side² floats are list heads, four per vector. Zero ends a list.
    private static func grid(_ poses: [(simd_float4x4,Pan)]) -> [SIMD4<Float>] {
        var data = [SIMD4<Float>](repeating:.zero,count:side*side/4)
        data.reserveCapacity(data.count + poses.count*12)
        for (pose,pan) in poses {
            let center = pose * SIMD4(pan.center,1)
            let reach = pan.extent + margin
            let radius = abs(pose.columns.0)*reach.x + abs(pose.columns.2)*reach.y + abs(pose.columns.1)*clearance
            let low = SIMD4<Int32>(floor((center-radius)/cellSize))
            let high = SIMD4<Int32>(floor((center+radius)/cellSize))
            var local = simd_inverse(pose)
            local.columns.3 -= SIMD4(pan.center,0)
            // The affine transform's last row holds extents and the next link.
            local.columns.0.w = pan.extent.x
            local.columns.2.w = pan.extent.y
            for z in Int(low.z)...Int(high.z) {
                for x in Int(low.x)...Int(high.x) {
                    let bucket = (z & (side-1))*side + (x & (side-1))
                    local.columns.1.w = data[bucket/4][bucket%4]
                    data[bucket/4][bucket%4] = Float(data.count)
                    data.append(local.columns.0)
                    data.append(local.columns.1)
                    data.append(local.columns.2)
                    data.append(local.columns.3)
                }
            }
        }
        // Pad the final row for the texture upload.
        data.append(contentsOf:repeatElement(.zero,count:(-data.count) & (side-1)))
        return data
    }

    func update(poses: [(simd_float4x4,Pan)]) {
        let data = Self.grid(poses)
        guard data != previous else { return }
        // Share one immutable snapshot across road materials. SceneKit can
        // still be drawing the previous frame when traffic moves.
        let width = Self.side, height = data.count/width
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba32Float,width:width,height:height,mipmapped:false)
        descriptor.usage = .shaderRead
        guard let texture = device?.makeTexture(descriptor:descriptor) else { return }
        data.withUnsafeBytes { bytes in
            texture.replace(region:MTLRegionMake2D(0,0,width,height),mipmapLevel:0,
                            withBytes:bytes.baseAddress!,bytesPerRow:width*MemoryLayout<SIMD4<Float>>.stride)
        }
        let map = SCNMaterialProperty(contents:texture)
        for receiver in receivers { receiver.setValue(map,forKey:"floorPans") }
        previous = data
    }

    // Integrate the projected widths of the pan along its two axes. The
    // opening angle shrinks as clearance increases and softens both edges.
    private static func occlusion(rail: RailGroundLight? = nil) -> String {
        let shade = rail.map { field in
            """
            constexpr sampler coverSampler(filter::linear,address::clamp_to_edge);
            float2 coverUV = (roadPoint.xz-float2(\(field.origin.x),\(field.origin.y))) /
                             float2(\(field.size.x),\(field.size.y));
            visibility *= 1.0-0.60*railCover.sample(coverSampler,coverUV).r;
            """
        } ?? ""
        return """
        #pragma arguments
        texture2d<float> floorPans;
        \(rail == nil ? "" : "texture2d<float> railCover;")
        #pragma body
        float4 roadPoint = scn_frame.inverseViewTransform * float4(_surface.position,1.0);
        uint2 cell = uint2(int2(floor(roadPoint.xz / \(cellSize)))) & \(side-1)u;
        uint bucket = cell.y * \(side)u + cell.x;
        uint2 head = uint2((bucket/4) % \(side)u, (bucket/4) / \(side)u);
        uint link = uint(floorPans.read(head)[bucket%4]);
        float visibility = 1.0;
        while (link >= \(side*side/4)u) {
            uint2 at = uint2(link % \(side)u, link / \(side)u);
            float4x4 pan = float4x4(floorPans.read(at),floorPans.read(at+uint2(1,0)),
                                    floorPans.read(at+uint2(2,0)),floorPans.read(at+uint2(3,0)));
            link = uint(pan[1].w);
            float4 local = pan * roadPoint;
            float gap = -local.y;
            float2 halfPan = float2(pan[0].w,pan[2].w);
            if (gap > 0.0 && gap < \(clearance) && all(abs(local.xz) < halfPan+\(margin))) {
                float4 edge = float4(halfPan-local.xz,halfPan+local.xz);
                float4 span = edge * rsqrt(edge*edge + max(0.004,gap*gap));
                float2 cover = 0.5 * (span.xy + span.zw);
                float blocked = cover.x * cover.y * (1.0-smoothstep(0.3,\(clearance),gap));
                visibility *= pow(1.0-saturate(blocked),1.6);
            }
        }
        \(shade)
        _output.color.rgb *= max(0.025,visibility);
        """
    }
}
