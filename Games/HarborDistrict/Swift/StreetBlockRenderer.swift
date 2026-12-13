import Foundation
import SceneKit
import CoreGraphics
import ImageIO
import simd

/// Static visibility, sampled when the block mesh is assembled. This is a
/// bounded approximation to sky occlusion, not a directional shadow map.
enum HarborVertexAO {
    static let reach: Float = 8

    // Midpoints avoid axis-parallel rays. Integrate the elevation arc
    // analytically for each azimuth, clipping it to the local AO sphere.
    private static let reciprocalRays: [Vec] = (0..<32).map { i in
        let a = (Float(i)+0.5)*Float.pi/16
        return Vec(1/cos(a),1/sin(a))
    }

    static func field(for lots: [Lot], excluding owner: Lot? = nil) -> (SIMD3<Float>) -> Float {
        // Only the exterior silhouette matters here. Keep the raised porch
        // and its side walls separate so daylight reaches under the lintel.
        let obstacles = lots.filter { $0 != owner }.flatMap { lot -> [BuildingSolid] in
            if lot.southPorch != nil || lot.arc != nil { return lot.solids }
            return [BuildingSolid(placementID:lot.placementID,lower:lot.lower,upper:lot.upper,
                                  base:0,height:lot.height)]
        }
        let radius2 = reach*reach
        return { point in
            let p = Vec(point.x,point.z)
            let local = obstacles.filter {
                $0.height > point.y && simd_length_squared(p-simd_clamp(p,$0.lower,$0.upper)) < radius2
            }
            guard !local.isEmpty else { return 1 }
            var blocked: Float = 0
            for inverse in reciprocalRays {
                var horizon: Float = 0
                var soffit: Float = 0, underside: Float = 1
                for box in local {
                    let a = (box.lower-p)*inverse, b = (box.upper-p)*inverse
                    let near = max(0,simd_reduce_max(simd_min(a,b)))
                    let far = simd_reduce_min(simd_max(a,b))
                    guard far > near, near < reach else { continue }
                    // Cosine-weighted solid angle from horizontal to elevation
                    // theta is sin²(theta). Overlapping walls share a horizon.
                    let h = box.height-point.y, d2 = near*near
                    let top = min(h*h/(h*h+d2),1-d2/radius2)
                    let base = box.base-point.y
                    if base <= 0 {
                        horizon = max(horizon,top)
                    } else if base < reach {
                        let bottom = max(base*base/(base*base+far*far),base*base/radius2)
                        if top > bottom {
                            soffit = max(soffit,top)
                            underside = min(underside,bottom)
                        }
                    }
                }
                blocked += horizon + max(0,soffit-max(horizon,underside))
            }
            // Match the diffuse bounce floor of the vertical receivers.
            return 1-0.895*blocked/Float(reciprocalRays.count)
        }
    }

    static let wallReach: Float = 28
    private static let skyDirections: [(Float,Float)] = (-7...7).map {
        let azimuth = Float($0) * .pi / 16
        return (cos(azimuth),sin(azimuth))
    }
    private static let skyWeight = skyDirections.reduce(Float(0)) { $0+$1.0 }

    /// The sky seen by a vertical face. Integrate the visible part of each
    /// outward azimuth's elevation arc, weighted by incidence. Unlike ground
    /// AO, a building behind the wall contributes nothing.
    static func wallField(for lots: [Lot], owner: Lot) -> WallField {
        let neighbors = nearby(lots,low:owner.lower-1,high:owner.upper+1,range:wallReach)
            .filter { $0 != owner }.flatMap { $0.solids }
        return WallField(owner:owner,neighbors:neighbors)
    }

    struct WallField {
        let owner: Lot
        let neighbors: [BuildingSolid]

        func callAsFunction(_ point: SIMD3<Float>, _ normal: Vec) -> Float {
            column(at:Vec(point.x,point.z),normal:normal)(point.y)
        }

