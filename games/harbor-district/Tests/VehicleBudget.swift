import SceneKit

/// Count geometry submitted by a mounted car, including every wheel instance.
/// Sections count SceneKit elements before renderer passes and batching.
struct VehicleBudget: Codable {
    let body, trim, wheels, sections, moving: Int
    var base: Int { body - trim }
    var total: Int { body + wheels }
    static let nearTarget = 1000, farTarget = 800
    static let sectionLimit = 16

    init(_ root: SCNNode, trim: Int = 0) {
        var equipment = trim
        var shell = 0, tires = 0, batches = 0, hinged = 0
        func visit(_ node: SCNNode) {
            guard !node.isHidden else { return }
            if let geometry = node.geometry {
                for element in geometry.elements {
                    if geometry.name == "Vehicle:wheel" { tires += element.primitiveCount }
                    else {
                        shell += element.primitiveCount
                        if node.name == "Vehicle:beacon" { equipment += element.primitiveCount }
                        if node.simdOrientation.angle > 0.001 { hinged += element.primitiveCount }
                    }
                    batches += 1
                }
            }
            node.childNodes.forEach(visit)
        }
        visit(root)
        self.trim = equipment
        (body,wheels,sections,moving) = (shell,tires,batches,hinged)
    }
}
