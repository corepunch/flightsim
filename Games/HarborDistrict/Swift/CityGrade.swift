import Metal
import SceneKit

/// The city camera carries the grade into photo mode and offscreen street views.
enum CityGrade {
    // Five blends of the original frame with a tinted result, as in re3's
    // colourfilterIII. Each channel is independent, so solve for white once.
    static let gain: SIMD3<Float> = {
        let tint = SIMD3<Float>(0.60,0.82,0.72)
        let weight: Float = 0.43
        var white = SIMD3<Float>.one
        for _ in 0..<5 { white = (1-weight) + white*tint*weight }
        return white
    }()

    static func technique() -> SCNTechnique? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let technique = SCNTechnique(dictionary:[
            "sequence":["street","grade"],
            "targets":["street":["type":"color"]],
            "passes":[
                "street":["draw":"DRAW_SCENE",
                          "outputs":["color":"street","depth":"DEPTH"],
                          "colorStates":["clear":true,"clearColor":"sceneBackground"]],
                "grade":["draw":"DRAW_QUAD","metalVertexShader":"cityQuad","metalFragmentShader":"cityGrade",
                         "inputs":["frame":"street"],"outputs":["color":"COLOR"]]
            ]
        ])
        // The blend acts on display RGB. Fold gamma into the constant gain
        // for SceneKit's linear samples and give the deepest shade a green floor.
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        struct Vertex { float4 position [[attribute(0)]]; };
        vertex float4 cityQuad(Vertex v [[stage_in]]) {
            return float4(v.position.xy, 0, 1);
        }
        fragment half4 cityGrade(float4 position [[position]], texture2d<half> frame [[texture(0)]]) {
            half4 pixel = frame.read(uint2(position.xy));
            half3 gain = half3(pow(float3(\(gain.x), \(gain.y), \(gain.z)), 2.2));
            half3 shade = half3(0.002, 0.013, 0.006);
            half3 graded = pixel.rgb * gain + shade;
            return half4(mix(pixel.rgb, graded, 0.5h), pixel.a);
        }
        """
        do {
            technique?.library = try device.makeLibrary(source:source,options:nil)
            return technique
        } catch {
            NSLog("Harbor District: could not compile city grade: %@",String(describing:error))
            return nil
        }
    }
}
