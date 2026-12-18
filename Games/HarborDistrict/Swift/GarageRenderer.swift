import SceneKit

/// Local +Z faces the street. The same clear span and soffit bound the
/// rolling curtain, the cut in the building and the vehicle barriers.
final class GarageRenderer {
    let root = SCNNode()
    private let shutter = SCNNode()
    private typealias V = SIMD3<Float>

    init(_ gate: GarageGate) {
        let bay = gate.bay
        let w = bay.width, r = w/2, d = bay.depth, h = bay.lintel-gate.floor
        let isPublic = bay.parking == .public
        root.simdPosition = [bay.center.x,gate.floor,bay.center.y]
        root.simdEulerAngles.y = atan2(-bay.inward.x,-bay.inward.y)
        let stone = ArchitecturePhotos.plaster.copy() as! SCNMaterial
        stone.multiply.contents = paint(isPublic ? 0xFFF7E9 : 0xDFCDB7)
        let base = ArchitecturePhotos.cast.copy() as! SCNMaterial
        base.multiply.contents = paint(0x776F65)
        let dark = material(0x171C22), trim = material(0x494D50)
        let enamel = material(isPublic ? 0xFFBD37 : 0xE2D6BA)
        let light = material(0xFFF3CF,flat:true)
        var mesh = CityScenery.PanelMesh(maxStep:1.5) { p,_ in
            let inside = clamp(-p.z/4,0,1)
            let edge = clamp(min(p.y,h-p.y)*2,0,1)
            return p.z > 0 ? 1 : (0.68+0.32*edge)*(0.82-0.42*inside)
        }
        func block(_ center: V,_ size: V,_ finish: SCNMaterial) {
            mesh.box(center:center,size:size,surfaces:Array(repeating:finish,count:6))
        }
        // The cooked pavement continues under the door to the back wall.
        block([0,h/2,-d-0.09],[w,h,0.18],base)
        block([0,h+0.11,-d/2],[w,0.22,d],base)
        block([0,0.95,-d+0.01],[w,0.23,0.02],enamel)
        for z in stride(from:Float(-1.6),to:-d,by:-3.6) {
            block([0,h-0.065,z],[1.72,0.13,0.29],trim)
            block([0,h-0.14,z],[1.6,0.03,0.21],light)
        }
        for sign: Float in [-1,1] {
            block([sign*(r+0.09),h/2,-d/2],[0.18,h,d],base)
            block([sign*(r-0.01),0.95,-d/2],[0.02,0.23,d],enamel)
            block([sign*(r+0.14),h/2,0.12],[0.28,h,0.58],stone)
            block([sign*(r+0.14),0.43,0.13],[0.29,0.88,0.60],base)
            block([sign*(r-0.035),h/2,0.05],[0.07,h,0.16],trim)
            let post = SCNCylinder(radius:0.078,height:1.05)
            post.radialSegmentCount = 10
            post.firstMaterial = enamel
            let node = SCNNode(geometry:post)
            node.simdPosition = [sign*(r+0.08),0.525,0.52]
            root.addChildNode(node)
        }

        // Recessed ventilation grilles and a stone band over each opening.
        let grille = h-0.94
        block([0,h+0.32,0.05],[w+0.56,0.64,0.62],stone)
        block([0,h+0.64+grille/2,0.03],[w+0.56,grille,0.21],dark)
        for sign: Float in [-1,1] {
            block([sign*(r+0.14),h+0.64+grille/2,0.19],[0.28,grille,0.72],stone)
        }
        for i in 0..<18 {
            let x = w*((Float(i)+0.5)/18-0.5)
            block([x,h+0.64+grille/2,0.23],[0.077,grille,0.17],isPublic ? trim : stone)
        }
        block([0,h+0.82+grille,0.14],[w+0.56,0.36,0.84],stone)
        let label = bay.exit ? "EXIT" : isPublic ? "PUBLIC PARKING" : "PRIVATE PARKING ONLY"
        let badge = isPublic && !bay.exit
        block([0,h+0.31,0.402],[bay.exit ? 1.1 : 3.04,0.49,0.1],dark)
        if badge {
            block([-1.26,h+0.31,0.46],[0.4,0.4,0.025],material(0x1759B7))
            CityScenery.lettering(root,"P",center:[-1.26,h+0.31,0.48],width:0.3,height:0.29,color:0xFFFFFF)
        }
        CityScenery.lettering(root,label,center:[badge ? 0.22 : 0,h+0.31,0.47],
                              width:badge ? 2.22 : 2.82,height:0.23,color:0xFFFFFF)
        root.addChildNode(mesh.node())

        let slats = material(isPublic ? 0xA7A9A7 : 0x958C82)
        slats.isDoubleSided = true
        let lip = material(0xBBB7AE)
        var curtain = CityScenery.PanelMesh(maxStep:0.65) { p,_ in
            0.6+0.4*clamp(min(p.y,h-p.y,r-abs(p.x))*2,0,1)
        }
        curtain.panel(origin:[-r,0,0],across:[w,0,0],up:[0,h,0],material:slats)
        for y in stride(from:Float(0),to:h,by:0.15) {
            curtain.panel(origin:[-r,y+0.012,0.005],across:[w,0,0],up:[0,0.012,0],material:lip)
            curtain.panel(origin:[-r,y,0.006],across:[w,0,0],up:[0,y==0 ? 0.07 : 0.012,0],material:trim)
        }
        shutter.addChildNode(curtain.node())
        root.addChildNode(shutter)
    }

    func update(_ gate: GarageGate, eye: SIMD3<Float>) {
        root.isHidden = simd_distance_squared(eye,root.simdPosition)>220*220
        shutter.isHidden = gate.lift == 1
        shutter.simdPosition.y = gate.clearance
    }
}
