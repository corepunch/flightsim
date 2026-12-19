import SceneKit

/// One continuous displacement field keeps trim, glass and panel seams
/// together. Evaluate it from the factory shape only when the word changes.
struct VehicleDent {
    let damage: CarDamage
    let model: CarModel
    let crown: Float
    let finish: ImpactFinish

    func point(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let front = p.z < 0, left = p.x < 0
        let width = model.halfSize.x
        let side = min(1,abs(p.x)/width)
        let middle = damage[front ? .nose : .tail]
        let corner = front ? damage[left ? .leftFront : .rightFront] : damage[left ? .leftRear : .rightRear]
        let across = clamp(0.5 + 0.5*p.x/width,0,1)
        let a = damage[front ? .leftFront : .leftRear]
        let b = damage[front ? .rightFront : .rightRear]
        let wing = Float(a)*(1-across) + Float(b)*across
        let crush = max(Float(middle)*(1-0.25*side),wing)/7
        // Shorten the overhang and lift a crease behind the bumper.
        let depth = model.halfSize.y-abs(p.z)
        let t = clamp(1-depth/1.35,0,1)
        let deck = clamp((p.y-model.lift-0.43)*2.5,0,1)
        let fold = max(0,1-abs(depth-0.56)/0.55)
        let lift = crush*(0.29*fold*deck-0.13*t)
        let shorten = crush*t*t*(front ? 0.46 : -0.39)

        let pillar = CarDamage.pillar(model)
        let door = damage[left ? .frontLeftDoor : .frontRightDoor]
        let rear = damage[left ? .rearLeftDoor : .rearRightDoor]
        let leading = (model.hinge.y+pillar)*0.5
        func dent(_ z: Float, _ level: Int) -> Float {
            let d = (p.z-z)/0.98
            return Float(level)*max(0,1-d*d)/7
        }
        let belt = max(0,1-abs(p.y-model.lift-0.76)*1.15)
        let push = max(dent(leading,door),dent(pillar+0.54,rear))
        let inset = side*side*belt*(0.32*push+0.18*t*Float(corner)/7)
        let header = clamp(1-(crown-p.y)/0.42,0,1)
        let collapse = 0.075*Float(damage.roof)*header*(1-0.44*side)
        return p + SIMD3(left ? inset : -inset,lift-collapse,shorten)
    }

    struct Skin {
        let positions, normals: [Float]

        func bent(_ source: SCNGeometry, by dent: VehicleDent) -> SCNGeometry {
            var points = [SCNVector3](), directions = [SCNVector3]()
            points.reserveCapacity(positions.count/3)
            directions.reserveCapacity(positions.count/3)
            for i in stride(from:0,to:positions.count,by:3) {
                let p = SIMD3(positions[i],positions[i+1],positions[i+2])
                let n = SIMD3(normals[i],normals[i+1],normals[i+2])
                let q = dent.point(p)
                points.append(SCNVector3(q))
                // Transform the authored smooth normal by the cofactor
                // of the local deformation, including the hood fold.
                let x = dent.point(p+[0.005,0,0])-q
                let y = dent.point(p+[0,0.005,0])-q
                let z = dent.point(p+[0,0,0.005])-q
                let normal = cross(y,z)*n.x + cross(z,x)*n.y + cross(x,y)*n.z
                directions.append(SCNVector3(simd_length_squared(normal)>1e-16 ? simd_normalize(normal) : n))
            }
            var sources = source.sources.filter { $0.semantic != .vertex && $0.semantic != .normal }
            sources += [SCNGeometrySource(vertices:points),SCNGeometrySource(normals:directions)]
            let geometry = SCNGeometry(sources:sources,elements:source.elements)
            geometry.name = source.name
            return geometry
        }
    }
}

extension VehicleArt.Panel {
    func level(_ damage: CarDamage) -> Int {
        switch self {
        case .hood: return damage.hood
        case .frontLeft: return damage[.frontLeftDoor]
        case .frontRight: return damage[.frontRightDoor]
        case .rearLeft: return damage[.rearLeftDoor]
        case .rearRight: return damage[.rearRightDoor]
        }
    }
}

