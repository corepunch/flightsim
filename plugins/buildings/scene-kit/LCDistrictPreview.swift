import SceneKit
import simd

extension LCBuildingGenerator {
    /// One surveyed building, built the way a street is built. The presented
    /// face is the wall the inspector is editing. The row demo paints a
    /// catalogue photo per floor and never reaches this path.
    @objc(nodeForDistrictWidth:floors:height:style:use:seed:side:caption:)
    static func nodeForDistrict(width: Float, floors: Int, height: Float,
                                style: String, use: String, seed: UInt32,
                                side: Bool,
                                caption: AutoreleasingUnsafeMutablePointer<NSString?>?) -> SCNNode? {
        guard let plan = LCDistrictPlan.make(width:width,floors:floors,height:height,
                                             style:style,use:use,seed:seed,side:side) else { return nil }
        let wall = plan.walls[0]
        let face = PhotoElevation(plan,run:wall.runs[0],floors:1..<plan.floors)
        let notes = face.tiles.map { tile in
            String(format:"%@ %.1f×%.1fm",tile.source.record.name,tile.area.width,tile.area.height)
        }
        caption?.pointee = notes.joined(separator:"  ·  ") as NSString
        let node = SCNNode()
        node.name = "district"
        generate([plan],detail:.close).install(in:node,materials:LCDistrictPlan.materials())
        return node
    }
}

/// A closed block in the city plan format. Dimensions are arguments, so the
/// preview is the same generator the street uses.
private enum LCDistrictPlan {
    private static let styles = ["tenement","stucco","office","factory","weathered","modern","villa","historic"]
    private static let uses = ["enclosed":0,"retail":1,"hotel":6,"apartments":8]
    /// Flat-roof finishes in the same order as `styles`. Tile, zinc, slate.
    private static let roofs: [UInt8] = [3,3,1,1,2,1,3,2]

    /// A face with no depth reads as a billboard. Keep the mass in the range
    /// a street block uses, and let a wide face stay a block.
    static func blockDepth(_ width: Float) -> Float {
        min(max((width*0.72*10).rounded()/10,11),22)
    }

    static func make(width: Float,floors: Int,height: Float,style: String,use: String,
                     seed: UInt32,side: Bool) -> RegionalBuilding? {
        guard width>2, (2...40).contains(floors), let styleIndex = styles.firstIndex(of:style),
              let kind = uses[use] else { return nil }
        let top = height>1 ? height : Float(floors)*3.45
        let depth = blockDepth(width)
        var data = Data()
        func floats(_ values: Float...) { values.withUnsafeBytes { data.append(contentsOf:$0) } }
        func bytes(_ values: UInt8...) { data.append(contentsOf:values) }
        func short(_ value: Int) {
            var packed = UInt16(value).littleEndian
            withUnsafeBytes(of:&packed) { data.append(contentsOf:$0) }
        }
        func wall(from a: SIMD2<Float>, to b: SIMD2<Float>, front: Bool) {
            floats(a.x,a.y,b.x,b.y,0,top)
            bytes(front ? 1 : 2,255,255,255,255)
            let span = simd_length(b-a)
            if front {
                floats(0,0,2.4)
                bytes(0,0)
                floats(0)
                short(1)
                floats(span*0.35,span*0.65,0.2)
                bytes(3,0,0,80)
            }
            let bays = max(1,min(Int(span)+1,Int((span/3.35).rounded())))
            floats(0,span)
            short(bays)
            // A return stores two clearance bytes per bay.
            data.append(Data(repeating:212,count:front ? bays : bays*2))
        }
        floats(-0.2,top,0)
        var packedSeed = seed.littleEndian
        withUnsafeBytes(of:&packedSeed) { data.append(contentsOf:$0) }
        // Bit 32 is a flat roof of the style's finish. The deck has no extra vertices.
        bytes(UInt8(styleIndex),UInt8(floors),0,UInt8(kind)|32)
        short(1)
        short(4)
        bytes(roofs[styleIndex])
        short(0)
        bytes(0)
        short(4)
        floats(0,0, width,0, width,depth, 0,depth)
        let front = SIMD2<Float>(0,0), frontEnd = SIMD2<Float>(width,0)
        let back = SIMD2<Float>(width,depth), backEnd = SIMD2<Float>(0,depth)
        wall(from:front,to:frontEnd,front:!side)
        wall(from:frontEnd,to:back,front:false)
        wall(from:back,to:backEnd,front:false)
        wall(from:backEnd,to:front,front:false)
        var reader = MeshReader(data:data)
        return try? RegionalBuilding(&reader)
    }

    static func materials() -> [SCNMaterial] {
        var slots = (0..<CityMesh.materialCount).map { _ -> SCNMaterial in
            let material = SCNMaterial()
            material.lightingModel = .lambert
            material.locksAmbientWithDiffuse = true
            material.diffuse.contents = NSColor(calibratedWhite:0.42,alpha:1)
            return material
        }
        for source in PhotoElevation.catalog {
            slots[source.slot] = LCTexture(record:source.record).material
        }
        // Green and blue on the reflective sheet are reveal measurements for
        // the city shader. A plain lit material shows them as cyan. Keep a
        // dark sheet in this slot so it stays behind the later facade
        // photographs and covers an unbound shop backing.
        if slots.count > 45 {
            let glass = slots[45]
            glass.shaderModifiers = [.surface: "_surface.diffuse = vec4(0.15, 0.18, 0.21, 1.0);"]
        }
        // The roof deck stores its finish in the vertex color, with a clear
        // alpha. A plain material would paint that deck the fallback gray.
        if slots.count > 4 {
            let roof = slots[4]
            let gravel = LCBuildingResources.directory.deletingLastPathComponent()
                .appendingPathComponent("facades/roof_gravel.jpg")
            roof.diffuse.contents = gravel
            roof.diffuse.wrapS = .repeat
            roof.diffuse.wrapT = .repeat
            roof.diffuse.mipFilter = .linear
            roof.diffuse.maxAnisotropy = 4
            roof.diffuse.contentsTransform = SCNMatrix4MakeScale(0.2,0.2,1)
            roof.shaderModifiers = [
                .geometry: """
                #pragma varyings
                float4 roofFinish;
                #pragma body
                out.roofFinish = _geometry.color;
                """,
                .surface: """
                #pragma body
                if (in.roofFinish.a < 0.5) {
                    _surface.diffuse.rgb = mix(_surface.diffuse.rgb, in.roofFinish.rgb, 0.62);
                }
                """
            ]
        }
        return slots
    }
}
