import Foundation
import SceneKit
import CoreGraphics
import simd

/// Near tree crowns are volume-distributed alpha cutouts mounted on real
/// recursively split branches. Far crowns simplify the same seeded shape.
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
                if (x+z)%3 == 1 {
                    result.append(.init(kind:.tree,x:left+inset,z:mid-5,seed:seed))
                    result.append(.init(kind:.bush,x:right-2.0,z:mid+8,seed:seed+1))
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
        let leaf = Self.material(leavesImage)
        leaf.isDoubleSided = true
        leaf.blendMode = .replace
        leaf.writesToDepthBuffer = true
        // Discard before color and depth writes. The untouched rectangles do
        // not obscure other leaves or people, and never require back-to-front sorting.
        leaf.shaderModifiers = [.surface: """
        #pragma opaque
        #pragma body
        if (_surface.diffuse.a < 0.435) { discard_fragment(); }
        _surface.diffuse.a = 1.0;
        """]
        palms.name = "Beach palms"
        plantCircle(bark:bark,leaf:leaf,earth:earth)
        for (i,p) in Coast.trees.enumerated() {
            let anchor = SCNNode()
            anchor.position = vec(p,Coast.bed(p)-0.10)
            let close = SCNNode(), distant = SCNNode()
            for tier in [close,distant] {
                Self.palm(tier,seed:UInt64(i+20000),bark:bark,leaves:leaf,near:tier === close)
                anchor.addChildNode(tier)
            }
            distant.isHidden = true
            palms.addChildNode(anchor)
            detail.append(.init(center:anchor.simdPosition,close:close,distant:distant))
        }
        for item in Self.sites(district:district,roads:roads,roadWidth:roadWidth) {
            let center = SIMD3<Float>(item.x,HarborPavement.slab,item.z)
            let anchor = SCNNode()
            anchor.name = item.kind == .tree ? "Street tree" : "Planter shrub"
            anchor.simdPosition = center
            root.addChildNode(anchor)
            let close = SCNNode(), distant = SCNNode()
            close.name = "Plant LOD near"
            distant.name = "Plant LOD far"
            anchor.addChildNode(close)
            anchor.addChildNode(distant)
            distant.isHidden = true
            switch item.kind {
            case .tree:
                let pattern = Crown(seed:item.seed)
                Self.addTree(to:close, pattern, bark:bark, leaves:leaf, near:true)
                Self.addTree(to:distant, pattern, bark:bark, leaves:leaf, near:false)
                Self.planter(anchor, earth:earth, radius:0.53, elongated:0.96)
            case .bush:
                Self.addBush(to:close, seed:item.seed, leaves:leaf, near:true)
                Self.addBush(to:distant, seed:item.seed, leaves:leaf, near:false)
                Self.planter(anchor, earth:earth, radius:0.51, elongated:1.04)
            }
            detail.append(.init(center:center,close:close,distant:distant))
        }
    }

    private func plantCircle(bark: SCNMaterial, leaf: SCNMaterial, earth: SCNMaterial) {
        let circle = HarborCircle.market
        let garden = SCNNode()
        garden.name = "Market Circle"
        garden.position = vec(circle.center,0)
        root.addChildNode(garden)
        func disk(_ radius: Float, _ low: Float, _ high: Float, _ material: SCNMaterial) {
            let shape = SCNCylinder(radius:CGFloat(radius),height:CGFloat(high-low))
            shape.radialSegmentCount = 72
            shape.firstMaterial = material
            let disk = SCNNode(geometry:shape)
            disk.simdPosition.y = (low+high)/2
            garden.addChildNode(disk)
        }
        let soil = earth.copy() as! SCNMaterial
        soil.diffuse.wrapS = .repeat
        soil.diffuse.wrapT = .repeat
        soil.diffuse.contentsTransform = SCNMatrix4MakeScale(5,5,1)
        disk(circle.island,0,0.16,StreetBlockRenderer.curb)
        disk(circle.island-0.18,0.16,0.19,StreetBlockRenderer.concrete)
        disk(circle.island-0.64,0.19,0.27,soil)
        let close = SCNNode(), far = SCNNode()
        garden.addChildNode(close)
        garden.addChildNode(far)
        far.isHidden = true
        let crown = Crown(seed:50211)
        let flowers = leaf.copy() as! SCNMaterial
        flowers.multiply.contents = paint(0xFF435A)
        for tier in [close,far] {
            let near = tier === close
            func bed(_ i: Int, _ count: Int, _ radius: Float, _ phase: Float) -> SCNNode {
                let angle = Float(i)*2*Float.pi/Float(count) + phase
                let plant = SCNNode()
                plant.simdPosition = [cos(angle)*radius,0.27,sin(angle)*radius]
                tier.addChildNode(plant)
                return plant
            }
            Self.addTree(to:bed(0,1,0,0),crown,bark:bark,leaves:leaf,near:near)
            for i in 0..<5 {
                Self.palm(bed(i,5,2.85,0.18),seed:UInt64(50111+i),bark:bark,leaves:leaf,near:near)
            }
            for i in 0..<26 {
                let hedge = bed(i,26,3.55,0.07)
                hedge.simdScale = [1.32,1.15,1.32]
                Self.addBush(to:hedge,seed:UInt64(51000+i),leaves:leaf,near:near)
                let edge = bed(i,26,4.06,0.19)
                edge.simdScale = [0.88,0.56,0.88]
                Self.addBush(to:edge,seed:UInt64(52000+i),leaves:flowers,near:near)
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

    private static func palm(_ root: SCNNode, seed: UInt64, bark: SCNMaterial, leaves: SCNMaterial, near: Bool) {
        typealias V = SIMD3<Float>
        var rng = SceneryRandom(seed)
        let height = 5.2 + rng.next()*3.2
        let phase = rng.next()*2*Float.pi
        let lean = V(cos(phase),0,sin(phase))*(0.6+rng.next()*1.25)
        var trunk = PlantGeometry(), crown = PlantGeometry()
        let count = near ? 9 : 4
        var last = V.zero
        for i in 1...count {
            let t = Float(i)/Float(count)
            let p = lean*(t*(2-t)) + V(0,height*t,0)
            trunk.pipe(last,p,i == 1 ? 0.32 : 0.195-t*0.06,0.18-t*0.06,sides:near ? 8 : 5,trunk:true)
            last = p
        }
        // Each frond arches away from the crown. Paired, tapered blades
        // overlap at the rib and separate toward their hanging tips.
        for j in 0..<15 {
            let a = phase+Float(j)*2.39996
            let radial = V(cos(a),0,sin(a)), side = V(-sin(a),0,cos(a))
            let reach = 3.5-Float(j)*0.116+rng.next()*0.42
            let lift = Float(j)*0.245-1.68
            let steps = near ? 15 : 5
            func rib(_ t: Float) -> V {
                last + radial*(reach*t) + V(0,t*(lift+4.4*(1-t)),0)
            }
            for k in 0..<steps {
                let t = Float(k)/Float(steps), end = Float(k+1)/Float(steps)
                let breadth = 0.05+0.58*sin(Float.pi*(t+end)*0.5)
                for sign: Float in [-1,1] {
                    let along: Float = near ? 0.28 : 0.10
                    let offset: V = side*sign + radial*along - V(0,0.53,0)
                    let tip = rib(end) + offset*breadth
                    let n = simd_normalize(V(0,1,0)+side*(sign*0.54)+radial*(t-0.4))
                    let u = CGFloat(j%2)*0.5+0.17
                    let a = CGPoint(x:u,y:0.21), b = CGPoint(x:u+0.11,y:0.24), c = CGPoint(x:u+0.12,y:0.33)
                    crown.triangle(rib(t),rib(end),tip,normal:n,uv0:a,uv1:b,uv2:c)
                    let wing = rib(t)+(side*sign-V(0,0.48,0))*breadth*(near ? 0.55 : 0.90)
                    crown.triangle(rib(t),tip,wing,normal:n,uv0:a,uv1:c,uv2:CGPoint(x:u,y:0.32))
                }
            }
        }
        root.addChildNode(trunk.node(material:bark,title:"Palm trunk"))
        root.addChildNode(crown.node(material:leaves,title:"Palm fronds"))
    }

    private static func addTree(to root: SCNNode, _ crown: Crown, bark: SCNMaterial, leaves: SCNMaterial, near: Bool) {
        var wood = PlantGeometry(), cards = PlantGeometry()
        for limb in crown.limbs where near || limb.depth <= 1 {
            wood.pipe(limb.start,limb.end,limb.r0,limb.r1,
                      sides:near ? (limb.depth == 0 ? 8 : 5) : 5, trunk:limb.depth == 0)
        }
        let selected = near ? crown.close : crown.distant
        for card in selected {
            cards.card(center:card.center,width:card.width,height:card.height,phase:card.phase,
                       lean:card.lean,tile:card.tile)
        }
        root.addChildNode(wood.node(material:bark,title:"Tapered trunk and branch mesh"))
        let canopy = cards.node(material:leaves,title:"Depth-tested cutout crown")
        // Alpha shadows on thin billboard geometry alias badly near the curb.
        // Leave the physical branching mesh enabled as a caster.
        canopy.castsShadow = false
        root.addChildNode(canopy)
    }

    private static func addBush(to root: SCNNode, seed: UInt64, leaves: SCNMaterial, near: Bool) {
        var g=PlantGeometry(), rng=SceneryRandom(seed)
        let phase=rng.next()*2*Float.pi
        for i in 0..<(near ? 7 : 3) {
            let a=phase+Float(i)*2.39996
            let r: Float = i > 1 ? 0.23 : 0.07
            g.card(center:[cos(a)*r,0.26 + rng.next()*0.09,sin(a)*r],
                   width:0.76+rng.next()*0.24,height:0.62+rng.next()*0.18,
                   phase:a,lean:(rng.next()-0.5)*0.54,tile:3)
        }
        root.addChildNode(g.node(material:leaves,title:"Layered photo-cutout shrub"))
    }
}

private struct Crown {
    struct Limb {
        let start,end: SIMD3<Float>
        let r0,r1: Float
        let depth: Int
    }
    struct Card {
        let center: SIMD3<Float>
        let width,height,phase,lean: Float
        let tile: Int
    }
    var limbs:[Limb] = []
    var close:[Card] = []
    var distant:[Card] = []

    init(seed: UInt64) {
        var rng=SceneryRandom(seed)
        let h: Float = 3.60 + rng.next()*0.45
        let tile = Int(seed%3)
        let phase = rng.next()*Float.pi*2
        let lean=SIMD3<Float>(cos(phase)*0.26,0,sin(phase)*0.26)
        let trunk: [(y: Float, radius: Float, spread:Float)] = [
            (0,0.20,0),(0.23,0.143,-0.10),(1.24,0.115,0.27),(2.20,0.092,0.48),
            (2.91,0.069,0.85),(h,0.035,1.0),(h+0.67,0.012,1.23)]
        for (a,b) in zip(trunk,trunk.dropFirst()) {
            limbs.append(.init(start:lean*a.spread+[0,a.y,0],end:lean*b.spread+[0,b.y,0],r0:a.radius,r1:b.radius,depth:0))
        }
        // Five primary branches; the phyllotactic rotation prevents bilateral symmetry.
        let primaryAngles=(0..<5).map { phase+Float($0)*2.3999632 }
        for (i,a) in primaryAngles.enumerated() {
            let y=2.19 + Float(i)*0.35
            let p=lean*(0.5+Float(i)*0.12)+[0,y,0]
            let size: Float=1.04 + rng.next()*0.29 - Float(i)*0.037
            grow(p,a,length:size,radius:0.064-Float(i)*0.006,depth:1,rng:&rng,tile:tile)
        }
        let top=lean*1.1 + [0,h+0.69,0]
        for j in 0..<3 {
            let ph=phase+Float(j)*1.047
            let leafy=Card(center:top + [cos(ph)*0.24,0,sin(ph)*0.24],width:1.95,height:1.56,phase:ph,lean:0.21,tile:tile)
            distant.append(leafy)
            close.append(leafy)
        }
    }

    private mutating func grow(_ start: SIMD3<Float>,_ phase: Float,length: Float,radius: Float,
                               depth: Int,rng: inout SceneryRandom,tile: Int) {
        let rise: Float = (depth==1 ? 0.75 : 0.33) + rng.next()*0.58
        let along=simd_normalize(SIMD3<Float>(cos(phase),rise,sin(phase)))
        let end=start+along*length
        let joint=start+(end-start)*0.58+[0,-0.09,0]
        limbs.append(.init(start:start,end:joint,r0:radius,r1:radius*0.68,depth:depth))
        limbs.append(.init(start:joint,end:end,r0:radius*0.68,r1:radius*0.28,depth:depth))
        if depth==1 {
            for j in 0..<2 {
                let t=phase+Float(j*2-1)*0.69
                distant.append(.init(center:end+[0,0.32,0],width:1.92,height:1.42,phase:t,lean:0.20,tile:tile))
            }
        }
        if depth < 3 {
            for j in 0..<2 {
                let a=phase+Float(j*2-1)*(0.55+rng.next()*0.35)
                grow(j==0 ? joint : end,a,length:length*(0.54+rng.next()*0.09),
                     radius:radius*0.48,depth:depth+1,rng:&rng,tile:tile)
            }
        } else {
            for j in 0..<2 {
                let t=phase+Float(j)*1.35+(rng.next()-0.5)*0.53
                close.append(.init(center:end+[0,0.20+rng.next()*0.13,0],
                                   width:1.17+rng.next()*0.58,height:1.08+rng.next()*0.41,
                                   phase:t,lean:(rng.next()-0.37)*0.6,tile:tile))
            }
        }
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
    mutating func pipe(_ a: SIMD3<Float>,_ b: SIMD3<Float>,_ r0:Float,_ r1:Float,sides:Int,trunk:Bool) {
        let axis=simd_normalize(b-a)
        let u=simd_normalize(simd_cross(axis,abs(axis.y)>0.88 ? [1,0,0] : [0,1,0]))
        let v=simd_cross(axis,u)
        let i=UInt16(points.count)
        let overlap: Float = trunk ? 0.018 : 0.007
        let first = a - axis * (a.y > 0.04 ? overlap : 0)
        let last = b + axis * overlap
        let ta=trunk ? CGFloat(first.y)*1.18 : 0
        let tb=trunk ? CGFloat(last.y)*1.18 : CGFloat(simd_length(last-first))*1.18
        for j in 0...sides {
            let t=Float(j)*Float.pi*2/Float(sides)
            let normal=u*cos(t)+v*sin(t)
            let x=CGFloat(j)/CGFloat(sides)
            _=vertex(first+normal*r0,n:normal,uv:CGPoint(x:x,y:ta))
            _=vertex(last+normal*r1,n:normal,uv:CGPoint(x:x,y:tb))
        }
        for j in 0..<sides {
            let m=i+UInt16(j*2)
            elements += [m,m+2,m+1,m+2,m+3,m+1]
        }
    }
    mutating func card(center: SIMD3<Float>,width:Float,height:Float,phase:Float,lean:Float,tile:Int) {
        let r=SIMD3<Float>(cos(phase),0,sin(phase))
        let up=simd_normalize(SIMD3<Float>(-sin(phase)*lean,1,cos(phase)*lean))
        let normal=simd_normalize(SIMD3<Float>(-sin(phase)*0.43,0.86,cos(phase)*0.43))
        let i=UInt16(points.count)
        var l=CGFloat(tile%2)*0.5+0.014, q=l+0.472
        if tile & 1 == 1 { swap(&l,&q) }
        let t=CGFloat(tile/2)*0.5+0.014, b=t+0.472
        for (u,v,tx,ty) in [(Float(-0.5),Float(-0.5),l,b),(0.5,-0.5,q,b),(0.5,0.5,q,t),(-0.5,0.5,l,t)] {
            _=vertex(center+r*(width*u)+up*(height*v),n:normal,uv:CGPoint(x:tx,y:ty))
        }
        elements += [i,i+1,i+2,i,i+2,i+3]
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