/// Detached bodywork is a short-lived visual effect in the road frame at
/// impact. Advance it on simulated time so pausing also freezes the debris.
final class PanelDebris {
    private struct Piece {
        let node: SCNNode
        let origin, velocity: SIMD3<Float>
        let road: simd_quatf
        let hood: Bool
        let side: Float
        let flight: Float
        var age: Float = 0

        mutating func advance(_ dt: Float) -> Bool {
            age += dt
            if age >= 4 {
                node.removeFromParentNode()
                return false
            }
            let t = min(age,flight)
            let slide = min(0.5,age-t)
            var shift = velocity*(t+slide*(1-slide))
            shift.y = velocity.y*t-4.905*t*t
            node.simdPosition = origin+road.act(shift)
            let angle = t/flight * (hood ? 2*Float.pi : side*Float.pi/2)
            node.simdOrientation = road * simd_quatf(angle:angle,axis:hood ? [1,0,0] : [0,0,1])
            node.opacity = CGFloat(min(1,(4-age)*2))
            return true
        }
    }

    private var pieces = [Piece]()

    func launch(_ panel: VehicleArt.Panel, node: SCNNode, car: Car, chassis: SCNNode, parent: SCNNode) {
        let hood = panel == .hood
        let side: Float = panel == .frontLeft || panel == .rearLeft ? -1 : 1
        let origin = chassis.simdConvertPosition(node.simdPosition,to:parent)
        let road = chassis.simdOrientation
        let height = max(0,road.inverse.act(origin-chassis.simdPosition).y-0.12)
        let up: Float = hood ? 4.6 : 2.8
        let flight = (up+sqrt(up*up+19.62*height))/9.81
        // A stopped car still needs enough lateral travel for the hood
        // to clear the roof on its way down.
        let drift: Float = car.damage[.leftFront] > car.damage[.rightFront] ? -2.4 : 2.4
        let velocity = SIMD3<Float>(hood ? drift : side*3.4,up,-car.speed*0.65+(hood ? 3 : 0))
        parent.addChildNode(node)
        var piece = Piece(node:node,origin:origin,velocity:velocity,road:road,hood:hood,side:side,flight:flight)
        _ = piece.advance(0)
        pieces.append(piece)
    }

    func update(dt: Float) {
        for i in pieces.indices.reversed() where !pieces[i].advance(dt) { pieces.remove(at:i) }
    }
}

// MARK: - Impact marks

extension VehicleDent {
    /// Glass has no paint UVs. Fit each screen to its own undeformed bounds.
    /// Stack the rear pane below the front. Side windows sample clear glass.
    static func glassCoordinates(_ points: [SCNVector3], _ normals: [SCNVector3]) -> SCNGeometrySource {
        var uv = Array(repeating:CGPoint.zero,count:points.count)
        for rear in [false,true] {
            let pane = normals.indices.filter { abs(normals[$0].x)<0.6 && (normals[$0].z>0) == rear }
            guard let first = pane.first else { continue }
            var low = SIMD3<Float>(points[first]), high = low
            for i in pane {
                let p = SIMD3<Float>(points[i])
                low = simd_min(low,p)
                high = simd_max(high,p)
            }
            let size = simd_max(high-low,SIMD3<Float>(repeating:0.001))
            for i in pane {
                let t = (SIMD3<Float>(points[i])-low)/size
                uv[i] = CGPoint(x:CGFloat(t.x),y:(CGFloat(1-t.y)+(rear ? 1 : 0))*0.5)
            }
        }
        return SCNGeometrySource(textureCoordinates:uv)
    }
}

/// Decode the shared control map once. The rub and the exposed primer are
/// translucent pigments, so even the deepest scratch retains some local color.
struct ImpactStamps {
    let scrape, crack: CGImage

