import SceneKit

/// Count geometry submitted by a mounted car, including every wheel instance.
/// Sections count SceneKit elements before renderer passes and batching.
struct VehicleBudget: Codable {
    let body, wheels, sections: Int
    var total: Int { body + wheels }
    static let nearLimit = 3000, farLimit = 1500
    static let sectionLimit = 15

    init(_ root: SCNNode) {
        var shell = 0, tires = 0, batches = 0
        func visit(_ node: SCNNode) {
            guard !node.isHidden else { return }
            if let geometry = node.geometry {
                for element in geometry.elements {
                    if geometry.name == "Vehicle:wheel" { tires += element.primitiveCount }
                    else { shell += element.primitiveCount }
                    batches += 1
                }
            }
            node.childNodes.forEach(visit)
        }
        visit(root)
        (body,wheels,sections) = (shell,tires,batches)
    }
}
