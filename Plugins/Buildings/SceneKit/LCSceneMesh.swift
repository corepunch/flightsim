import SceneKit
import simd

extension CityMesh {
    static func sources(_ stream: Data) -> [SCNGeometrySource] {
        func source(_ semantic: SCNGeometrySource.Semantic,_ offset: Int,_ n: Int) -> SCNGeometrySource {
            SCNGeometrySource(data:stream,semantic:semantic,vectorCount:stream.count/stride,
                usesFloatComponents:true,componentsPerVector:n,bytesPerComponent:4,dataOffset:offset,dataStride:stride)
        }
        return [source(.vertex,0,3),source(.normal,12,3),source(.texcoord,24,2)]
    }

    static func element(_ indices: Data) -> SCNGeometryElement {
        SCNGeometryElement(data:indices,primitiveType:.triangles,primitiveCount:indices.count/12,bytesPerIndex:4)
    }

    func node(_ palette: [SCNMaterial]) -> SCNNode {
        let ambient = SCNGeometrySource(data:colors,semantic:.color,vectorCount:colors.count/16,
            usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,dataOffset:0,dataStride:16)
        let geometry = SCNGeometry(sources:Self.sources(vertices)+[ambient],elements:groups.map { Self.element($0.indices) })
        geometry.materials = groups.map { palette[$0.slot] }
        return SCNNode(geometry:geometry)
    }
}

extension LCBuildingGenerator.Output {
    /// Keep the balcony batch independent of each application's wall palette.
    private static let balconyMaterials = BalconyFinish.allCases.map { finish -> SCNMaterial in
        let file = finish == .concrete ? "concrete_floor_02.jpg" : "metal_plate_02.jpg"
        let url = LCBuildingResources.architecture(containing:file).appendingPathComponent(file)
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.locksAmbientWithDiffuse = true
        material.diffuse.contents = url
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .repeat
        material.diffuse.mipFilter = .linear
        material.diffuse.maxAnisotropy = 4
        if finish == .concrete { material.diffuse.contentsTransform = SCNMatrix4MakeScale(0.5,0.5,1) }
        return material
    }

    func install(in root: SCNNode,materials: [SCNMaterial]) {
        func add(_ name: String,_ node: SCNNode?) {
            guard let node else { return }
            node.name = name
            root.addChildNode(node)
        }
        add("shell",shell?.node(materials))
        add("features",upper?.node(materials))
        add("street",street?.node(materials))
        add("balconies",balconies?.node(Self.balconyMaterials))
    }
}