    static func canvas(_ width: Int, _ height: Int) -> CGContext {
        CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:4*width,
                  space:CGColorSpace(name:CGColorSpace.sRGB)!,
                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    init(_ mask: CGImage) {
        let w = mask.width, h = mask.height
        let paint = Self.canvas(w,h), glass = Self.canvas(w,h)
        paint.draw(mask,in:CGRect(x:0,y:0,width:w,height:h))
        let p = paint.data!.assumingMemoryBound(to:UInt8.self)
        let g = glass.data!.assumingMemoryBound(to:UInt8.self)
        for i in 0..<w*h {
            let k = 4*i
            let fissure = Int(p[k])
            let x = Float(i%w)*2/Float(w)-1, y = Float(i/w)*2/Float(h)-1
            let feather = clamp((1-x*x-y*y)*2,0,1)
            let rub = Int(Float(p[k+1])*0.91*feather)
            let primer = 16+Int(p[k+2])*149/255
            for channel in 0..<3 {
                p[k+channel] = UInt8(primer*rub/255)
                g[k+channel] = UInt8(225*fissure/255)
            }
            p[k+3] = UInt8(rub)
            g[k+3] = UInt8(fissure)
        }
        scrape = paint.makeImage()!
        crack = glass.makeImage()!
    }
}

/// One private finish per damaged car. Both meshes, detached panels and
/// subsequent paint colors use the same baked detail map.
final class ImpactFinish {
    private let stamps: ImpactStamps
    private let damage: CarDamage
    private let model: CarModel
    private var detail: SCNMaterialProperty?
    private let tint: CGColor
    private lazy var glass = screens(tint)
    private var strips = [String:CGImage]()

    init(_ stamps: ImpactStamps, damage: CarDamage, model: CarModel, tint: CGColor) {
        self.tint = tint
        self.stamps = stamps
        self.damage = damage
        self.model = model
    }

    private func hits(rear: Bool) -> (middle: Int, left: Int, right: Int) {
        rear ? (damage[.tail],damage[.leftRear],damage[.rightRear])
             : (damage[.nose],damage[.leftFront],damage[.rightFront])
    }

