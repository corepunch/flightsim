import Foundation
import SceneKit
import CoreGraphics
import simd

/// Placement and detail switching share the cooked Scener meshes across the district.
final class BlockPlantRenderer {
    let root = SCNNode()
    let palms = SCNNode()
    private struct Detail {
        let center: SIMD3<Float>
        let close, distant: SCNNode
        var near = true
    }
    private var detail: [Detail] = []

    /// Authored cells own their entire planting schedule (including an
    /// explicitly empty one). Elsewhere retain both the avenue pairs and
    /// staggered side-street pockets. Keep trunks off the sidewalk patrol.
    static func sites(district: HarborDistrictDefinition, roads: [Float], roadWidth: Float) -> [HarborPlanting] {
        var result = [HarborPlanting]()
        let half = roadWidth/2
        for x in roads.indices.dropLast() {
            for z in roads.indices.dropLast() {
                if let block = district.block(column:x,row:z) {
                    result += block.plantings
                    continue
                }
                let left = roads[x]+half, right = roads[x+1]-half
                let north = roads[z]+half, south = roads[z+1]-half
                let mid = (north+south)/2
                // Keep the 53 cm soil wells just inside the lip, clear of
                // storefront awnings and on the curb side of the walking line.
                let inset = HarborPavement.width + 0.55
                let seed = UInt64(10000 + x*1024 + z*8)
                // Group low planting at the outside curb, clear of the bench
                // and phone bays along the central avenue.
                let side = x < 2 ? left+inset : right-inset
                if (x+z)%3 == 1 || x == 0 || x == 3 {
                    result.append(.init(kind:.tree,x:side,z:mid-5,seed:seed))
                    for j in 0..<3 {
                        result.append(.init(kind:.bush,x:side,z:mid+5+Float(j)*1.12,seed:seed+4+UInt64(j)))
                    }
                }
                if x == 1 || x == 2 {
                    let avenue = x == 1 ? right-inset : left+inset
                    let end = HarborPavement.radius + 5.25
                    result.append(.init(kind:.tree,x:avenue,z:north+end,seed:seed+2))
                    result.append(.init(kind:.tree,x:avenue,z:south-end,seed:seed+3))
                }
            }
        }
        return result
    }

    init(district: HarborDistrictDefinition, roads: [Float], roadWidth: Float) {
        root.name = "Plantings"
        let folder = "Games/HarborDistrict/Data/Foliage/"
        let barkImage = ArchitecturePhotos.require(folder+"street-bark.jpg")
        let leavesImage = ArchitecturePhotos.require(folder+"street-foliage.png")
        let soilImage = ArchitecturePhotos.require(folder+"street-tree-soil.jpg")
        let bark = Self.material(barkImage)
        bark.diffuse.wrapT = .repeat
        let earth = Self.material(soilImage)
        let leaf = Self.cutout(leavesImage)
        let frond = Self.cutout(ArchitecturePhotos.require(folder+"palm-frond.png"))
        let flowers = leaf.copy() as! SCNMaterial
        flowers.multiply.contents = paint(0xFF435A)
        let trees = Kit(.tree,bark,leaf)
        let shrubs = Kit(.bush,bark,leaf)
        let beach = Kit(.palm,bark,frond)
        let blooms = shrubs.recolored(flowers)
        palms.name = "Beach palms"
        plantCircle(trees,shrubs,beach,blooms,earth:earth)

        func place(_ kit: Kit, at p: Vec, height: Float, seed: UInt64, name: String, parent: SCNNode) -> SCNNode {
            let anchor = SCNNode()
            anchor.name = name
            anchor.position = vec(p,height)
            parent.addChildNode(anchor)
            let close = SCNNode(), far = SCNNode()
            close.name = "Plant LOD near"
            far.name = "Plant LOD far"
            anchor.addChildNode(close)
            anchor.addChildNode(far)
            far.isHidden = true
            kit.attach(to:close,seed:seed,near:true)
            kit.attach(to:far,seed:seed,near:false)
            detail.append(.init(center:anchor.simdPosition,close:close,distant:far))
            return anchor
        }
        for (i,p) in Coast.palms.enumerated() {
            _ = place(beach,at:p,height:Coast.bed(p)-0.07,seed:UInt64(20000+i),name:"Palm",parent:palms)
        }
        for (i,p) in Coast.harborTrees.enumerated() {
            let shade = place(trees,at:p,height:Coast.bed(p)-0.04,seed:UInt64(21000+i),name:"Harbor tree",parent:root)
            // The pier has room for spreading crowns above the clustered shrubs.
            shade.simdScale = [1.32,1,1.32]
        }
        for (i,p) in Coast.shrubs.enumerated() {
            _ = place(shrubs,at:p,height:Coast.bed(p),seed:UInt64(22000+i),name:"Coastal shrub",parent:root)
        }
        for item in Self.sites(district:district,roads:roads,roadWidth:roadWidth) {
            let tree = item.kind == .tree
            let anchor = place(tree ? trees : shrubs,at:item.position,height:HarborPavement.slab,
                               seed:item.seed,name:tree ? "Street tree" : "Planter shrub",parent:root)
            Self.planter(anchor,earth:earth,radius:tree ? 0.53 : 0.51,elongated:tree ? 0.96 : 1.04)
        }
    }