        // Mesh builders sample in the unrotated lot frame. The occluders
        // live in world space, including those on neighboring blocks.
        func column(at point: Vec, normal localNormal: Vec) -> (Float) -> Float {
            let local = point-owner.center
            let arc = owner.arc
            let n: Vec
            if let arc {
                let tangent = Vec(localNormal.y,-localNormal.x)
                let d = arc.bend(local+0.01*tangent)-arc.bend(local-0.01*tangent)
                n = simd_normalize(Vec(-d.y,d.x))
            } else {
                n = localNormal
            }
            let normal = owner.transform.rotate(n)
            let offset = owner.transform.rotate(arc?.bend(local) ?? local)
            let origin = owner.center + offset + normal*0.02
            let tangent = Vec(normal.y,-normal.x)
            // The horizontal ray intersections are identical on every floor.
            struct Hit {
                let top, base, distance, end, fade: Float
            }
            var arcs = [[Hit]]()
            for (weight,side) in skyDirections {
                let ray = normal*weight+tangent*side
                var hits = [Hit]()
                for solid in neighbors {
                    var enter: Float = 0, exit = wallReach
                    for axis in 0..<2 {
                        let p = origin[axis], v = ray[axis]
                        let lo = solid.lower[axis], hi = solid.upper[axis]
                        if abs(v) < 0.0001 {
                            if p < lo || p > hi { exit = -1; break }
                        } else {
                            let a=(lo-p)/v, b=(hi-p)/v
                            enter=max(enter,min(a,b)); exit=min(exit,max(a,b))
                            if exit < enter { break }
                        }
                    }
                    guard exit > enter else { continue }
                    // Smoothly retire distant blockers to keep the horizon
                    // stable near the limited neighborhood boundary.
                    let fade = min(1,(wallReach-enter)/16)
                    hits.append(Hit(top:solid.height,base:solid.base,distance:max(0.10,enter),
                                    end:max(0.10,exit),fade:fade))
                }
                arcs.append(hits)
            }
            return { y in
                var sky: Float = 0
                for (i,hits) in arcs.enumerated() {
                    var slope: Float = 0
                    for hit in hits where hit.top > y {
                        // A suspended porch band leaves a slot below it.
                        let ratio = (hit.top-y)/hit.distance
                        let clearance = max(0,hit.base-y)/hit.end
                        slope = max(slope,(ratio-clearance)*hit.fade)
                    }
                    // Integrate cos²(elevation) for a vertical diffuse receiver.
                    sky += skyDirections[i].0 * (1-(atan(slope)+slope/(1+slope*slope))*2/Float.pi)
                }
                // Indirect bounce keeps the darkest alleys readable.
                return 0.105 + 0.895 * max(0,min(1,sky/skyWeight))
            }
        }
    }

    /// Sample the horizon once per metre on the facade plane. Recesses,
    /// glazing and projecting trim share this exposure and add local AO.
    static func wallSamples(field: WallField, center: Vec, normal: Vec, width: Float,
                            bottom: Float, top: Float) -> (Float,Float) -> Float {
        let tangent = Vec(normal.y,-normal.x)
        let nx = max(1,Int(ceil(width))), ny = max(1,Int(ceil(top-bottom)))
        let step = Vec(width,top-bottom)/Vec(Float(nx),Float(ny))
        var samples = [Float]()
        samples.reserveCapacity((nx+1)*(ny+1))
        for i in 0...nx {
            let p = center+tangent*(Float(i)*step.x-width/2)
            let column = field.column(at:p,normal:normal)
            for j in 0...ny { samples.append(column(bottom+Float(j)*step.y)) }
        }
        return { x,y in
            let f = simd_clamp(Vec(x+width/2,y-bottom)/step,.zero,Vec(Float(nx),Float(ny)))
            let i = min(Int(f.x),nx-1), j = min(Int(f.y),ny-1)
            let u = f.x-Float(i), v = f.y-Float(j)
            let a = i*(ny+1)+j, b = a+ny+1
            let lo = samples[a]+v*(samples[a+1]-samples[a])
            let hi = samples[b]+v*(samples[b+1]-samples[b])
            return lo+u*(hi-lo)
        }
    }

