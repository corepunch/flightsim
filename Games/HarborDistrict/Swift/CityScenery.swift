import SceneKit
import CoreGraphics
import ImageIO
import Foundation
#if os(macOS)
import AppKit
typealias Paint = NSColor
#else
import UIKit
typealias Paint = UIColor
#endif

extension HarborPavement {
    func geometry(cement: SCNMaterial, curb: SCNMaterial, lots: [Lot]) -> SCNGeometry {
        let visibility = HarborVertexAO.field(for:lots)
        let (outer,inner)=boundaries()
        let up = SCNVector3(0,1,0)
        var points = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint]()
        var floorIndices = [UInt32](), edgeIndices = [UInt32]()
        var floorVertex = [Vec:UInt32]()
        func floorPolygon(_ polygon: [Vec]) {
            guard polygon.count >= 3 else { return }
            let indices = polygon.map { point -> UInt32 in
                if let existing = floorVertex[point] { return existing }
                let index = UInt32(points.count)
                points.append(vec(point,Self.slab))
                normals.append(up)
                uv.append(CGPoint(x:CGFloat(point.x),y:CGFloat(point.y)))
                floorVertex[point] = index
                return index
            }
            for i in 1..<(polygon.count-1) {
                floorIndices += [indices[0],indices[i+1],indices[i]]
            }
        }
        // Align samples with the actual wall planes. Split narrow intervals
        // more finely to capture both contacts and the opening to the sky.
        let maxStep: Float = 1.25
        func cuts(_ axis: Int) -> [Float] {
            let walls = lots.flatMap { [$0.lower[axis],$0.upper[axis]] }
            let edges = [low[axis]] + Set(walls.filter { low[axis] < $0 && $0 < high[axis] }).sorted() + [high[axis]]
            var result = [edges[0]]
            for (a,b) in zip(edges,edges.dropFirst()) {
                let step: Float = b-a <= 4 ? 0.5 : maxStep
                let n = max(1,Int(ceil((b-a)/step)))
                for i in 1..<n { result.append(a+(b-a)*Float(i)/Float(n)) }
                result.append(b)
            }
            return result
        }
        let xs = cuts(0), zs = cuts(1)
        let edges = zip(inner,inner.dropFirst()+inner.prefix(1)).map { ($0,$1-$0) }
        for (z0,z1) in zip(zs,zs.dropFirst()) {
            for (x0,x1) in zip(xs,xs.dropFirst()) {
                let a = Vec(x0,z0), b = Vec(x1,z1)
                var polygon = [a,Vec(b.x,a.y),b,Vec(a.x,b.y)]
                let radius = max(Self.radius,HarborCircle.market.curbRadius)
                let inStraightX = a.x >= low.x+radius && b.x <= high.x-radius &&
                                  a.y >= low.y+Self.width && b.y <= high.y-Self.width
                let inStraightZ = a.y >= low.y+radius && b.y <= high.y-radius &&
                                  a.x >= low.x+Self.width && b.x <= high.x-Self.width
                if inStraightX || inStraightZ {
                    floorPolygon(polygon)
                    continue
                }
                for (origin,direction) in edges {
                    if polygon.isEmpty { break }
                    func side(_ v: Vec) -> Float {
                        let q = v-origin
                        return direction.x*q.y-direction.y*q.x
                    }
                    var result: [Vec] = []
                    var prev = polygon[polygon.count-1], last = side(prev)
                    for current in polygon {
                        let next = side(current)
                        if (last < 0 && next > 0) || (last > 0 && next < 0) {
                            result.append(prev+(current-prev)*(last/(last-next)))
                        }
                        if next >= 0 { result.append(current) }
                        prev = current
                        last = next
                    }
                    polygon = result
                }
                floorPolygon(polygon)
            }
        }
        func quad(_ a: SCNVector3, _ b: SCNVector3, _ c: SCNVector3, _ d: SCNVector3, _ normal: SCNVector3,
                  _ u0: Float, _ u1: Float, _ v0: Float, _ v1: Float, flip: Bool = false) {
            let k = UInt32(points.count)
            points += [a,b,c,d]
            normals += [normal,normal,normal,normal]
            uv += (flip
                ? [(u0,v0),(u0,v1),(u1,v1),(u1,v0)]
                : [(u0,v0),(u1,v0),(u1,v1),(u0,v1)]).map { CGPoint(x:CGFloat($0.0),y:CGFloat($0.1)) }
            edgeIndices += [k,k+1,k+2,k,k+2,k+3]
        }
        var travel: Float = 0
        for i in outer.indices {
            let j = (i+1) % outer.count
            let a = outer[i], b = outer[j], c = inner[j], d = inner[i]
            let edgeLength = simd_length(b-a)
            let tangent = (b-a)/edgeLength
            let out = Vec(tangent.y,-tangent.x)
            let h = Self.lip
            let n = max(1,Int(ceil(edgeLength/maxStep)))
            for k in 0..<n {
                let t0 = Float(k)/Float(n), t1 = Float(k+1)/Float(n)
                let aa = a+(b-a)*t0, bb = a+(b-a)*t1
                let cc = d+(c-d)*t1, dd = d+(c-d)*t0
                let start = travel+edgeLength*t0, end = travel+edgeLength*t1
                quad(vec(aa,h),vec(dd,h),vec(cc,h),vec(bb,h),up,start,end,h,h+Self.width,flip:true)
                quad(vec(aa,0),vec(aa,h),vec(bb,h),vec(bb,0),vec(out,0),start,end,0,h,flip:true)
                quad(vec(cc,Self.slab),vec(cc,h),vec(dd,h),vec(dd,Self.slab),vec(-out,0),end,start,Self.slab,h,flip:true)
            }
            travel += edgeLength
        }
        var sources: [SCNGeometrySource] = [.init(vertices:points),.init(normals:normals),.init(textureCoordinates:uv)]
        sources.append(HarborVertexAO.source(points.map { visibility(SIMD3<Float>($0)) }))
        let mesh = SCNGeometry(sources:sources,
                               elements:[SCNGeometryElement(indices:floorIndices,primitiveType:.triangles),
                                         SCNGeometryElement(indices:edgeIndices,primitiveType:.triangles)])
        mesh.materials = [cement,curb]
        return mesh
    }
}

@discardableResult
private func box(_ root: SCNNode, _ pos: SIMD3<Float>, _ size: SIMD3<Float>, _ m: SCNMaterial,
                 round: CGFloat = 0) -> SCNNode {
    if round == 0 && SurfaceTile.isTiled(m) {
        let node = SurfaceTile.box(size,m)
        node.simdPosition = pos
        root.addChildNode(node)
        return node
    }
    let g = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z),
                   chamferRadius: round)
    g.chamferSegmentCount = 1
    g.firstMaterial = m
    let node = SCNNode(geometry: g)
    node.simdPosition = pos
    root.addChildNode(node)
    return node
}

/// Stable variation for a placement or street, independent of build order.
struct SceneryRandom {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> Float {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Float((state >> 40) & 0xFFFFFF) / Float(0xFFFFFF)
    }
}

/// Tiled meshes supply metres. One texel covers the same distance on each
/// axis, even for rectangular images. Fitted artwork keeps its authored UVs.
enum SurfaceTile {
    static let texelsPerMetre: Float = 128

    static func apply(to material: SCNMaterial, metresPerUV: Vec = [1,1]) {
        let map = material.diffuse
        let image = map.contents as! CGImage
        let scale = metresPerUV * texelsPerMetre / Vec(Float(image.width),Float(image.height))
        map.wrapS = .repeat
        map.wrapT = .repeat
        map.contentsTransform = SCNMatrix4(simd_float4x4(diagonal:[scale.x,scale.y,1,1]))
    }

    static func isTiled(_ material: SCNMaterial) -> Bool {
        material.diffuse.wrapS == .repeat && material.diffuse.wrapT == .repeat
    }

    // SceneKit primitives use normalized UVs. Keep the shared material in metres.
    static func fitted(_ source: SCNMaterial, metresPerUV: Vec) -> SCNMaterial {
        let material = source.copy() as! SCNMaterial
        apply(to:material,metresPerUV:metresPerUV)
        return material
    }

