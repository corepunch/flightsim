import SceneKit
import simd

extension LCBuildingGenerator {
    /// One surveyed wall, built the way a street is built. The row demo paints
    /// a catalogue photo per floor and never reaches this path.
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

/// A single exposed wall in the city plan format. Dimensions are arguments,
/// so the preview is the same generator the street uses.
private enum LCDistrictPlan {
    private static let styles = ["tenement","stucco","office","factory","weathered","modern","villa","historic"]
    private static let uses = ["enclosed":0,"retail":1,"hotel":6,"apartments":8]

    static func make(width: Float,floors: Int,height: Float,style: String,use: String,
                     seed: UInt32,side: Bool) -> RegionalBuilding? {
        guard width>2, (2...40).contains(floors), let styleIndex = styles.firstIndex(of:style),
              let kind = uses[use] else { return nil }
        let top = height>1 ? height : Float(floors)*3.45
        var data = Data()
        func floats(_ values: Float...) { values.withUnsafeBytes { data.append(contentsOf:$0) } }
        func bytes(_ values: UInt8...) { data.append(contentsOf:values) }
        func short(_ value: Int) {
            var packed = UInt16(value).littleEndian
            withUnsafeBytes(of:&packed) { data.append(contentsOf:$0) }
        }
        floats(-0.2,top,0)
        var packedSeed = seed.littleEndian
        withUnsafeBytes(of:&packedSeed) { data.append(contentsOf:$0) }
        bytes(UInt8(styleIndex),UInt8(floors),0,UInt8(kind))
        short(1)
        short(1)
        short(4)
        floats(0,0, width,0, width,8, 0,8)
        floats(0,0, width,0, 0,top)
        bytes(side ? 2 : 1,255,255,255,255)
        if !side {
            floats(0,0,2.4)
            bytes(0,0)
            floats(0)
            short(1)
            floats(width*0.35,width*0.65,0.2)
            bytes(3,0,0,80)
        }
        let bays = max(1,min(Int(width)+1,Int((width/3.35).rounded())))
        floats(0,width)
        short(bays)
        data.append(Data(repeating:212,count:side ? bays*2 : bays))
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
        return slots
    }
}
