import simd

/// Hold the existing view while the driver approaches. Seat contact starts
/// one move into chase view, independent of the remaining door animation.
struct FollowCamera {
    private var carCenter = SIMD3<Float>.zero
    private var approach: (position: SIMD3<Float>, yaw: Float?)?
    private var blend: Float = 0
    private static let duration: Float = 0.45
    private var drive: Float { blend*blend*(3-2*blend) }

    struct Frame {
        let focus, boom, target: SIMD3<Float>
        let fieldOfView: Float
    }

    mutating func walk(dt: Float) {
        approach = nil
        blend = max(0,blend-dt/Self.duration)
    }

    mutating func followCar(at center: SIMD3<Float>) {
        carCenter = center
        approach = nil
        blend = 1
    }

    mutating func enter(player: SIMD3<Float>, car: SIMD3<Float>, seated: Bool,
                        yaw: inout Float, alignTo heading: Float?, dt: Float) {
        carCenter = car
        guard blend < 1 else { return }
        if approach == nil { approach = (player,nil) }
        guard seated else { return }
        if blend == 0 { approach?.yaw = yaw }
        if heading == nil { approach?.yaw = nil }
        blend = min(1,blend+dt/Self.duration)
        if let start = approach?.yaw, let heading {
            yaw = shortAngle(start + shortAngle(heading-start)*drive)
        }
    }

    func frame(player: SIMD3<Float>, forward: SIMD3<Float>, pitch: Float) -> Frame {
        let origin = approach?.position ?? player
        let center = simd_mix(origin,carCenter,SIMD3<Float>(repeating:drive))
        let focus = center + SIMD3<Float>(0,1.44-0.39*drive,0)
        let distance: Float = 5.2 + 3.5*drive
        let boom = -forward * (distance*cos(pitch)) +
            SIMD3<Float>(0,2.05+1.6*drive-distance*sin(pitch),0)
        return Frame(focus:focus,boom:boom,target:focus+forward*(2.3+3.1*drive),fieldOfView:56+4*drive)
    }
}

extension Pedestrian {
    /// Walkers span more cells than the terrain contact cache can hold.
    /// Reject on horizontal distance before asking for the ground underfoot.
    func visiblePosition(from eye: SIMD3<Float>, height: @autoclosure () -> Float) -> SIMD3<Float>? {
        let rangeSquared: Float = 64*64
        guard activity == .onFoot, simd_distance_squared(eye.xz,position) < rangeSquared else { return nil }
        let point = SIMD3<Float>(position.x,height(),position.y)
        return simd_distance_squared(eye,point) < rangeSquared ? point : nil
    }
}

extension CityMap {
    /// Sweep the camera boom against walls, including overhead porch slabs.
    func cameraScale(focus: SIMD3<Float>, boom: SIMD3<Float>) -> Float {
        var scale: Float = 1
        let steps = max(1,Int(ceil(simd_length(boom)*2)))
        for i in 1...steps {
            let t = Float(i)/Float(steps)
            if t >= scale { break }
            let point = focus+boom*t
            let p = Vec(point.x,point.z)
            let touchesDeck = deck(p).map { point.y > $0-0.8 && point.y < $0+0.28 } ?? false
            if touchesDeck || blocks(p,radius:0.28,altitude:point.y) || bed(p) > point.y-0.28 {
                scale = max(0.1,t-1/Float(steps))
                break
            }
        }
        return scale
    }

    func canFly(at position: Vec, height: Float) -> Bool {
        let ground = bed(position)
        if let deck = deck(position), abs(deck-height)<1.9 { return false }
        return contains(position,margin:1.3) && height >= max(0,ground) &&
        (height > 0 || ground >= 0) && !blocks(position,radius:1.3,altitude:height)
    }
}
