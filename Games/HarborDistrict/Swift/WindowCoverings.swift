import SceneKit
import simd

/// One decision per room. Even with blinds drawn, both windows of a
/// corner must leave enough clear glass to see through to the next street.
struct WindowTreatment: Equatable {
    enum Style: Int { case curtains, blinds, obscure }
    let style: Style
    let coverage: Float
    let tint: Int

    init(_ room: BuildingPlan.Room, seed: Int, kind: LotKind) {
        let bay = room.front
        let corner = room.sideWindow != nil
        let home = kind == .terrace || kind == .apartment
        style = home ? .curtains : kind == .warehouse && !corner ? .obscure : .blinds
        let key = (room.index * 4 + bay.side) * 17
        // Stable integer mixing independent of traversal order and Swift's hash seed.
        var bits = UInt32(truncatingIfNeeded: seed &* 0x9e37_79b9 &+ key)
        bits = (bits ^ (bits >> 16)) &* 0x7feb_352d
        bits = (bits ^ (bits >> 15)) &* 0x846c_a68b
        bits ^= bits >> 16
        tint = Int((bits >> 12) % 4)
        let roll = Int(bits % 100)
        let low = bay.sill < 5
        let wide = bay.half >= 1.15
        let privacy = home ? 62 : kind == .warehouse ? 68 : 54
        let closed = privacy - (low ? 18 : 0) - (wide ? 14 : 0)
        if room.display || (wide && bay.sill < 3.4) {
            coverage = 0
        } else if corner {
            let raised = 0.22 + Float((bits >> 20) % 39) * 0.01
            coverage = !low && roll < 68 ? raised : 0
        } else if roll < closed {
            coverage = 1
        } else if style != .obscure && roll < closed + 22 {
            coverage = 0.30 + Float((bits >> 20) % 33) * 0.01
        } else {
            coverage = 0
        }
    }
}

/// One opaque batch behind the glazing. A closed panel replaces all five
/// room surfaces. An open pair of drapes or a raised blind leaves a sightline.
struct WindowCoverings {
    private var vertices = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint]()
    private var faces = [UInt32](), colors = [Float]()
    private static let material: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.isDoubleSided = true
        let photo = SCNMaterialProperty(contents: ArchitecturePhotos.glazing.diffuse.contents!)
        photo.mipFilter = .linear
        m.setValue(photo, forKey: "windowPhoto")
        m.shaderModifiers = [
            .surface: """
            #pragma arguments
            texture2d<float> windowPhoto;
            #pragma body
            constexpr sampler photo(filter::linear, mip_filter::linear);
            float2 code = _surface.diffuseTexcoord;
            int panel = int(floor(code.x));
            bool parted = panel >= 4;
            int style = panel % 4;
            int tint = clamp(int(floor(code.y)),0,3);
            float2 p = saturate((fract(code)-0.125)/0.75);
            // Isolate the fabric, horizontal slats and translucent glass below
            // the photographed crossbars in the CC0 pane atlas.
            float x = style == 0 ? 135.0 : style == 1 ? 518.0 : 263.0;
            float2 at = (float2(x,34.0) + p*float2(112.0,56.0))/float2(640.0,256.0);
            float3 surfaceColor = windowPhoto.sample(photo, at).rgb;
            constexpr float3 tones[4] = { float3(0.82,0.70,0.56),float3(0.40,0.48,0.51),
                float3(0.60,0.50,0.46),float3(0.97,0.95,0.87) };
            float3 tone = tones[tint];
            float shade = 0.58+0.42*smoothstep(0.0,0.20,p.y);
            if(style==0){
                // Soft self-shadow in the pleats fades as folds become subpixel.
                float count = parted ? 4.5 : 10.5 + float(tint);
                float fold = p.x*count + 0.14*sin(p.x*17.0+p.y) + 0.06*sin(p.x*37.0-p.y);
                float ripple = sin(fold*6.283185);
                float detail = 1.0-smoothstep(0.15,0.55,fwidth(fold));
                shade *= 0.69+detail*(0.18*ripple-0.055*cos(fold*12.56637));
                float seam = parted ? min(p.x,1.0-p.x) : abs(p.x-0.5);
                shade *= 0.64+0.36*smoothstep(0.0,parted ? 0.05 : 0.018,seam);
            } else {
                tone = mix(tone,float3(0.46,0.52,0.59),0.60);
            }
            _surface.diffuse.rgb *= surfaceColor*tone*shade;
            """
        ]
        return m
    }()

    mutating func add(_ bay: WindowBay, _ treatment: WindowTreatment) {
        let fraction = treatment.coverage
        let panelCode = Float(treatment.style.rawValue + (fraction < 1 ? 4 : 0))
        let width = 2 * bay.half
        let left = bay.center - bay.half
        let right = bay.center + bay.half
        // Overlap the jamb so grazing views cannot see around a closed panel.
        let pad: Float = 0.08
        func panel(_ l: Float, _ r: Float, _ bottom: Float, _ height: Float) {
            let base = UInt32(vertices.count)
            for (x, y, u, v): (Float, Float, Float, Float) in [
                (l, bottom, 0, height), (r, bottom, 1, height), (r, bay.head + pad, 1, 0),
                (l, bay.head + pad, 0, 0),
            ] {
                vertices.append(SCNVector3(bay.point(x, y, 0.012)))
                normals.append(SCNVector3(bay.normal))
                let s = simd_clamp((x - left) / width, 0, 1)
                colors.append(bay.exposure.x + s * (bay.exposure.y - bay.exposure.x))
                uv.append(
                    CGPoint(
                        x: CGFloat(panelCode + 0.125 + u * 0.75),
                        y: CGFloat(Float(treatment.tint) + 0.125 + v * 0.75)))
            }
            faces += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        if treatment.style == .curtains && fraction < 1 {
            panel(left - pad, left + bay.half * fraction, bay.sill - pad, 1)
            panel(right - bay.half * fraction, right + pad, bay.sill - pad, 1)
        } else {
            let bottom = fraction == 1 ? bay.sill - pad : bay.head - (bay.head - bay.sill) * fraction
            panel(left - pad, right + pad, bottom, fraction)
        }
    }

    func mount(_ group: SCNNode) {
        guard !faces.isEmpty else { return }
        let g = SCNGeometry(
            sources: [
                .init(vertices: vertices), .init(normals: normals),
                .init(textureCoordinates: uv), HarborVertexAO.source(colors),
            ],
            elements: [SCNGeometryElement(indices: faces, primitiveType: .triangles)])
        g.firstMaterial = Self.material
        let node = SCNNode(geometry: g)
        node.castsShadow = false
        node.name = "Facade:coverings"
        group.addChildNode(node)
    }
}