    /// One rectangular opening, expressed in the face's local frame.
    /// A ray sees outside only where it crosses the opening in the front plane.
    /// This handles window reveals and a walk-in vestibule the same way.
    struct Recess {
        let left, right, bottom, top, depth: Float
        private static let hemisphere: [SIMD3<Float>] = (0..<64).map {
            let t = (Float($0)+0.5)/64
            let azimuth = Float($0)*2.39996323
            return [sqrt(t)*cos(azimuth),sqrt(t)*sin(azimuth),sqrt(1-t)]
        }

        func visibility(_ p: SIMD3<Float>, normal: SIMD3<Float>) -> Float {
            let tolerance: Float = 0.015
            guard p.z < -0.008, p.z >= -depth-tolerance,
                  p.x >= left-tolerance, p.x <= right+tolerance,
                  p.y >= bottom-tolerance, p.y <= top+tolerance else { return 1 }
            let n = simd_normalize(normal)
            let guide: SIMD3<Float> = abs(n.z) < 0.9 ? [0,0,1] : [1,0,0]
            let a = simd_normalize(simd_cross(guide,n)), b = simd_cross(n,a)
            var seen: Float = 0, incident: Float = 0
            for sample in Self.hemisphere {
                let ray = a*sample.x+b*sample.y+n*sample.z
                let weight: Float = ray.y >= 0 ? 1 : 0.24 // ground bounce
                incident += weight
                guard ray.z > 0.0001 else { continue }
                let q = p+ray*(-p.z/ray.z)
                if q.x >= left-tolerance && q.x <= right+tolerance &&
                    q.y >= bottom-tolerance && q.y <= top+tolerance {
                    seen += weight
                }
            }
            return 0.16+0.84*seen/incident
        }
    }

    /// Local contact shade in wall metres. The underside blocks most sky at
    /// the junction and progressively less below it and near either end.
    struct Sill {
        let left, right, bottom, projection: Float

        var reach: Float { 1.6 * projection }
        var feather: Float { min(projection*0.65,(right-left)*0.25) }
        var columns: [Float] { [left,left+feather,right-feather,right] }
        var rows: [Float] { [bottom-reach,bottom-reach*0.32,bottom] }

        func visibility(x: Float, y: Float) -> Float {
            let across = clamp(min(x-left,right-x)/feather,0,1)
            let near = clamp(1-(bottom-y)/reach,0,1)
            return 1-0.60*across*near*near
        }

        static func underside(depth: Float, projection: Float) -> Float {
            0.46+0.40*clamp(depth/projection,0,1)
        }
    }

    static func source(_ visibility: [Float]) -> SCNGeometrySource {
        let colors = visibility.map { SIMD4<Float>($0,$0,$0,1) }
        let bytes = colors.withUnsafeBufferPointer { Data(buffer:$0) }
        return SCNGeometrySource(data:bytes,semantic:.color,vectorCount:colors.count,
                                 usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,
                                 dataOffset:0,dataStride:MemoryLayout<SIMD4<Float>>.stride)
    }

    static func nearby(_ lots: [Lot], low: Vec, high: Vec, range: Float = reach) -> [Lot] {
        lots.filter {
            $0.upper.x >= low.x-range && $0.lower.x <= high.x+range &&
            $0.upper.y >= low.y-range && $0.lower.y <= high.y+range
        }
    }
}

/// Authored surface art for one district tile. This layer has no collision.
enum StreetBlockRenderer {
    private struct Batch {
        var positions = [SCNVector3]()
        var normals = [SCNVector3]()
        var uv = [CGPoint]()
        var maskUV = [CGPoint]()
        var indices = [UInt32]()