    private struct Kit {
        struct Model {
            let near, far: SCNGeometry
        }
        let models: [Model]
        enum Species: String { case tree, bush, palm }

        init(_ species: Species, _ bark: SCNMaterial, _ leaves: SCNMaterial) {
            models = (0..<3).map { variant in
                let path = "Games/HarborDistrict/Data/Foliage/"+species.rawValue+String(variant)
                let mesh = StreetPropRenderer.Mesh(path:path,finishes:[bark,leaves])
                return Model(near:mesh.near,far:mesh.far!)
            }
        }

        private init(models: [Model]) {
            self.models = models
        }

        func recolored(_ flowers: SCNMaterial) -> Kit {
            func tint(_ geometry: SCNGeometry) -> SCNGeometry {
                precondition(geometry.materials.count == 1)
                let copy = geometry.copy() as! SCNGeometry
                copy.firstMaterial = flowers
                return copy
            }
            return Kit(models:models.map { Model(near:tint($0.near),far:tint($0.far)) })
        }

        func attach(to parent: SCNNode, seed: UInt64, near: Bool) {
            let model = models[Int(seed % UInt64(models.count))]
            var rng = SceneryRandom(seed)
            parent.simdEulerAngles.y = rng.next()*2*Float.pi
            parent.geometry = near ? model.near : model.far
            parent.castsShadow = true
        }
    }

    private static func cutout(_ image: CGImage) -> SCNMaterial {
        let leaf = material(image)
        leaf.isDoubleSided = true
        leaf.blendMode = .replace
        leaf.writesToDepthBuffer = true
        leaf.shaderModifiers = FoliageLighting.modifiers
        return leaf
    }

    private func plantCircle(_ trees: Kit, _ shrubs: Kit, _ palms: Kit, _ blooms: Kit, earth: SCNMaterial) {
        let circle = HarborCircle.market
        let garden = SCNNode()
        garden.name = "Market Circle"
        garden.position = vec(circle.center,0)
        root.addChildNode(garden)
        func disk(_ radius: Float, _ low: Float, _ high: Float, _ material: SCNMaterial) {
            let shape = SCNCylinder(radius:CGFloat(radius),height:CGFloat(high-low))
            shape.radialSegmentCount = 72
            SurfaceTile.cover(shape,with:material)
            let disk = SCNNode(geometry:shape)
            disk.simdPosition.y = (low+high)/2
            garden.addChildNode(disk)
        }
        disk(circle.island,0,0.16,StreetBlockRenderer.curb)
        disk(circle.island-0.18,0.16,0.19,StreetBlockRenderer.concrete)
        disk(circle.island-0.64,0.19,0.27,earth)
        let close = SCNNode(), far = SCNNode()
        garden.addChildNode(close)
        garden.addChildNode(far)
        far.isHidden = true
        for tier in [close,far] {
            let near = tier === close
            func bed(_ i: Int, _ count: Int, _ radius: Float, _ phase: Float) -> SCNNode {
                let angle = Float(i)*2*Float.pi/Float(count) + phase
                let plant = SCNNode()
                plant.simdPosition = [cos(angle)*radius,0.27,sin(angle)*radius]
                tier.addChildNode(plant)
                return plant
            }
            trees.attach(to:bed(0,1,0,0),seed:50211,near:near)
            for i in 0..<5 {
                palms.attach(to:bed(i,5,2.85,0.18),seed:UInt64(50111+i),near:near)
            }
            for i in 0..<26 {
                let hedge = bed(i,26,3.55,0.07)
                hedge.simdScale = [1.32,1.15,1.32]
                shrubs.attach(to:hedge,seed:UInt64(51000+i),near:near)
                let edge = bed(i,26,4.06,0.19)
                edge.simdScale = [0.88,0.56,0.88]
                blooms.attach(to:edge,seed:UInt64(52000+i),near:near)
            }
        }
        detail.append(.init(center:garden.simdPosition,close:close,distant:far))
    }