    // Chart coordinates follow the cooker's top-left origin.
    private func stamp(_ image: CGImage, on canvas: CGContext, in rect: CGRect,
                       opacity: CGFloat, clip: CGRect, reverse: Bool = false) {
        guard opacity > 0 else { return }
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x:rect.minX,y:CGFloat(canvas.height)-rect.maxY,width:rect.width,height:rect.height)
        }
        canvas.saveGState()
        canvas.clip(to:flipped(clip))
        canvas.setAlpha(opacity)
        canvas.interpolationQuality = .none
        let target = flipped(rect)
        if reverse {
            canvas.translateBy(x:0,y:2*target.midY)
            canvas.scaleBy(x:1,y:-1)
        }
        canvas.draw(image,in:target)
        canvas.restoreGState()
    }

    private func screens(_ tint: CGColor) -> CGImage {
        let canvas = ImpactStamps.canvas(256,256)
        canvas.setFillColor(tint)
        canvas.fill(CGRect(x:0,y:0,width:256,height:256))
        for rear in [false,true] {
            let y = rear ? 128 : 0
            let hit = hits(rear:rear)
            for right in [false,true] {
                let corner = right ? hit.right : hit.left
                let stress = max(hit.middle,corner,2*damage.roof)
                stamp(stamps.crack,on:canvas,in:CGRect(x:0,y:y,width:256,height:128),
                      opacity:min(1,CGFloat(stress-2)/3),
                      clip:CGRect(x:right ? 128 : 0,y:y,width:128,height:128))
            }
        }
        return canvas.makeImage()!
    }

    private func end(_ canvas: CGContext, rear: Bool, chart: CGRect) {
        let (middle,left,right) = hits(rear:rear)
        func mark(_ level: Int, _ x: CGFloat, _ width: CGFloat) {
            let rect = CGRect(x:chart.minX+(x-width/2)*chart.width,y:chart.minY+chart.height*0.12,
                              width:chart.width*width,height:chart.height)
            stamp(stamps.scrape,on:canvas,in:rect,opacity:CGFloat(level)/7,clip:chart)
        }
        mark(middle,0.5,1.18)
        mark(left,rear ? 0.13 : 0.87,0.78)
        mark(right,rear ? 0.87 : 0.13,0.78)
    }

    /// The factory atlas mirrors the sides and decks. Give each side a
    /// separate copy at the original resolution, keeping both ends continuous.
    private func panels(_ factory: CGImage) -> SCNMaterialProperty {
        let canvas = ImpactStamps.canvas(256,512)
        for y in [0,256] { canvas.draw(factory,in:CGRect(x:0,y:y,width:256,height:256)) }
        for right in [false,true] {
            let offset: CGFloat = right ? 256 : 0
            let side = CGRect(x:0,y:offset,width:256,height:96)
            let top = CGRect(x:0,y:offset+96,width:256,height:64)
            func mark(_ level: Int, _ chart: CGRect, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
                let rect = CGRect(x:x-w/2,y:chart.minY+y-h/2,width:w,height:h)
                // Unfold a single stroke across the centerline of a mirrored
                // deck so a head-on impact doesn't leave twin patterns.
                stamp(stamps.scrape,on:canvas,in:rect,opacity:CGFloat(level)/7,clip:chart,reverse:right)
            }
            for rear in [false,true] {
                let hit = hits(rear:rear)
                let corner = right ? hit.right : hit.left
                mark(max(corner,hit.middle/2),side,rear ? 240 : 16,65,68,46)
                mark(hit.middle,top,rear ? 231 : 25,2,76,122)
                mark(corner,top,rear ? 236 : 20,52,68,76)
                let door = rear ? damage[right ? .rearRightDoor : .rearLeftDoor] : damage[right ? .frontRightDoor : .frontLeftDoor]
                let z = CarDamage.pillar(model)+(rear ? 0.54 : -0.54)
                mark(door,side,128+126*CGFloat(z/model.halfSize.y),61,82,52)
            }
            mark(2*damage.roof,top,128,2,118,132)
        }
        end(canvas,rear:false,chart:CGRect(x:0,y:160,width:128,height:96))
        end(canvas,rear:true,chart:CGRect(x:128,y:160,width:128,height:96))
        let map = SCNMaterialProperty(contents:canvas.makeImage()!)
        map.mipFilter = .linear
        return map
    }

    func materials(for source: SCNGeometry) -> [SCNMaterial] {
        source.materials.map { base in
            switch source.name {
            case "Vehicle:body":
                if detail == nil {
                    let factory = base.value(forKey:"panelDetail") as! SCNMaterialProperty
                    detail = panels(factory.contents as! CGImage)
                }
                let material = base.copy() as! SCNMaterial
                material.setValue(detail,forKey:"panelDetail")
                return material
            case "Vehicle:window":
                guard max(damage.hood,damage[.tail],damage[.leftRear],damage[.rightRear],2*damage.roof)>2 else { return base }
                let material = base.copy() as! SCNMaterial
                material.diffuse.contents = glass
                material.diffuse.mipFilter = .linear
                return material
            case "Vehicle:fascia","Vehicle:tail":
                let key = source.name!
                if strips[key] == nil {
                    let original = base.diffuse.contents as! CGImage
                    let canvas = ImpactStamps.canvas(original.width,original.height)
                    let chart = CGRect(x:0,y:0,width:original.width,height:original.height)
                    canvas.draw(original,in:chart)
                    end(canvas,rear:key == "Vehicle:tail",chart:chart)
                    strips[key] = canvas.makeImage()
                }
                let material = base.copy() as! SCNMaterial
                material.diffuse.contents = strips[key]
                return material
            default: return base
            }
        }
    }
}