        mutating func quad(_ center: Vec, across: Vec, along: Vec,
                           y: Float, worldUV: Bool = false, fade: Bool = false) {
            let first = UInt32(positions.count)
            // Preserve the full decal/mask UV range across subdivisions.
            let maxStep: Float = 2
            let nx = worldUV ? max(1,Int(ceil(length(across)*2/maxStep))) : 1
            let nz = worldUV ? max(1,Int(ceil(length(along)*2/maxStep))) : 1
            for j in 0...nz {
                let v=Float(j)/Float(nz)
                for i in 0...nx {
                    let u=Float(i)/Float(nx)
                    let p=center+(2*u-1)*across+(2*v-1)*along
                    positions.append(SCNVector3(p.x,y,p.y))
                    normals.append(SCNVector3(0,1,0))
                    uv.append(worldUV ? CGPoint(x:CGFloat(p.x),y:CGFloat(p.y)) :
                                        CGPoint(x:CGFloat(u),y:CGFloat(v)))
                    if fade { maskUV.append(CGPoint(x:CGFloat(v),y:0.5)) }
                }
            }
            let positive = across.x*along.y-across.y*along.x > 0
            let row = UInt32(nx+1)
            for j in 0..<nz {
                for i in 0..<nx {
                    let a = first+UInt32(j)*row+UInt32(i)
                    let b = a+1, c = b+row, d = a+row
                    indices += positive ? [a,c,b,a,d,c] : [a,b,c,a,c,d]
                }
            }
        }

        func node(_ mat: SCNMaterial, label: String, order: Int, visibility: (SIMD3<Float>) -> Float) -> SCNNode? {
            guard !positions.isEmpty else { return nil }
            var sources: [SCNGeometrySource] = [.init(vertices:positions),.init(normals:normals),
                                                .init(textureCoordinates:uv)]
            if !maskUV.isEmpty { sources.append(.init(textureCoordinates:maskUV)) }
            sources.append(HarborVertexAO.source(positions.map { visibility(SIMD3<Float>($0)) }))
            let geo = SCNGeometry(sources:sources,
                                  elements:[SCNGeometryElement(indices:indices,primitiveType:.triangles)])
            geo.firstMaterial=mat
            let node=SCNNode(geometry:geo)
            node.name=label
            node.renderingOrder=order
            node.castsShadow=false
            return node
        }
    }

    private static let rootPaths: [URL] = {
        let path = "Games/HarborDistrict/Data/StreetBlock"
        return [Bundle.main.resourceURL,URL(fileURLWithPath:FileManager.default.currentDirectoryPath)]
            .compactMap { $0?.appendingPathComponent(path,isDirectory:true) }
    }()

    private static func material(_ name: String, file: String, sizing: (Float,Float)? = nil,
                                 transparent: Bool = false) -> SCNMaterial {
        let mat=SCNMaterial()
        mat.name="StreetBlock:" + name
        mat.lightingModel = .lambert
        let image=rootPaths.lazy.compactMap { url -> CGImage? in
            guard let src=CGImageSourceCreateWithURL(url.appendingPathComponent(file) as CFURL,nil)
            else { return nil }
            return CGImageSourceCreateImageAtIndex(src,0,nil)
        }.first
        guard let image else { fatalError("Missing required street photo or decal: \(file)") }
        mat.diffuse.contents = image
        mat.diffuse.minificationFilter = .linear
        mat.diffuse.magnificationFilter = .linear
        mat.diffuse.mipFilter = .linear
        mat.diffuse.maxAnisotropy = 8
        if let (u,v)=sizing {
            mat.diffuse.wrapS = .repeat
            mat.diffuse.wrapT = .repeat
            mat.diffuse.contentsTransform=SCNMatrix4(simd_float4x4(diagonal:SIMD4<Float>(1/u,1/v,1,1)))
        }
        if transparent {
            mat.blendMode = .alpha
            mat.transparencyMode = .aOne
            mat.readsFromDepthBuffer=true
            mat.writesToDepthBuffer=false
        }
        return mat
    }