    func select(for eye: SIMD3<Float>) {
        for i in detail.indices {
            let item = detail[i]
            let d2 = simd_length_squared(eye-item.center)
            let near = item.near ? d2 < 43*43 : d2 < 34*34
            guard near != item.near else { continue }
            item.close.isHidden = !near
            item.distant.isHidden = near
            detail[i].near = near
        }
    }

    private static func material(_ image: CGImage) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = image
        m.diffuse.mipFilter = .linear
        m.diffuse.minificationFilter = .linear
        m.diffuse.magnificationFilter = .linear
        m.diffuse.maxAnisotropy = 4
        return m
    }

    private static func planter(_ root: SCNNode, earth: SCNMaterial, radius: Float, elongated: Float) {
        var g = PlantGeometry()
        let n = 12
        for i in 0..<n {
            let a = Float(i)*2*Float.pi/Float(n), b = Float(i+1)*2*Float.pi/Float(n)
            let t0 = SIMD3<Float>(sin(a)*radius,0.008,cos(a)*radius*elongated)
            let t1 = SIMD3<Float>(sin(b)*radius,0.008,cos(b)*radius*elongated)
            let out: SIMD3<Float> = [0,1,0]
            g.triangle([0,0.008,0],t0,t1,normal:out,
                       uv0:CGPoint(x:0.5,y:0.5),uv1:CGPoint(x:CGFloat(0.5+sin(a)*0.46),y:CGFloat(0.5+cos(a)*0.46)),
                       uv2:CGPoint(x:CGFloat(0.5+sin(b)*0.46),y:CGFloat(0.5+cos(b)*0.46)))
        }
        let node=g.node(material:earth, title:"Photo-textured soil well")
        node.castsShadow=false
        root.addChildNode(node)
    }

}

private struct PlantGeometry {
    var points:[SCNVector3] = []
    var normals:[SCNVector3] = []
    var uv:[CGPoint] = []
    var elements:[UInt16] = []
    mutating func vertex(_ p: SIMD3<Float>, n: SIMD3<Float>, uv coordinate: CGPoint) -> UInt16 {
        let i=UInt16(points.count)
        points.append(SCNVector3(p)); normals.append(SCNVector3(n)); uv.append(coordinate)
        return i
    }
    mutating func triangle(_ a: SIMD3<Float>,_ b: SIMD3<Float>,_ c: SIMD3<Float>,normal: SIMD3<Float>,
                           uv0:CGPoint,uv1:CGPoint,uv2:CGPoint) {
        let i=vertex(a,n:normal,uv:uv0), j=vertex(b,n:normal,uv:uv1), k=vertex(c,n:normal,uv:uv2)
        elements += simd_dot(simd_cross(b-a,c-a),normal) >= 0 ? [i,j,k] : [i,k,j]
    }
    func node(material:SCNMaterial,title:String)->SCNNode {
        let geometry=SCNGeometry(sources:[.init(vertices:points),.init(normals:normals),.init(textureCoordinates:uv)],
                                 elements:[.init(indices:elements,primitiveType:.triangles)])
        geometry.firstMaterial=material
        let node=SCNNode(geometry:geometry)
        node.name=title
        return node
    }
}

/// Cutout triangles give the silhouette. The generator supplies the smooth
/// normals of a crown or frond, independent of which side faces the camera.
private enum FoliageLighting {
    static let modifiers: [SCNShaderModifierEntryPoint:String] = [
        .geometry: """
        #pragma varyings
        float3 foliageNormal;
        #pragma body
        out.foliageNormal = normalize((scn_node.normalTransform * float4(_geometry.normal, 0.0)).xyz);
        """,
        .surface: """
        #pragma body
        _surface.normal = normalize(in.foliageNormal);
        """,
        // SceneKit also runs the fragment modifier when writing shadow
        // depth. A discard in the surface modifier only clips the colour pass.
        .fragment: """
        #pragma opaque
        #pragma body
        if (_output.color.a < 0.435) { discard_fragment(); }
        _output.color.a = 1.0;
        """,
        // Diffuse light wraps around a porous canopy. Backlit leaves
        // transmit a smaller share of the same shadowed light.
        .lightingModel: """
        #pragma body
        float incidence = dot(_surface.normal, _light.direction);
        float wrapped = saturate((incidence + 0.45) / 1.45);
        float transmitted = 0.24 * saturate(-incidence);
        _lightingContribution.diffuse += (wrapped + transmitted) * _light.intensity.rgb;
        """
    ]
}
