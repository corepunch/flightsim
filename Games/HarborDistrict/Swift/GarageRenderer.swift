import SceneKit

/// Local +Z faces the street. Only the ground-floor opening belongs to
/// the garage. The building keeps its own cladding and upper floors.
final class GarageRenderer {
    let root = SCNNode()
    private let shutter: SCNNode
    private var lastLift: Float = 0
    private typealias V = SIMD3<Float>

    init(_ gate: GarageGate) {
        let bay = gate.bay
        let w = bay.width, r = w/2, d = bay.depth, h = bay.lintel-gate.floor
        root.simdPosition = [bay.center.x,gate.floor,bay.center.y]
        root.simdEulerAngles.y = atan2(-bay.inward.x,-bay.inward.y)
        let concrete = ArchitecturePhotos.cast.copy() as! SCNMaterial
        concrete.multiply.contents = paint(0xB6B4AE)
        let trim = material(0x454949), light = material(0xFFF3CF,flat:true)
        var blocks = [(V,V,SCNMaterial)]()
        func block(_ center: V,_ size: V,_ finish: SCNMaterial) {
            blocks.append((center,size,finish))
        }
        // Open parking decks expose the outside of the bay through adjacent
        // spans. Thicken each rectangular return away from the clear opening.
        // Garage local Z faces the street and the map supplies the floor.
        let cut = FacadeCut(rect:.init(l:-r,r:r,b:0,t:h),depth:d)
        cut.reveals { face in
            guard face.edge != .sill else { return }
            let thickness: Float = face.edge == .head ? 0.22 : 0.18
            let diagonal = face.across+face.up-face.normal*thickness
            block((face.origin+diagonal/2)*V(1,1,-1),simd_abs(diagonal),concrete)
        }
        block([0,h/2,-d-0.09],[w,h,0.18],concrete)
        for z in stride(from:Float(-1.6),to:-d,by:-3.6) {
            block([0,h-0.065,z],[1.72,0.13,0.29],trim)
            block([0,h-0.14,z],[1.6,0.03,0.21],light)
        }
        for sign: Float in [-1,1] {
            block([sign*(r+0.09),h/2,0.06],[0.18,h,0.36],concrete)
            block([sign*(r-0.035),h/2,0.025],[0.07,h,0.15],trim)
        }
        let enamel = material(0x246AA5), lipPaint = material(0xDFD8C6)
        block([0,h+0.11,0.36],[w+0.36,0.22,0.72],enamel)
        block([0,h+0.24,0.37],[w+0.38,0.04,0.74],lipPaint)
        block([0,h-0.075,0.045],[w,0.15,0.18],trim)
        // The symbol indicates vehicle access without claiming public use.
        if let exit = bay.exit {
            let paint = material(exit ? 0xA63120 : 0x23614D)
            block([0,h-0.069,0.15],[0.38,0.078,0.035],paint)
        }
        // Mount the sign on the jamb, clear of the rolling door. The
        // paired exit keeps its direction marker and no second sign.
        let parking = bay.exit != true
        let x = r+0.09, y = h-0.49
        if parking {
            block([x,y,0.70],[0.16,0.90,0.92],enamel)
            block([x,y+0.46,0.70],[0.18,0.035,0.95],lipPaint)
            block([x,y-0.46,0.70],[0.18,0.035,0.95],lipPaint)
        }
        var solids = blocks.map { center,size,_ in HarborAOBox(low:center-size/2,high:center+size/2) }
        solids.append(HarborAOBox(low:[-r-1,-1,-d],high:[r+1,0,1]))
        func shade(_ p: V,_ n: V) -> Float {
            let contact = HarborContactVisibility(p,n,solids,Int32(solids.count))
            return contact*(1-0.57*clamp(-p.z/5,0,1))
        }
        var mesh = CityScenery.PanelMesh(maxStep:0.72,shade:shade)
        for (center,size,finish) in blocks {
            mesh.box(center:center,size:size,surfaces:Array(repeating:finish,count:6))
        }
        if parking {
            for sign: Float in [-1,1] {
                mesh.panel(origin:[x+sign*0.09,y-0.43,0.70+sign*0.43],
                           across:[0,0,-sign*0.86],up:[0,0.86,0],material:CityMaterials.parkingLetter)
            }
        }
        root.addChildNode(mesh.node())

        let slats = material(0x929491), lip = material(0xB1B3B2)
        slats.isDoubleSided = true
        var curtain = CityScenery.PanelMesh(maxStep:0.52,shade:shade)
        curtain.panel(origin:[-r,0,0],across:[w,0,0],up:[0,h,0],material:slats)
        for y in stride(from:Float(0),to:h,by:0.15) {
            curtain.panel(origin:[-r,y+0.012,0.005],across:[w,0,0],up:[0,0.012,0],material:lip)
            curtain.panel(origin:[-r,y,0.006],across:[w,0,0],up:[0,y==0 ? 0.07 : 0.012,0],material:trim)
        }
        shutter = curtain.node()
        // Roll each slat into the head rail without compressing its pitch
        // or pushing a second door-sized panel through the upper façade.
        shutter.geometry?.shaderModifiers = [.geometry:"""
        #pragma arguments
        float gateLift;
        #pragma body
        _geometry.position.y = min(_geometry.position.y + gateLift, \(h));
        """]
        shutter.geometry?.setValue(NSNumber(value:0),forKey:"gateLift")
        root.addChildNode(shutter)
    }

    func update(_ gate: GarageGate, eye: SIMD3<Float>) {
        root.isHidden = simd_distance_squared(eye,root.simdPosition)>220*220
        guard !root.isHidden, lastLift != gate.lift else { return }
        lastLift = gate.lift
        shutter.isHidden = gate.lift == 1
        shutter.geometry?.setValue(NSNumber(value:gate.clearance),forKey:"gateLift")
    }
}