    private static let repeatMetres = Float(ArchitecturePhotos.tilePixels)/ArchitecturePhotos.texelsPerMetre
    private static let aggregate = ArchitecturePhotos.require("Games/HarborDistrict/Data/Architecture/concrete_floor_02.jpg",
                                                             tilePixels:ArchitecturePhotos.tilePixels)

    // Both the city bed and authored road overlays sample the same weather
    // field. Grade the diffuse reflectance before the scene applies light.
    private static func roadMaterial(fade: Bool = false) -> SCNMaterial {
        let mat = material(fade ? "asphalt-fade" : "asphalt",file:"asphalt.jpg",
                           sizing:(repeatMetres,repeatMetres),transparent:fade)
        let centers = HarborDistrictDefinition.centers
        let circle = HarborCircle.market
        let detail = SCNMaterialProperty(contents:aggregate)
        detail.mipFilter = .linear
        mat.setValue(detail,forKey:"aggregate")
        mat.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> aggregate;
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        float2 uv = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);
        float broad = aggregate.sample(tiled,uv/17.3).g;
        float fine = aggregate.sample(tiled,p.yx/5.73).g;
        float wear = smoothstep(0.065,0.29,0.65*broad+0.35*fine);
        float grid = \(centers[1]-centers[0]);
        float2 nearest = clamp(round(p/grid)*grid,float2(\(centers.first!)),float2(\(centers.last!)));
        float2 d = abs(p-nearest);
        float across = min(d.x,d.y), along = max(d.x,d.y);
        float halfRoad = \(HarborDistrictDefinition.streetWidth/2);
        float2 island = float2(\(circle.center.x),\(circle.center.y));
        float radius = all(nearest==island) ? \(circle.curbRadius) : \(HarborPavement.radius);
        float gutter = length(max(halfRoad+radius-d,float2(0.0)))-radius;
        float radial = distance(p,island);
        gutter = min(gutter,radial-\(circle.island));
        float grit = 1.0-smoothstep(0.0,0.47+wear*0.65,gutter);
        float track = abs(abs(across-\(HarborDistrictDefinition.laneOffset))-0.78);
        float traffic = (1.0-smoothstep(0.04,0.52,track))*smoothstep(halfRoad,halfRoad+5.0,along);
        traffic = max(traffic,1.0-smoothstep(0.02,0.57,abs(abs(radial-7.9)-0.78)));
        float grain = smoothstep(0.08,0.32,fine);
        float grade = (0.88+0.32*wear+0.14*grain)*(1.0-traffic*(0.09+0.19*grain));
        float3 tint = mix(float3(3.90,4.35,4.55),float3(2.84,2.67,2.32),grit*(1.0-0.6*grain));
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,float3(0.056),0.23)*grade*tint;
        """]
        return mat
    }

    private static let asphalt = roadMaterial()
    static func cityAsphalt(extent: Float) -> SCNMaterial {
        // SCNPlane has 0...1 UVs, unlike street meshes authored in metres.
        let mat = asphalt.copy() as! SCNMaterial
        let repeats = 2*extent/repeatMetres
        mat.diffuse.contentsTransform = SCNMatrix4(simd_float4x4(diagonal:[repeats,repeats,1,1]))
        return mat
    }
    private static let asphaltFade: SCNMaterial = {
        let mat=roadMaterial(fade:true)
        // The second UV set follows the outward direction. A smooth alpha
        // profile mixes with the existing road without changing either UV grid.
        let width=64
        let context=CGContext(data:nil,width:width,height:1,bitsPerComponent:8,
                              bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        if let context {
            for i in 0..<width {
                let t=CGFloat(i)/CGFloat(width-1)
                let alpha=1-t*t*(3-2*t)
                context.setFillColor(red:1,green:1,blue:1,alpha:alpha)
                context.fill(CGRect(x:i,y:0,width:1,height:1))
            }
            mat.transparent.contents=context.makeImage()
        }
        mat.transparent.mappingChannel=1
        mat.transparent.magnificationFilter = .linear
        mat.transparent.minificationFilter = .linear
        return mat
    }()
    static let concrete=material("paving",file:"pavement.jpg",sizing:(3.78,3.78))
    static let curb=material("curb",file:"curb.jpg",sizing:(1.35,0.49))
    private static let whitePaint=material("ivory-worn-marking",file:"white.png",transparent:true)
    private static let yellowPaint=material("yellow-worn-marking",file:"yellow.png",transparent:true)
    private static let dustStamp=material("gutter-grit",file:"dust.png",transparent:true)
    // The local mask supplies broken edges. Sample the infill in metres so
    // narrow trench repairs and wide resurfaced panels keep the same grain.
    private static let repairStamp: SCNMaterial = {
        let m = material("asphalt-repair",file:"repair.png",transparent:true)
        let stone = SCNMaterialProperty(contents:aggregate)
        stone.mipFilter = .linear
        m.setValue(stone,forKey:"stone")
        m.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> stone;
        #pragma transparent
        #pragma body
        constexpr sampler tile(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        float grain = stone.sample(tile,p.yx/2.0).g;
        float blotch = stone.sample(tile,p/8.31).g;
        float2 q = abs(_surface.diffuseTexcoord*2.0-1.0);
        float aged = 1.0-smoothstep(0.10,0.22,blotch);
        float edge = mix(max(q.x,q.y),length(q),0.38*aged)
                   + (0.18+0.20*aged)*(grain-0.18)+0.25*(blotch-0.18);
        float band = abs(edge-0.83);
        float seal = (1.0-smoothstep(0.012,0.052,band))*smoothstep(0.055,0.22,blotch);
        float fill = 0.093+0.29*grain+0.19*blotch;
        _surface.diffuse.a = (1.0-smoothstep(0.86,0.99,edge))*
                             saturate(0.32+0.68*_surface.diffuse.a+0.38*seal);
        _surface.diffuse.rgb = float3(0.95,1.0,1.03)*fill*(1.0-0.48*seal)*_surface.diffuse.a;
        """]
        return m
    }()
    private static let drains=material("iron-drain",file:"drain.png",transparent:true)

    /// Each grid span owns its repairs, drains and grime. Authored crossings
    /// retain their own stop bars and paint layout.
    static func details(_ city: CityLayout) -> SCNNode {
        let root = SCNNode()
        root.name = "StreetBlock:district"
        var white = Batch(), yellow = Batch(), dust = Batch(), patches = Batch(), drainsBatch = Batch()
        let roads = city.roadCenters, half = city.roadWidth/2
        let circle = HarborCircle.market
        for (line,r) in roads.enumerated() {
            for span in 0..<(roads.count-1) {
                for axis: HarborDistrictDefinition.Street.Axis in [.northSouth,.eastWest] {
                    let ns = axis == .northSouth
                    let along = ns ? Vec(0,1) : Vec(1,0)
                    let across = Vec(along.y,along.x)
                    let origin = across*r
                    let street = HarborDistrictDefinition.Street(axis:axis,line:line,span:span)
                    let seed = UInt64(line*256+span*2+(ns ? 1 : 0))
                    var rng = SceneryRandom(seed)
                    func point(_ d: Float, _ lateral: Float = 0) -> Vec {
                        origin+along*d+across*lateral
                    }
                    func inset(_ d: Float) -> Float {
                        half+(point(d) == circle.center ? 7.5 : HarborPavement.radius)
                    }
                    let start = roads[span]+inset(roads[span])
                    let end = roads[span+1]-inset(roads[span+1])
                    let length = end-start
                    let paint = city.district.owner(of:street) == nil
                    for sign: Float in [-1,1] {
                        let curb = sign*half
                        for j in 0..<5 {
                            let d = start+length*(Float(j)+0.3+0.4*rng.next())/5
                            dust.quad(point(d,curb-sign*0.28),across:across*(0.39+0.45*rng.next()),
                                      along:along*(0.8+1.9*rng.next()),y:0.009)
                        }
                        let roadSide = line != (sign < 0 ? 0 : roads.count-1)
                        if roadSide {
                            let d = start+length*(sign < 0 ? 0.13 : 0.87)
                            dust.quad(point(d,curb-sign*0.49),across:across*0.83,along:along*1.14,y:0.009)
                            drainsBatch.quad(point(d,curb-sign*0.225),across:across*0.212,along:along*0.30,y:0.011)
                        }
                        if paint {
                            for d in stride(from:start,to:end,by:3.0) {
                                let segment = min(3,end-d)
                                white.quad(point(d+segment/2,curb-sign*0.43),across:across*0.048,
                                           along:along*(segment/2),y:0.012)
                            }
                        }
                    }
                    // Jitter one utility cut within each selected section.
                    // The exclusion zone keeps seals off the crossings.
                    let count = 1+Int(rng.next()*2.99)
                    let cell = (length-4)/Float(count)
                    for i in 0..<count {
                        let d = start+2+cell*(Float(i)+0.36+0.28*rng.next())
                        let side: Float = rng.next() < 0.5 ? -1 : 1
                        let width = 0.48+0.91*rng.next()
                        let offset = side*(width+0.31+(half-2*width-0.98)*rng.next())
                        let skew = (rng.next()-0.5)*0.13
                        let run = min(cell*0.35,0.64+1.60*rng.next())
                        patches.quad(point(d,offset),across:(across+along*skew)*width,
                                     along:(along-across*skew)*run,y:0.007)
                    }
                    if rng.next() < 0.73 {
                        let spot = point(start+length*(0.2+0.6*rng.next()),(rng.next()-0.5)*half*1.25)
                        dust.quad(spot,across:across*(0.85+rng.next()),along:along*(0.54+1.6*rng.next()),y:0.009)
                    }
                    guard paint else { continue }
                    for d in stride(from:start+3,to:end-2.6,by:4.7) {
                        yellow.quad(point(d),across:across*0.066,along:along*1.175,y:0.012)
                    }
                    for d in [start+0.57,end-0.57] {
                        for lateral in stride(from:-half+0.94,through:half-0.9,by:0.98) {
                            white.quad(point(d,lateral),across:across*0.225,along:along*0.51,y:0.012)
                        }
                    }
                }
            }
        }
        for i in 0..<4 {
            let radial = [Vec(0,1),[1,0],[0,-1],[-1,0]][i]
            let side = Vec(radial.y,-radial.x)
            for j in 0..<6 {
                let p = circle.center+radial*10.7+side*(0.65+0.76*Float(j))
                white.quad(p,across:side*0.24,along:radial*0.175,y:0.012)
            }
        }
        for j in 0..<36 {
            let a = Float(j) * .pi / 18
            let n = Vec(sin(a),cos(a))
            white.quad(circle.center+n*(circle.island+0.39),across:Vec(n.y,-n.x)*0.39,along:n*0.055,y:0.012)
        }
        let visibility = HarborVertexAO.field(for:city.lots)
        for (batch,mat,label,order) in [(patches,repairStamp,"repair",1),(dust,dustStamp,"dust",2),
                                        (drainsBatch,drains,"drains",3),(white,whitePaint,"white-markings",4),
                                        (yellow,yellowPaint,"yellow-markings",4)] {
            if let mesh = batch.node(mat,label:"StreetBlock:"+label,order:order,visibility:visibility) {
                root.addChildNode(mesh)
            }
        }
        return root
    }

    static func make(low: Vec, high: Vec, roadWidth: Float,
                     ownedSides: Set<HarborStreetSide> = Set(HarborStreetSide.allCases),
                     ownedCorners: Set<HarborStreetCorner> = Set(HarborStreetCorner.allCases),
                     legacyArms: [HarborStreetCorner:Set<HarborStreetSide>] = [:],
                     occluders: [Lot] = []) -> SCNNode {
        let node=SCNNode()
        node.name="StreetBlock:surfaces"
        let half=roadWidth/2
        let span=high-low
        guard roadWidth>0,min(span.x,span.y)>roadWidth+8 else { return node }

        let nearby = HarborVertexAO.nearby(occluders,low:low-half,high:high+half)
        let visibility = HarborVertexAO.field(for:nearby)
        let paving=HarborPavement(low:low+half,high:high-half)
        let floor=SCNNode(geometry:paving.geometry(cement:concrete,curb:curb,lots:nearby))
        floor.name="StreetBlock:paving-and-curb"
        floor.castsShadow=false
        node.addChildNode(floor)

        var road=Batch(),fade=Batch(),white=Batch(),yellow=Batch(),dust=Batch()
        let x=Vec(1,0),z=Vec(0,1)
        for corner in HarborStreetCorner.allCases where ownedCorners.contains(corner) {
            let pos: Vec
            switch corner {
            case .northWest: pos=low
            case .northEast: pos=Vec(high.x,low.y)
            case .southWest: pos=Vec(low.x,high.y)
            case .southEast: pos=high
            }
            road.quad(pos,across:x*half,along:z*half,y:0.003,worldUV:true)
            for side in HarborStreetSide.allCases where legacyArms[corner]?.contains(side) == true {
                let outward,across: Vec
                switch side {
                case .north: outward = -z; across = x
                case .east: outward = x; across = z
                case .south: outward = z; across = x
                case .west: outward = -x; across = z
                }
                let run: Float = 2.7
                fade.quad(pos+outward*(half+run/2),across:across*half,
                          along:outward*(run/2),y:0.003,worldUV:true,fade:true)
            }
        }
        for side in HarborStreetSide.allCases where ownedSides.contains(side) {
            let start: Vec
            let across,along,inward: Vec
            let length: Float
            switch side {
            case .north:
                start=low; across=z; along=x; inward=z; length=span.x
            case .east:
                start=Vec(high.x,low.y); across=x; along=z; inward = -x; length=span.y
            case .south:
                start=Vec(low.x,high.y); across=z; along=x; inward = -z; length=span.x
            case .west:
                start=low; across=x; along=z; inward=x; length=span.y
            }
            func position(_ distance: Float, _ offset: Float = 0) -> Vec {
                start+along*distance+across*offset
            }
            road.quad(position(length/2),across:across*half,
                      along:along*(length/2-half),y:0.003,worldUV:true)

            let crossingFirst=half+1.25, crossingLast=length-half-1.25
            let crossWidth=max(0.18,min(0.28,half*0.082))
            for d in [crossingFirst,crossingLast] {
                for lane in stride(from: -half+0.9, through:half-0.8, by:0.86) {
                    white.quad(position(d,lane),across:across*crossWidth,
                               along:along*0.57,y:0.012)
                }
                let stop=d+(d<length/2 ? 1.65 : -1.65)
                let offset=(d<length/2 ? half : -half)*0.51
                white.quad(position(stop,offset),across:across*(half*0.40),
                           along:along*0.082,y:0.012)
            }
            for d in stride(from:crossingFirst+4.4,to:crossingLast-3.1,by:4.7) {
                yellow.quad(position(d),across:across*0.073,
                            along:along*1.1,y:0.012)
            }

            for f: Float in [0.32,0.63] {
                let pos=position(length*f)+inward*(half+0.72)
                dust.quad(pos,across:across*0.38,along:along*0.7,
                          y:HarborPavement.slab+0.005)
            }
        }
        for (batch,mat,label,order) in [(road,asphalt,"road",0),(fade,asphaltFade,"road-fade",1),
                                         (dust,dustStamp,"dust",2),(white,whitePaint,"white-markings",3),
                                         (yellow,yellowPaint,"yellow-markings",3)] {
            if let mesh=batch.node(mat,label:"StreetBlock:" + label,order:order,visibility:visibility) { node.addChildNode(mesh) }
        }
        return node
    }
}