    static func cover(_ cylinder: SCNCylinder, with material: SCNMaterial) {
        let diameter = 2*Float(cylinder.radius)
        let segments = Float(cylinder.radialSegmentCount)
        let perimeter = segments*diameter*sin(.pi/segments)
        let side = fitted(material,metresPerUV:[perimeter,Float(cylinder.height)])
        let cap = fitted(material,metresPerUV:Vec(repeating:diameter))
        cylinder.materials = [side,cap,cap]
    }

    static func box(_ size: SIMD3<Float>, _ material: SCNMaterial) -> SCNNode {
        var mesh = CityScenery.PanelMesh(maxStep:.infinity) { _,_ in 1 }
        mesh.box(center:.zero,size:size,surfaces:Array(repeating:material,count:6))
        return mesh.node()
    }
}

/// Shared photographic materials for exteriors and trim.
/// All shared materials are immutable once constructed. UVs are in metres
/// except for the storefront and pane atlas.
enum ArchitecturePhotos {
    static func require(_ path: String, tilePixels: Int? = nil) -> CGImage {
        let roots = [Bundle.main.resourceURL,URL(fileURLWithPath:FileManager.default.currentDirectoryPath)]
        let images = roots.lazy.compactMap { root -> CGImage? in
            guard let url = root?.appendingPathComponent(path),
                  let source = CGImageSourceCreateWithURL(url as CFURL,nil) else { return nil }
            if let tilePixels {
                let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                               kCGImageSourceThumbnailMaxPixelSize:tilePixels]
                return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
            }
            return CGImageSourceCreateImageAtIndex(source,0,nil)
        }
        guard let image = images.first else { fatalError("Missing required building texture: \(path)") }
        return image
    }

    static let tilePixels = 256
    private static func photo(_ name: String, tilePixels: Int? = tilePixels) -> SCNMaterial {
        let path = "Games/HarborDistrict/Data/Architecture/" + name + ".jpg"
        let image = require(path,tilePixels:tilePixels)
        let m = SCNMaterial()
        m.name = path
        m.lightingModel = .lambert
        m.locksAmbientWithDiffuse = true
        m.diffuse.contents = image
        if tilePixels != nil { SurfaceTile.apply(to:m) }
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        return m
    }

    static let mural: SCNMaterial = {
        let m = material(0xFFFFFF)
        m.diffuse.contents = require("Games/HarborDistrict/Data/Waterfront/mural.jpg")
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        return m
    }()
    static let steel = photo("metal_plate_02")
    static let storefrontDetail = photo("display",tilePixels:nil)
    static let glazing = photo("panes",tilePixels:nil)
    private static let brick = photo("red_brick_03")
    private static let aged = photo("brick_wall_001")
    private static let plaster = photo("plastered_wall_02")
    private static let painted = photo("concrete_wall_004")
    private static let cast = photo("concrete_wall_006")
    private static let deck = photo("concrete_floor_02")
    // The thin lip picks up its contrast from the light and contact shade.
    static let sill = plaster
    // Break up repeated courses at two scales using the actual staining and
    // mineral grain of the concrete photographs. All samples stay in wall space.
    private static func weathered(_ base: SCNMaterial, wear: Float) -> SCNMaterial {
        let m = base.copy() as! SCNMaterial
        let patina = SCNMaterialProperty(contents:cast.diffuse.contents!)
        let mineral = SCNMaterialProperty(contents:deck.diffuse.contents!)
        for texture in [patina,mineral] { texture.mipFilter = .linear }
        m.setValue(patina,forKey:"staining")
        m.setValue(mineral,forKey:"salts")
        m.setValue(NSNumber(value:wear),forKey:"wear")
        m.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> staining;
        texture2d<float> salts;
        float wear;
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float2 wallUV = _surface.diffuseTexcoord;
        float mottling = staining.sample(tiled,wallUV*float2(0.31,0.245)).g;
        float tracks = staining.sample(tiled,wallUV*float2(1.47,0.285)).g;
        float grain = salts.sample(tiled,wallUV*0.68).g;
        float damp = 1.0-smoothstep(0.048,0.107,0.68*mottling+0.32*tracks);
        float streak = staining.sample(tiled,wallUV*float2(0.58,0.095)+float2(0.19,0.24)).g;
        float mineral = smoothstep(0.12,0.33,grain)*smoothstep(0.088,0.134,streak);
        float foot = 1.0-smoothstep(0.03,0.68,-wallUV.y+0.55*(grain-0.18));
        float3 fade = float3(1.04,1.015,0.97) - float3(0.48,0.49,0.46)*damp*wear;
        _surface.diffuse.rgb *= fade*(1.0-0.40*foot*wear);
        _surface.diffuse.rgb *= 1.0+min(2.8,0.32/max(0.05,_surface.diffuse.g))*mineral*wear;
        _surface.diffuse.rgb *= 1.0-0.40*wear*(1.0-smoothstep(0.028,0.089,tracks));
        """]
        return m
    }
    private static let finishes = [brick,plaster,painted,cast,aged,painted]
    static let masonry = finishes.map { weathered($0,wear:1) }
    private static let promenade = finishes.map { weathered($0,wear:0.25) }
    private static let historic = [brick,plaster,plaster,brick,aged,painted].map { weathered($0,wear:1.55) }
    static func wall(for lot: Lot) -> SCNMaterial {
        switch lot.era {
        case .promenade: return lot.business?.sign?.use == .hotel ? promenade[1] : promenade[lot.style]
        case .mixed: return masonry[lot.style]
        case .historic: return historic[lot.style]
        }
    }
    static let roofs = [cast,deck,cast]
    static let cornice = [painted,cast,plaster,painted,cast,plaster]
    private static let darkSash: SCNMaterial = {
        let m = plaster.copy() as! SCNMaterial
        m.multiply.contents = paint(0x9DA6B3)
        return m
    }()
    static func sash(_ kind: LotKind) -> SCNMaterial {
        BuildingPlan.Pattern(kind).lightFrame ? plaster : darkSash
    }
}

/// Unfold the slab around its front edge. The grain continues over the lip
/// and both ends, with the same physical scale on every face.
enum SillMapping {
    static func uv(_ p: SIMD3<Float>, normal: SIMD3<Float>, front: Float) -> CGPoint {
        let inset = front-p.z
        return CGPoint(x:CGFloat(p.x+normal.x*inset),y:CGFloat(-p.y-normal.y*inset))
    }
}

/// The wall is tessellated around each opening. Wall, trim and sill faces
/// are batched across the entire building, including stepped upper floors.
struct WindowShell {
    typealias V = SIMD3<Float>
    private var points: [SCNVector3] = []
    private var normals: [SCNVector3] = []
    private var uv: [CGPoint] = []
    private var masonry: [UInt32] = []
    private var relief: [UInt32] = []
    private var flat: [UInt32] = []
    private var sills: [UInt32] = []
    private var flatSills: [UInt32] = []
    private var along: V = [1,0,0]
    private var outward: V = [0,0,1]
    private var offset: Float = 0

    private enum Surface: Equatable {
        case wall, sill, trim
    }

    let visibility: HarborVertexAO.WallField
    let plan: BuildingPlan
    var rooms: WindowRooms
    var interiorWalls = [RoomRenderer.Wall]()
    var projections = [HarborAOBox]()
    private var sky: (Float,Float) -> Float = { _,_ in 1 }
    private var sillProjection = WindowBay.projection
    private var ambient = [Float]()
    private var recess: HarborVertexAO.Recess?
    private var revealLight = [SIMD8<Int32>:Float]()

    init(visibility: HarborVertexAO.WallField, plan: BuildingPlan) {
        self.visibility = visibility
        self.plan = plan
        rooms = WindowRooms(lot:plan.lot)
    }

    // Identical reveals recur on every floor. Key the distances to the
    // aperture in millimetres so translations do not split the cache.
    private mutating func localLight(_ p: V, normal n: V) -> Float {
        guard let recess, p.z < -0.008 else { return 1 }
        let distances = SIMD8<Float>(p.x-recess.left,recess.right-p.x,p.y-recess.bottom,recess.top-p.y,
                                     p.z,n.x,n.y,n.z)
        let key = SIMD8<Int32>((distances*1000).rounded(.toNearestOrEven))
        if let value = revealLight[key] { return value }
        let value = recess.visibility(p,normal:n)
        revealLight[key] = value
        return value
    }

    private mutating func quad(_ a: V, _ b: V, _ c: V, _ d: V, _ surface: Surface = .wall) {
        let base = UInt32(points.count)
        let n = simd_normalize(simd_cross(b-a,c-a))
        let normal = along*n.x + V(0,n.y,0) + outward*n.z
        for p in [a,b,c,d] {
            let v = along*p.x + V(0,p.y,0) + outward*(offset+p.z)
            points.append(SCNVector3(v))
            var light = sky(p.x,p.y) * localLight(p,normal:n)
            if surface == .sill && n.y < -0.9 {
                light *= HarborVertexAO.Sill.underside(depth:p.z,projection:sillProjection)
            }
            ambient.append(light)
            normals.append(SCNVector3(normal))
            if surface == .sill {
                uv.append(SillMapping.uv(p,normal:n,front:sillProjection))
            } else if surface == .trim {
                let u = abs(n.x) > 0.5 ? p.z : p.x
                let v = abs(n.y) > 0.5 ? p.z : -p.y
                uv.append(CGPoint(x:CGFloat(u),y:CGFloat(v)))
            } else if surface == .wall {
                let u = abs(n.x) > 0.5 ? p.z : p.x
                uv.append(CGPoint(x:CGFloat(u),y:CGFloat(abs(n.y) > 0.5 ? p.z : -p.y)))
            }
        }
        let indices = [base,base+1,base+2,base,base+2,base+3]
        if surface == .sill {
            sills += indices
        } else if surface == .trim {
            relief += indices
        } else {
            masonry += indices
        }
    }

    private mutating func face(_ l: Float, _ r: Float, _ b: Float, _ t: Float,
                               _ z: Float = 0, _ surface: Surface = .wall, flatDepth: Float = 0) {
        guard r > l, t > b else { return }
        if surface == .wall && !projections.isEmpty {
            wallGrid([l,r],[b,t])
            return
        }
        quad([l,b,z],[r,b,z],[r,t,z],[l,t,z],surface)
        guard surface != .wall else { return }
        if z == flatDepth, case .trim = surface {
            flat += relief.suffix(6)
            return
        }

        // Flatten projecting trim at a distance. Interior surfaces and the
        // reveals at the perimeter stay in place behind this front.
        let base = UInt32(points.count)
        let shift = outward * (flatDepth-z)
        for i in (points.count-4)..<points.count {
            points.append(SCNVector3(V(points[i])+shift))
            normals.append(normals[i])
            uv.append(uv[i])
            ambient.append(ambient[i])
        }
        let indices = [base,base+1,base+2,base,base+2,base+3]
        if surface == .sill { flatSills += indices } else { flat += indices }
    }

    // Sample at the edges of actual projections and through their falloff.
    // Large bare spans stay coarse. Both detail tiers use the same vertices.
    private mutating func wallGrid(_ xs: [Float], _ ys: [Float], sill: HarborVertexAO.Sill? = nil) {
        var columns = xs, rows = ys
        let l = xs[0], r = xs.last!, b = ys[0], t = ys.last!
        if let sill {
            let fall = min(0.92,sill.bottom-b)
            if fall > 0.25 {
                rows += [sill.bottom-fall,sill.bottom-0.44*fall]
                columns += [l+0.18*(r-l),r-0.18*(r-l)]
            }
        }
        for box in projections {
            let d = box.high.z
            if box.high.x < l-4*d || box.low.x > r+4*d || box.low.y > t+4*d || box.high.y < b-4*d { continue }
            for f: Float in [0,0.8,3.5] {
                for x in [box.low.x-f*d,box.high.x+f*d] where x > l && x < r { columns.append(x) }
                for y in [box.low.y-f*d,box.high.y+f*d] where y > b && y < t { rows.append(y) }
            }
        }
        columns = Set(columns).sorted()
        rows = Set(rows).sorted()
        let start = UInt32(points.count)
        let stride = UInt32(columns.count)
        for (row,y) in rows.enumerated() {
            for (column,x) in columns.enumerated() {
                let p = along*x + V(0,y,0) + outward*offset
                points.append(SCNVector3(p))
                normals.append(SCNVector3(outward))
                uv.append(CGPoint(x:CGFloat(x),y:CGFloat(-y)))
                let contact = projections.withUnsafeBufferPointer {
                    HarborContactVisibility([x,y,0],[0,0,1],$0.baseAddress,Int32($0.count))
                }
                var light = sky(x,y)*contact*(sill?.visibility(x:x,y:y) ?? 1)
                if let sill {
                    let edge = min(x-l,r-x)/(r-l)
                    let path = (x < (l+r)/2 ? Float(0.88) : 0.61) * (plan.era == .historic ? 1.35 : 1)
                    let trace = max(0,1-(sill.bottom-y)/path)
                    let runoff = min(1,edge*20)*max(0,1-edge*3.4)
                    light *= 1-plan.runoff*runoff*trace
                }
                ambient.append(light)
                if row > 0 && column > 0 {
                    let i = start+UInt32(row)*stride+UInt32(column)
                    masonry += [i-stride-1,i-stride,i,i-stride-1,i,i-1]
                }
            }
        }
    }

    private mutating func opening(_ bay: WindowBay, _ pattern: BuildingPlan.Pattern, index:Int, walkIn:Bool = false,
                                  projection:Float = WindowBay.projection) {
        sillProjection = projection
        rooms.add(bay,index:index,walkIn:walkIn)
        let l = bay.center-bay.half, r = bay.center+bay.half
        let b = bay.sill, t = bay.head, z = bay.offset-offset
        recess = .init(left:l,right:r,bottom:b,top:t,depth:-z)
        defer { recess=nil }
        let start = relief.count
        quad([l,b,0],[l,b,z],[l,t,z],[l,t,0],.trim)
        quad([r,b,z],[r,b,0],[r,t,0],[r,t,z],.trim)
        quad([l,t,z],[r,t,z],[r,t,0],[l,t,0],.trim)
        flat += relief[start...]
        let lip = sillProjection, bottom = b-WindowBay.thickness
        quad([l,b,lip],[r,b,lip],[r,b,z],[l,b,z],.sill)
        flatSills += sills.suffix(6)
        quad([l,bottom,0],[r,bottom,0],[r,bottom,lip],[l,bottom,lip],.sill)
        quad([l,bottom,0],[l,bottom,lip],[l,b,lip],[l,b,0],.sill)
        quad([r,bottom,lip],[r,bottom,0],[r,b,0],[r,b,lip],.sill)
        face(l,r,bottom,b,lip,.sill,flatDepth:0.012)
        let frame = Surface.trim
        // The same photographed sash surrounds every measured or pitched bay.
        let inset = min(0.038,(r-l)*0.07), at = z+0.026
        face(l,l+inset,b,t,at,frame,flatDepth:at)
        face(r-inset,r,b,t,at,frame,flatDepth:at)
        face(l+inset,r-inset,t-inset,t,at,frame,flatDepth:at)
        face(l+inset,r-inset,b,b+inset,at,frame,flatDepth:at)
        let rail = b+(t-b)*pattern.transom
        let startY = pattern.dividedUpperSash ? rail+0.036 : b
        let bar: Float = pattern.dividedUpperSash ? 0.019 : 0.041
        for i in 1..<pattern.lights {
            let x = l+(r-l)*Float(i)/Float(pattern.lights)
            let a = x-bar, c = x+bar, front = z+0.085
            quad([a,startY,z],[a,startY,front],[a,t,front],[a,t,z],frame)
            quad([c,startY,front],[c,startY,z],[c,t,z],[c,t,front],frame)
            face(a,c,startY,t,front,frame,flatDepth:0.012)
            quad([c,startY,z],[a,startY,z],[a,t,z],[c,t,z],frame)
        }
        if pattern.transom > 0 {
            let top = rail+0.036, bottom = rail-0.036, front = z+0.092
            quad([l,top,front],[r,top,front],[r,top,z],[l,top,z],frame)
            quad([l,bottom,z],[r,bottom,z],[r,bottom,front],[l,bottom,front],frame)
            face(l,r,bottom,top,front,frame,flatDepth:0.024)
            quad([r,bottom,z],[l,bottom,z],[l,top,z],[r,top,z],frame)
        }
    }

    // Rectified photos supply coordinates instead of a uniform pitch.
    // Once converted to metres they go through the same opening builder.
    mutating func measured(_ panels:[PhotoFacade.Detail], side:Int, width:Float, offset:Float,
                           bottom:Float, top:Float, sky:@escaping (Float,Float)->Float) {
        self.offset = offset
        self.sky = sky
        outward = WindowBay.outward(side)
        along = [outward.z,0,-outward.x]
        let style = BuildingPlan.Pattern(plan.lot.kind)
        for (index,panel) in panels.enumerated() where panel.isWindow {
            let r = panel.rect
            let l = (r[0]-0.5)*width, right = (r[2]-0.5)*width
            let b = top-r[3]*(top-bottom), t = top-r[1]*(top-bottom)
            let pitch = right-l, y = (t+b)/2
            let bay = WindowBay(side:side,offset:offset-max(0.15,-panel.depth),center:(l+right)/2,
                                half:pitch/2,sill:b,head:t,floor:b-0.04,ceiling:t+0.04,pitch:pitch,
                                depth:min(offset-0.25,max(1.2,pitch*1.35)),exposure:[sky(l,y),sky(right,y)],
                                display:b < plan.groundTop && t-b > 1.4)
            let lights = min(style.lights,max(1,Int(round(pitch/1.1))))
            var frame = style
            frame.lights = lights
            frame.transom = t-b>1.8 ? 0.62:0
            opening(bay,frame,index:index,projection:panel.projection)
        }
    }

    mutating func add(side: Int, span: Vec, low: Float, upper: Float,
                      ground: Bool, shop: Bool, includeUpper: Bool = true) {
        let width = side%2 == 0 ? span.x : span.y
        offset = (side%2 == 0 ? span.y : span.x)/2
        outward = WindowBay.outward(side)
        along = [outward.z,0,-outward.x]
        guard ground || includeUpper else { return }
        let normal = Vec(outward.x,outward.z)
        sky = HarborVertexAO.wallSamples(field:visibility,center:plan.lot.center+normal*offset,normal:normal,
                                         width:width,bottom:ground ? 0.105 : low,top:includeUpper ? upper : low)
        for floor in plan.floors(side:side,span:span,low:low,upper:upper,ground:ground,
                                 shop:shop,includeUpper:includeUpper,sky:sky) {
            let y0 = floor.bottom, y1 = floor.top
            let b = floor.sill, t = floor.head
            let baseProjections = projections.count
            if plan.traditional && floor.bottom > 3 {
                let course = y1-0.075
                let extent = width/2
                let lip: Float = 0.09
                quad([-extent,course,lip],[extent,course,lip],[extent,y1,lip],[-extent,y1,lip])
                quad([-extent,course,0],[extent,course,0],[extent,course,lip],[-extent,course,lip])
                quad([-extent,y1,lip],[extent,y1,lip],[extent,y1,0],[-extent,y1,0])
                projections.append(.init(low:[-extent,course,0],high:[extent,y1,lip]))
                for bay in floor.windows {
                    let l = bay.center-bay.half-0.13, r = bay.center+bay.half+0.13
                    // Set a raised header across the jambs and turn the
                    // brick courses upright on its face.
                    let h = min(t+0.22,y1-0.02), z: Float = 0.07
                    quad([l,t,z],[r,t,z],[r,h,z],[l,h,z])
                    for i in (uv.count-4)..<uv.count {
                        uv[i] = CGPoint(x:-uv[i].y,y:uv[i].x-CGFloat(extent+y1))
                    }
                    projections.append(.init(low:[l,t,0],high:[r,h,z]))
                    quad([l,t,0],[r,t,0],[r,t,z],[l,t,z])
                    quad([l,h,z],[r,h,z],[r,h,0],[l,h,0])
                    quad([l,t,0],[l,t,z],[l,h,z],[l,h,0])
                    quad([r,t,z],[r,t,0],[r,h,0],[r,h,z])
                }
            }
            face(-width/2,width/2,t,y1)
            var cursor = -width/2
            func lining(_ l:Float,_ r:Float,_ base:Float,_ top:Float,_ shell:inout WindowShell) {
                guard floor.walkIn, r > l, let entry = shell.plan.walkIn else { return }
                // Save the solid in the entry frame. The room uses the same
                // rectangles to build the inner lining and bake visibility.
                let n = WindowBay.outward((side-entry.side+4)%4)
                let u = V(n.z,0,-n.x)
                let a = u*l + n*(shell.offset-floor.skin) + V(0,base,0)
                let b = u*r + n*shell.offset + V(0,top,0)
                let box = HarborAOBox(low:simd_min(a,b),high:simd_max(a,b))
                shell.interiorWalls.append(.init(solid:box,origin:a+u*(r-l),across:u*(l-r)))
            }
            lining(-width/2,width/2,t,y1,&self)
            lining(-width/2,width/2,y0,b,&self)
            for (index,bay) in floor.windows.enumerated() {
                let left = bay.center-bay.half, right = bay.center+bay.half
                face(cursor,left,y0,t)
                lining(cursor,left,b,t,&self)
                let shade = HarborVertexAO.Sill(left:left,right:right,bottom:b-WindowBay.thickness,projection:WindowBay.projection)
                wallGrid(shade.columns,[y0]+shade.rows.filter { $0 > y0 }+[b],sill:shade)
                opening(bay,floor.pattern,index:floor.firstIndex+index,walkIn:floor.walkIn)
                cursor = right
            }
            lining(cursor,width/2,b,t,&self)
            face(cursor,width/2,y0,t)
            projections.removeLast(projections.count-baseProjections)
        }
    }

    func mount(wall: SCNMaterial, near: SCNNode, far: SCNNode) {
        guard !points.isEmpty else { return }
        var sources: [SCNGeometrySource] = [.init(vertices:points),.init(normals:normals),.init(textureCoordinates:uv)]
        sources.append(HarborVertexAO.source(ambient))
        let shell = SCNGeometryElement(indices:masonry,primitiveType:.triangles)
        for (parent,windows,ledges) in [(near,relief,sills),(far,flat,flatSills)] {
            let inserts = SCNGeometryElement(indices:windows,primitiveType:.triangles)
            let stone = SCNGeometryElement(indices:ledges,primitiveType:.triangles)
            let g = SCNGeometry(sources:sources,elements:[shell,inserts,stone])
            g.materials = [wall,ArchitecturePhotos.sash(plan.lot.kind),ArchitecturePhotos.sill]
            let node = SCNNode(geometry:g)
            node.name = "Facade:openings"
            parent.addChildNode(node)
        }
    }
}

/// Only the depth of the window detailing changes with camera range.
private final class FacadeLOD {
    let center: SIMD3<Float>
    let shared = SCNNode(), detail = SCNNode(), distant = SCNNode()
    var close = false
    init(_ lot: Lot, root: SCNNode) {
        shared.name = "Facade:shared"
        detail.name = "Facade:near"
        distant.name = "Facade:far"
        center = [lot.center.x,min(9,lot.height*0.5),lot.center.y]
        detail.isHidden = true
        for group in [shared,distant,detail] {
            group.position = vec(lot.center,0)
            group.simdEulerAngles.y = lot.transform.angle
            root.addChildNode(group)
        }
    }
    func select(for eye: SIMD3<Float>) {
        let delta = eye-center
        let range: Float = close ? 46 : 38
        let next = simd_length_squared(delta) < range*range
        if next != close { close = next; detail.isHidden = !next; distant.isHidden = next }
    }
}

/// A swappable scenery root. Its camera updates never advance simulation.
final class CityScenery: NSObject, WorldRenderer {
    let node = SCNNode()
    private var facadeLOD: [FacadeLOD] = []
    let coast = CoastRenderer()
    private let blockPlants: BlockPlantRenderer
    private let streetProps: StreetPropRenderer

    init(_ world: CityLayout, inspectFlatMesh: ((SCNNode) -> Void)? = nil) {
        blockPlants = BlockPlantRenderer(district:world.district,roads:world.roadCenters,roadWidth:world.roadWidth)
        streetProps = StreetPropRenderer(placements:world.furnishings)
        super.init()
        node.name = "Harbor scenery"
        node.addChildNode(Self.city(world,detail:&facadeLOD,inspectFlatMesh:inspectFlatMesh))
        node.addChildNode(coast.root)
        node.addChildNode(blockPlants.root)
        node.addChildNode(blockPlants.palms)
        node.addChildNode(streetProps.root)
        node.addChildNode(AirfieldRenderer.field())
    }

    func update(forCamera camera: SCNNode!, viewport: CGSize, time: Double) {
        let eye = node.simdConvertPosition(.zero,from:camera)
        for item in facadeLOD { item.select(for:eye) }
        coast.update(eye:eye,time:Float(time))
        blockPlants.select(for:eye)
        streetProps.select(for:eye)
    }
}

extension CityScenery {
    private static let signWoodPhoto = ArchitecturePhotos.require("Games/HarborDistrict/Data/Facades/mercer-door.jpg")

    static func paintedSign(_ rgb: UInt32) -> SCNMaterial {
        let m = material(rgb)
        m.name = "Signs:CC0 painted wood"
        m.diffuse.contents = signWoodPhoto
        // Use the matte inset of the wooden panel, not the door hardware.
        m.diffuse.contentsTransform = SCNMatrix4(simd_float4x4(columns:(
            [0.30,0,0,0],[0,0.12,0,0],[0,0,1,0],[0.35,0.72,0,1])))
        m.diffuse.mipFilter = .linear
        m.multiply.contents = paint(rgb)
        return m
    }

    static func lettering(_ parent: SCNNode, _ words: String, center: SIMD3<Float>,
                          width: Float, height: Float, color: UInt32 = 0xF5DFB0) {
        let text=SCNText(string:words,extrusionDepth:0)
        #if os(macOS)
        text.font=NSFont(name:"HelveticaNeue-CondensedBlack",size:16)
        #else
        text.font=UIFont(name:"HelveticaNeue-CondensedBlack",size:16)
        #endif
        text.flatness=0.25
        text.firstMaterial=material(color)
        let bounds=text.boundingBox
        let min=SIMD3<Float>(bounds.min), max=SIMD3<Float>(bounds.max)
        let span=max-min
        guard span.x>0,span.y>0 else { return }
        let scale=Swift.min(width/span.x,height/span.y)
        let node=SCNNode(geometry:text)
        node.simdScale=SIMD3<Float>(repeating:scale)
        node.simdPosition=center-(min+max)*(scale/2)
        node.castsShadow=false
        parent.addChildNode(node)
    }

}

private extension CityScenery {
    static func plaque(_ root: SCNNode, _ pos: Vec, title: String, subtitle: String,
                       accent: UInt32, yaw: Float = 0) {
        let sign = SCNNode()
        sign.position = vec(pos, 0)
        sign.simdEulerAngles.y = yaw
        let post = material(0x364350)
        for x: Float in [-1.23,1.23] {
            box(sign,[x,1.095,0],[0.12,2.1,0.13],post,round:0.018)
        }
        box(sign,[0,1.92,0],[3.58,1.08,0.13],post,round:0.033)
        let backing = paintedSign(0xB9AA7F)
        for direction: Float in [-1,1] {
            let face = SCNPlane(width:3.47,height:0.97)
            face.firstMaterial = backing
            let surface = SCNNode(geometry:face)
            surface.simdPosition = [0,1.92,direction*0.068]
            surface.simdEulerAngles.y = direction == 1 ? 0 : .pi
            lettering(surface,title,center:[0,0.15,0.005],width:2.99,height:0.28)
            lettering(surface,subtitle,center:[0,-0.23,0.005],width:2.91,height:0.15,color:accent)
            sign.addChildNode(surface)
        }
        root.addChildNode(sign)
    }

}

// MARK: - Shared textured panels

extension CityScenery {
    struct PanelMesh {
        typealias V = SIMD3<Float>
        var points = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint](), colors = [Float]()
        var materials = [SCNMaterial](), triangles = [[UInt32]]()
        var slots = [ObjectIdentifier:Int]()
        var solids = [HarborAOBox]()
        var maxStep: Float = 0.55
        let shade: (V,V) -> Float

        mutating func panel(origin: V, across: V, up: V, material: SCNMaterial) {
            let key=ObjectIdentifier(material)
            let slot: Int
            if let i=slots[key] { slot=i }
            else {
                slot=materials.count
                slots[key]=slot
                materials.append(material)
                triangles.append([])
            }
            let n=simd_normalize(simd_cross(across,up))
            let metric = SurfaceTile.isTiled(material)
            let uAxis = simd_normalize(across), vAxis = simd_normalize(up)
            let columns=max(1,Int(ceil(simd_length(across)/maxStep)))
            let rows=max(1,Int(ceil(simd_length(up)/maxStep)))
            let start=UInt32(points.count), stride=UInt32(columns+1)
            for row in 0...rows {
                let v=Float(row)/Float(rows)
                for col in 0...columns {
                    let u=Float(col)/Float(columns)
                    let p=origin+across*u+up*v
                    points.append(SCNVector3(p)); normals.append(SCNVector3(n))
                    let texel = metric ? Vec(dot(p,uAxis),-dot(p,vAxis)) : Vec(u,1-v)
                    uv.append(CGPoint(x:CGFloat(texel.x),y:CGFloat(texel.y)))
                    colors.append(shade(p,n))
                }
            }
            for row in 0..<rows {
                for col in 0..<columns {
                    let a=start+UInt32(row)*stride+UInt32(col)
                    let b=a+1, c=b+stride, d=a+stride
                    triangles[slot] += [a,b,c,a,c,d]
                }
            }
        }

        mutating func box(center: V, size: V, surfaces: [SCNMaterial],
                          exteriorHalfWidth: Float? = nil) {
            let l=center-size/2, h=center+size/2
            solids.append(HarborAOBox(low:l,high:h))
            let x: V = [size.x,0,0], y: V = [0,size.y,0], z: V = [0,0,size.z]
            panel(origin:[l.x,l.y,h.z],across:x,up:y,material:surfaces[0]) // front
            if h.x < (exteriorHalfWidth ?? .infinity)-0.001 {
                panel(origin:[h.x,l.y,h.z],across:-z,up:y,material:surfaces[1])
            }
            panel(origin:[h.x,l.y,l.z],across:-x,up:y,material:surfaces[2])
            if l.x > -(exteriorHalfWidth ?? .infinity)+0.001 {
                panel(origin:l,across:z,up:y,material:surfaces[3])
            }
            panel(origin:[l.x,h.y,h.z],across:x,up:-z,material:surfaces[4])
            panel(origin:l,across:x,up:z,material:surfaces[5])
        }

        mutating func bakeContacts() {
            guard !solids.isEmpty else { return }
            solids.withUnsafeBufferPointer { boxes in
                for i in points.indices {
                    colors[i] *= HarborContactVisibility(V(points[i]),V(normals[i]),boxes.baseAddress,Int32(boxes.count))
                }
            }
        }

        func node() -> SCNNode {
            let g=SCNGeometry(sources:[.init(vertices:points),.init(normals:normals),.init(textureCoordinates:uv),
                                       HarborVertexAO.source(colors)],
                              elements:triangles.map { SCNGeometryElement(indices:$0,primitiveType:.triangles) })
            g.materials=materials
            return SCNNode(geometry:g)
        }
    }

}

private extension CityScenery {
    /// Business lettering is authored against a stable building placement.
    /// One straight shopfront with the authored walk-in porch. Texture crops
    /// retain the real oak joinery; the scene geometry supplies depth at the
    /// two jambs, the transom, the recessed back wall and the sill.
    static func mercerFrontage(_ mesh: inout PanelMesh, span: Float, low: Float, porch: Porch?,
                               art: MercerFrontageArt) {
        let bottom: Float = 0.105
        let band: Float = porch?.ceiling ?? 2.58
        let wingWidth = span/2-(porch?.halfWidth ?? 0)
        func frontBox(_ at: SIMD3<Float>, _ size: SIMD3<Float>, _ material: SCNMaterial) {
            mesh.box(center:at,size:size,surfaces:Array(repeating:material,count:6))
        }
        func mason(_ at: SIMD3<Float>, _ size: SIMD3<Float>) {
            frontBox(at,size,art.brick)
        }
        // The lintel is flush. No projecting fascia, cloth awning, or duplicated signage.
        mason([0,(band+low)/2,-0.05],[span,low-band,0.12])
        frontBox([0,band+0.048,0.009],[span,0.091,0.135],art.stone)

        func pane(_ texture: SCNMaterial, _ cx: Float, _ base: Float, _ width: Float,
                  _ height: Float, _ depth: Float) {
            mesh.panel(origin:[cx-width/2,base,depth],across:[width,0,0],up:[0,height,0],material:texture)
        }
        func display(_ cx: Float,_ width: Float,_ panel: Float, _ offset: Float) {
            let top = band-0.09
            mason([cx,(band+bottom)/2,-0.12],[width,band-bottom,0.05])
            pane(art.display,cx+offset,bottom+0.16,panel,top-bottom-0.16,-0.085)
            frontBox([cx+offset,bottom+0.14,-0.03],[panel+0.08,0.075,0.18],art.stone)
        }

        if let porch {
            let w = porch.halfWidth, d = porch.depth
            display(-(w+wingWidth/2),wingWidth,wingWidth-0.46,0.08)
            display(w+wingWidth/2,wingWidth,wingWidth-0.82,-0.13)
            for side: Float in [-1,1] {
                mason([side*(w+0.045),(band+bottom)/2,-d/2],[0.09,band-bottom,d])
                frontBox([side*(w+0.08),(band+bottom)/2,-0.005],[0.16,band-bottom,0.12],art.stone)
            }
            frontBox([0,band+0.055,-d/2],[2*w,0.11,d],art.stone)
            mason([0,(band+bottom)/2,-d-0.055],[2*w,band-bottom,0.11])
            frontBox([0,bottom-0.004,-d/2],[2*w,0.008,d],art.stone)
            pane(art.door,-0.18,bottom+0.018,1.30,2.25,-d+0.008)
            frontBox([-0.18,bottom+0.008,-d+0.06],[1.37,0.016,0.12],art.stone)
            pane(art.sign,0,band+0.16,3.55,0.48,0.025)
        } else {
            // The return is mostly masonry with one independent display bay.
            let featureWidth = min(3.35,span*0.36)
            mason([0,(band+bottom)/2,-0.095],[span,band-bottom,0.16])
            pane(art.display,span*0.23,bottom+0.25,featureWidth,band-bottom-0.40,0.004)
            frontBox([span*0.23,bottom+0.22,0.026],[featureWidth+0.12,0.075,0.14],art.stone)
        }
    }

    struct MercerFrontageArt {
        let brick,stone,door,display,sign: SCNMaterial

        init() {
            func texture(_ name: String) -> SCNMaterial {
                let image=ArchitecturePhotos.require("Games/HarborDistrict/Data/Facades/mercer-\(name).jpg")
                let m=material(0xFFFFFF)
                m.diffuse.contents=image
                m.diffuse.mipFilter = .linear
                m.diffuse.maxAnisotropy = 4
                return m
            }
            brick = texture("brick")
            SurfaceTile.apply(to:brick)
            stone = texture("stone")
            door = texture("door")
            display = texture("display")
            sign = CityScenery.paintedSign(0xD5B6A1)
        }
    }

    static func mercerFrontageNode(lot: Lot, span: Vec, low: Float, side: Int,
                                  art: MercerFrontageArt, visibility: HarborVertexAO.WallField) -> SCNNode {
        let outward = side == 0 ? Vec(0,1) : Vec(1,0)
        let tangent = Vec(outward.y,-outward.x)
        let origin = lot.center+outward*(side == 0 ? span.y : span.x)/2
        let porch = side == 0 ? lot.southPorch : nil
        let recess = porch.map {
            HarborVertexAO.Recess(left:-$0.halfWidth,right:$0.halfWidth,bottom:0.105,top:$0.ceiling,depth:$0.depth)
        }
        var mesh = PanelMesh { local,normal in
            let world = origin+tangent*local.x+outward*local.z
            return visibility([world.x,local.y,world.y],outward)
                 * (recess?.visibility(local,normal:normal) ?? 1)
        }
        mercerFrontage(&mesh,span:side == 0 ? span.x : span.y,low:low,porch:porch,art:art)
        let node=mesh.node()
        node.simdPosition = side == 0 ? [0,0,span.y/2] : [span.x/2,0,0]
        node.simdEulerAngles.y = side == 0 ? 0 : .pi/2
        node.name = porch == nil ? "Facade:shop-return" : "Facade:entrance"
        if let porch {
            if let business = lot.business {
                lettering(node,business.title,center:[0,porch.ceiling+0.40,0.029],width:3.05,height:0.19)
            }
        }
        return node
    }

    static func shopSign(_ root: SCNNode, width: Float, color: UInt32, title: String, subtitle: String,
                         cinema: Bool, position: SIMD3<Float>) {
        let sign = SCNPlane(width: CGFloat(width),height: cinema ? 0.97 : 0.79)
        sign.firstMaterial = paintedSign(cinema ? 0xC07678 : color)
        let board = SCNNode(geometry:sign)
        board.simdPosition = position
        lettering(board,title,center:[0,0.09,0.004],width:width-0.44,height:0.28)
        lettering(board,subtitle,center:[0,-0.22,0.004],width:width-0.48,height:0.11)
        root.addChildNode(board)
    }

    static func storefront(_ root: SCNNode, signs: SCNNode, span: Float, color: UInt32,
                           title: String, subtitle: String, cinema: Bool) {
        let backing = paintedSign(0x7B706C)
        let pilaster = paintedSign(cinema ? 0xD2AA78 : 0xB5A896)
        let paintwork = paintedSign(color)
        let display = ArchitecturePhotos.storefrontDetail
        let amber = material(0xFFC189,flat:true)
        let w = min(9.8,span-0.8)
        for x in [-w/2,-w/6,w/6,w/2] {
            box(root,[x,1.45,0.055],[0.20,2.63,0.15],pilaster)
        }
        for x in [-w/3,w/3] {
            box(root,[x+0.38,1.22,-0.36],[cinema ? 0.52 : 0.72,cinema ? 0.76 : 0.21,0.025],display)
        }
        box(root,[0,0.38,0.08],[w,0.33,0.19],paintwork)
        box(root,[0,2.78,0.10],[w,0.27,0.22],backing)
        shopSign(signs,width:w-0.27,color:color,title:title,subtitle:subtitle,
                 cinema:cinema,position:[0,3.05,cinema ? 1.31 : 0.32])
        if cinema {
            box(root,[0,2.78,0.77],[w+0.12,0.27,1.10],backing)
            box(root,[0,3.09,1.22],[w+0.07,0.95,0.13],pilaster)
            for x in stride(from:-w/2+0.24,to:w/2,by:0.36) {
                box(root,[x,2.69,1.24],[0.065,0.055,0.065],amber)
            }
            // Vertical fin, legible from the cross street as well as head-on.
            box(root,[-w/2+0.30,5.04,0.30],[0.82,3.54,0.61],backing)
            let fin = SCNPlane(width:0.65,height:3.34)
            fin.firstMaterial = paintedSign(0xC07678)
            let letters = SCNNode(geometry:fin)
            letters.simdPosition = [-w/2+0.30,5.04,0.612]
            for (i,ch) in "MARINER".enumerated() {
                lettering(letters,String(ch),center:[0,1.23-Float(i)*0.41,0.004],
                          width:0.45,height:0.28)
            }
            signs.addChildNode(letters)
        } else {
            for j in 0..<12 {
                let x = -w/2 + (Float(j)+0.5)*w/12
                let strip = box(root,[x,2.52,0.61],[w/12,0.075,0.93],j%2 == 0 ? paintwork : pilaster)
                strip.simdEulerAngles.x = 0.25
            }
        }
    }

    private static func facades(_ facade: FacadeLOD, trim: SCNNode, plan: BuildingPlan, art: MercerFrontageArt,
                                visibility: HarborVertexAO.WallField) {
        let lot = plan.lot, low = plan.groundTop, upper = plan.podium
        let span = lot.size
        let seed = Int(lot.transform.seed)
        let ledge = ArchitecturePhotos.roofs[lot.style%3]
        let steel = ArchitecturePhotos.steel
        var shell = WindowShell(visibility:visibility,plan:plan)
        let band = plan.hasBand
        let rows = plan.floorCount
        let yStep = (upper-low)/Float(rows)
        for side in 0..<4 {
            let g = SCNNode()
            let faceWidth = side%2 == 0 ? span.x : span.y
            let depth = side%2 == 0 ? span.y : span.x
            let yaw = Float(side)*Float.pi/2
            g.simdPosition = [sin(yaw)*depth*0.5,0,cos(yaw)*depth*0.5]
            g.simdEulerAngles.y = yaw

            let elevation = plan.elevation(side)
            let ground = elevation.ground
            if elevation.entrance {
                let face = mercerFrontageNode(lot:lot,span:span,low:low,side:side,art:art,visibility:visibility)
                facade.detail.addChildNode(face)
                facade.distant.addChildNode(face.clone())
            }
            if let photo = elevation.photo {
                photo.mount(lot:lot,low:low,podium:upper,profile:plan.profile,ambientVisibility:visibility,
                            shared:facade.shared,near:facade.detail,far:facade.distant,shell:&shell)
            }
            if elevation.mural {
                let h = low-0.105, w = min(faceWidth-0.6,h*2.03)
                let paint = SCNPlane(width:CGFloat(w),height:CGFloat(h))
                paint.firstMaterial = ArchitecturePhotos.mural
                let art = SCNNode(geometry:paint)
                art.simdPosition = [0,0.105+h/2,0]
                g.addChildNode(art)
                let margin = (faceWidth-w)/2
                for sign: Float in [-1,1] {
                    box(g,[sign*(w+margin)/2,0.105+h/2,-0.09],[margin,h,0.18],ArchitecturePhotos.wall(for:lot))
                }
            }
            let floors = elevation.upper
            // The floor band, plinth and pilasters share the wall exposure.
            shell.projections = []
            if ground || band {
                let normal = Vec(sin(yaw),cos(yaw))
                let exposure = HarborVertexAO.wallSamples(field:visibility,center:lot.center+normal*depth/2,
                                                          normal:normal,width:faceWidth,bottom:0,top:low)
                var base = PanelMesh(maxStep:0.45) { p,_ in exposure(p.x,p.y) }
                let surfaces = Array(repeating:ledge,count:6)
                if band {
                    let width = faceWidth + (side%2 == 0 ? 0.12 : -0.12)
                    base.box(center:[0,low,0],size:[width,0.16,0.12],
                             surfaces:Array(repeating:ArchitecturePhotos.cornice[lot.style],count:6))
                }
                if ground {
                    base.box(center:[0,0.41,0.045],size:[faceWidth,0.47,0.10],surfaces:surfaces)
                    for x in [-faceWidth/2+0.15,faceWidth/2-0.15] {
                        base.box(center:[x,low*0.5+0.16,0.044],size:[0.25,low-0.30,0.11],surfaces:surfaces)
                    }
                }
                shell.projections = base.solids
                base.solids.append(.init(low:[-faceWidth/2,0.105,-0.16],high:[faceWidth/2,upper,0]))
                base.solids.append(.init(low:[-faceWidth/2,0,0],high:[faceWidth/2,0.105,0.75]))
                base.bakeContacts()
                let node = base.node()
                node.simdTransform = g.simdTransform
                trim.addChildNode(node)
            }
            let balcony = floors && seed%4 == 2 && side == 1 && rows >= 2
            if balcony {
                for floor in [0,min(2,rows-1)] {
                    let level = low+Float(floor)*yStep+yStep*0.2
                    box(g,[0,level,0.30],[3.3,0.10,0.62],steel)
                    box(g,[0,level+0.57,0.57],[3.3,0.057,0.063],steel)
                    for x: Float in [-1.57,-1.03,-0.51,0,0.51,1.03,1.57] {
                        box(g,[x,level+0.29,0.57],[0.041,0.53,0.047],steel)
                    }
                }
            }
            let shop = elevation.shop
            if shop, let business = lot.business {
                // Preserve each sign's local frame. SceneKit drops the board
                // translation on nested SCNText when flattening the storefront.
                let signs = SCNNode()
                signs.name = "Facade:signs"
                signs.simdTransform = g.simdTransform
                storefront(g,signs:signs,span:faceWidth,color:business.color,title:business.title,
                           subtitle:business.subtitle,cinema:business.cinema ?? false)
                facade.shared.addChildNode(signs)
            }
            shell.add(side:side,span:span,low:low,upper:upper,
                      ground:ground,shop:shop,includeUpper:floors)
            if upper < lot.height {
                shell.projections = []
                shell.add(side:side,span:plan.crown,low:upper,upper:lot.height,
                          ground:false,shop:false)
            }
            guard !g.childNodes.isEmpty else { continue }
            if lot.arc != nil {
                facade.shared.addChildNode(g)
                continue
            }
            // Flatten the façade in its own local frame before mounting it.
            // Flattening a parent of several transformed faces loses their bounds
            // on the tvOS/macOS SceneKit path.
            let transform = g.simdTransform
            g.simdTransform = matrix_identity_float4x4
            let baked = g.flattenedClone()
            baked.simdTransform = transform
            // Keep projecting signs, awnings and balconies in the silhouette.
            facade.shared.addChildNode(baked)
        }
        if let room = plan.walkIn {
            var renderer = RoomRenderer()
            facade.shared.addChildNode(renderer.build(room,visibility:visibility,walls:shell.interiorWalls,rooms:&shell.rooms))
        }
        shell.rooms.mount(shared:facade.shared,near:facade.detail)
        shell.mount(wall:ArchitecturePhotos.wall(for:lot),near:facade.detail,far:facade.distant)
    }

    static func roofSignature(_ node: SCNNode, size: Vec, height h: Float, seed: Int, trim: SCNMaterial,
                              roof: SCNMaterial, steel: SCNMaterial) {
        switch seed%5 {
        case 0:
            // Art-deco terraces: the main volume remains within the authored footprint.
            box(node,[0,h+0.21,0],[size.x*0.68,0.52,size.y*0.68],trim)
            box(node,[0,h+0.70,0],[size.x*0.44,0.52,size.y*0.49],roof)
            box(node,[0,h+1.41,0],[0.21,1.50,0.21],steel)
        case 1:
            for x: Float in [-0.28,0.29] {
                let stackX = size.x*x
                box(node,[stackX,h+0.62,-size.y*0.23],[1.04,1.08,0.85],trim)
                box(node,[stackX,h+1.14,-size.y*0.23],[1.22,0.13,0.99],roof)
            }
        case 2:
            box(node,[-size.x*0.19,h+0.46,0.21*size.y],[2.65,0.71,2.21],steel)
            box(node,[-size.x*0.19,h+0.83,0.21*size.y],[2.78,0.10,2.35],roof)
        case 3:
            let radius: CGFloat = 0.84
            let tank = SCNCylinder(radius:radius,height:1.55)
            tank.radialSegmentCount = 8
            SurfaceTile.cover(tank,with:trim)
            let vessel = SCNNode(geometry:tank)
            vessel.simdPosition = [size.x*0.19,h+1.41,-size.y*0.21]
            node.addChildNode(vessel)
            for dx: Float in [-0.54,0.54] { for dz: Float in [-0.54,0.54] {
                box(node,[size.x*0.19+dx,h+0.42,-size.y*0.21+dz],[0.13,0.84,0.13],steel)
            }}
        default:
            if h < 18 { // Sawtooth profile, cut from three inexpensive wedges.
                for x: Float in [-0.27,0,0.27] {
                    let ridge = box(node,[x*size.x,h+0.42,0],[size.x*0.25,0.43,size.y*0.92],trim)
                    ridge.simdEulerAngles.z = -0.22
                }
            }
        }
    }

    static func city(_ w: CityLayout, detail lod: inout [FacadeLOD], inspectFlatMesh: ((SCNNode)->Void)?) -> SCNNode {
        let root = SCNNode()
        let asphalt = StreetBlockRenderer.cityAsphalt(extent:w.extent)
        let earth = SCNPlane(width: CGFloat(w.extent*2), height: CGFloat(w.extent*2))
        earth.firstMaterial = asphalt
        let bed = SCNNode(geometry: earth)
        bed.simdEulerAngles.x = -.pi/2
        root.addChildNode(bed)

        let cement = StreetBlockRenderer.concrete
        let curb = StreetBlockRenderer.curb
        let band = material(0x797A76)
        let grating = material(0x454D51)
        let poles = material(0x46525C)
        let bulb = material(0xFFE0A4, flat: true)
        let barrel = material(0x516D66)
        let roofs = ArchitecturePhotos.roofs
        let cornice = ArchitecturePhotos.cornice
        let steel = ArchitecturePhotos.steel
        let roads = w.roadCenters.sorted()
        let halfRoad = w.roadWidth/2

        // Assemble each block as a static batch, and leave vehicles and pedestrians separate.
        for ix in 0..<max(0,roads.count-1) {
            for iz in 0..<max(0,roads.count-1) {
                let a = roads[ix] + halfRoad
                let b = roads[ix+1] - halfRoad
                let c = roads[iz] + halfRoad
                let d = roads[iz+1] - halfRoad
                let z = (c+d)/2
                let xSpan = b-a, zSpan = d-c
                guard xSpan > 0 && zSpan > 0 else { continue }
                let block = SCNNode()
                let pavement = HarborPavement(low:Vec(a,c),high:Vec(b,d))
                let authored = w.district.block(column:ix,row:iz)
                let radius = HarborPavement.radius
                if let authored {
                    let sides = Set(HarborStreetSide.allCases.filter { w.district.owns(authored,side:$0) })
                    let corners = Set(HarborStreetCorner.allCases.filter { w.district.owns(authored,corner:$0) })
                    let transitions = Dictionary(uniqueKeysWithValues: corners.map {
                        ($0,w.district.legacyArms(at:authored.junction($0)))
                    })
                    switch authored.surface {
                    case .merchant:
                        root.addChildNode(StreetBlockRenderer.make(low:authored.low,high:authored.high,roadWidth:w.roadWidth,
                                                                  ownedSides:sides,ownedCorners:corners,legacyArms:transitions,
                                                                  occluders:w.lots))
                    }
                } else {
                    let nearby = HarborVertexAO.nearby(w.lots,low:Vec(a,c),high:Vec(b,d))
                    let paving = pavement.geometry(cement:cement,curb:curb,lots:nearby)
                    let floor = SCNNode(geometry:paving)
                    floor.name = "StreetBlock:paving-and-curb"
                    floor.castsShadow = false
                    root.addChildNode(floor)
                    for xx in [a+1.08,b-1.08] {
                        for zz in stride(from: c+radius+1.4, to: d-radius, by: 2.8) {
                            box(block,[xx,0.105,zz],[1.84,0.003,0.024],band)
                        }
                    }
                    for zz in [c+1.08,d-1.08] {
                        for xx in stride(from: a+radius+1.4, to: b-radius, by: 2.8) {
                            box(block,[xx,0.105,zz],[0.024,0.003,1.84],band)
                        }
                    }
                }
                for (j,p) in [Vec(a+0.47,c+radius+2),Vec(b-0.47,d-radius-2)].enumerated() {
                    if distance(p,HarborCircle.market.center) < 12 { continue }
                    let direction: Float = j == 0 ? -1 : 1
                    box(block,[p.x,1.84,p.y],[0.11,3.54,0.11],poles)
                    box(block,[p.x+direction*0.49,3.58,p.y],[0.98,0.095,0.103],poles,round:0.02)
                    box(block,[p.x+direction*0.96,3.54,p.y],[0.31,0.14,0.24],poles,round:0.045)
                    box(block,[p.x+direction*0.96,3.46,p.y],[0.20,0.022,0.15],bulb,round:0.009)
                    if authored == nil { box(block,[p.x,0.105,p.y-direction*1.65],[0.48,0.012,0.66],grating) }
                }
                if ix == 1 || ix == 2 {
                    let streetX = ix == 1 ? b : a
                    let inward:Float = ix == 1 ? -1 : 1
                    let planterX = streetX+1.45*inward
                    // Bench, litter bin and kerb inlet visually punctuate the otherwise long pavement.
                    let rail = material(0x34494E)
                    let slats = material(0x906B49)
                    let benchZ = z-2.7
                    for dz:Float in [-0.62,0.62] {
                        box(block,[planterX,0.36,benchZ+dz],[0.39,0.48,0.088],rail)
                    }
                    box(block,[planterX,0.62,benchZ],[0.49,0.075,1.57],slats)
                    box(block,[planterX+0.20*inward,0.86,benchZ],[0.067,0.17,1.57],slats)
                    box(block,[streetX+0.75*inward,0.46,z+4.0],[0.48,0.68,0.48],barrel,round:0.07)
                    if authored == nil { box(block,[streetX+0.20*inward,0.109,z+2.1],[0.34,0.015,0.54],grating) }
                }
                root.addChildNode(block.flattenedClone())
            }
        }
        if roads.contains(0) && roads.contains(48) {
            let plaza = SCNNode()
            let stone = material(0xA6A09A)
            let joints = material(0x938C84)
            box(plaza,[24,0.111,-33],[29.5,0.012,15.2],stone)
            for x in stride(from: 10.25 as Float,to: 39,by: 2.8) {
                box(plaza,[x,0.118,-33],[0.026,0.004,15.2],joints)
            }
            for z in stride(from: -39 as Float,to: -26,by: 2.8) {
                box(plaza,[24,0.118,z],[29.5,0.004,0.026],joints)
            }
            root.addChildNode(plaza.flattenedClone())
            plaque(root,Vec(8.7,-35),title:"SAFEHOUSE",subtitle:"PORTLAND  ·  06",accent:0xF7C978,yaw:.pi/2)
            plaque(root,Vec(39.1,-40.2),title:"LUIGI’S",subtitle:"SEX CLUB SEVEN",accent:0xEDA8D3,yaw:-.pi/4)
            plaque(root,Vec(57.7,-90.1),title:"SWEENEY CLINIC",subtitle:"PORTLAND VIEW",accent:0x7CE1C9,yaw:.pi)
        }
        root.addChildNode(StreetBlockRenderer.details(w))

        let catalog = PhotoFacade.load(placements:w.lots)
        let mercer = MercerFrontageArt()
        for l in w.lots {
            let seed = Int(l.transform.seed)
            let style = l.style
            let building = SCNNode()
            let plan = BuildingPlan(l,catalog:catalog)
            let height = plan.height, podium = plan.podium, upperSize = plan.upperSize, crown = plan.crown
            let visibility = HarborVertexAO.wallField(for:w.lots,owner:l)
            if plan.stepped {
                box(building,[0,podium,0],[upperSize.x+0.14,0.20,upperSize.y+0.14],cornice[style])
            }

            box(building,[0,height,0],[crown.x+0.25,0.35,crown.y+0.25],roofs[style%3])
            for step: Float in [-1,1] {
                box(building,[0,height+0.28,step*(crown.y/2-0.135)],[crown.x+0.17,0.29,0.19],cornice[style])
                box(building,[step*(crown.x/2-0.135),height+0.28,0],[0.19,0.29,crown.y-0.08],cornice[style])
            }
            roofSignature(building,size:crown,height:height,seed:seed,trim:cornice[style],roof:roofs[style%3],steel:steel)
            if l.business?.cinema == true {
                box(building,[0,height+0.63,0],[l.size.x*0.57,0.63,l.size.y*0.47],cornice[style])
                box(building,[0,height+0.99,0],[l.size.x*0.59,0.14,l.size.y*0.49],roofs[style%3])
            }
            let facade = FacadeLOD(l,root:root)
            facades(facade,trim:building,plan:plan,art:mercer,visibility:visibility)
            facade.shared.addChildNode(l.arc == nil ? building.flattenedClone() : building)
            if let arc = l.arc {
                if let inspectFlatMesh {
                    for group in [facade.shared,facade.detail,facade.distant] {
                        group.childNodes.forEach(inspectFlatMesh)
                    }
                }
                let rounded = RoundedFacade(arc)
                rounded.apply(to:facade.shared)
                rounded.apply(to:facade.detail,distant:facade.distant)
            }
            lod.append(facade)
        }
        return root
    }
}

private extension CGRect {
    init(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        self.init(x:x,y:y,width:w,height:h)
    }
}
