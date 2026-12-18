import SpriteKit
#if os(macOS)
import AppKit
private typealias HarborHUDFont = NSFont
#else
import UIKit
private typealias HarborHUDFont = UIFont
#endif

private let ivory = SKColor(red:0.98,green:0.94,blue:0.83,alpha:1)
private let mint = SKColor(red:0.45,green:0.96,blue:0.77,alpha:1)
private let gold = SKColor(red:1,green:0.76,blue:0.38,alpha:1)
private let ink = SKColor(red:0.034,green:0.083,blue:0.10,alpha:1)

private final class HUDLabel: SKLabelNode {
    private var displayed: String?
    private let face: HarborHUDFont
    private let tint: SKColor

    init(size: CGFloat, weight: HarborHUDFont.Weight, color: SKColor = ivory) {
        face = .systemFont(ofSize:size,weight:weight)
        tint = color
        super.init()
        verticalAlignmentMode = .center
    }

    required init?(coder: NSCoder) { nil }

    func show(_ value: String?) {
        guard displayed != value else { return }
        displayed = value
        attributedText = value.map {
            NSAttributedString(string:$0,attributes:[
                .font:face, .foregroundColor:tint, .strokeColor:ink, .strokeWidth:-5
            ])
        }
    }
}

/// The chart moves under a fixed player marker. Blips use the same camera-up
/// projection, with the current destination pinned to the rim when offscreen.
private final class HarborMinimap: SKNode {
    static let radius: CGFloat = 66
    private let chart = SKSpriteNode(texture:SKTexture(cgImage:ArchitecturePhotos.map.chart))
    private let district = SKNode()
    private let player = SKShapeNode()
    private let objective = SKShapeNode(rectOf:CGSize(width:10,height:10),cornerRadius:1)
    private let parked = SKShapeNode(rectOf:CGSize(width:7,height:7),cornerRadius:1)
    private let north = HUDLabel(size:14,weight:.heavy)
    private let vesselMarks: [SKShapeNode]

    init(world: World) {
        vesselMarks = world.fleet.vessels.map { boat in
            let size = boat.large ? CGSize(width:5,height:11) : CGSize(width:4,height:7)
            let mark = SKShapeNode(rectOf:size,cornerRadius:2)
            mark.fillColor = SKColor(red:0.54,green:0.92,blue:1,alpha:1)
            mark.strokeColor = ink
            mark.alpha = boat.lane == nil ? 1 : 0.62
            return mark
        }
        super.init()
        let radius = Self.radius
        let mask = SKShapeNode(circleOfRadius:radius)
        mask.fillColor = .white
        mask.strokeColor = .clear
        let crop = SKCropNode()
        crop.maskNode = mask
        addChild(crop)

        let sea = SKShapeNode(circleOfRadius:radius)
        sea.fillColor = SKColor(red:0.07,green:0.29,blue:0.40,alpha:1)
        sea.strokeColor = .clear
        crop.addChild(sea)
        let bounds = world.city.high - world.city.low
        let center = (world.city.high + world.city.low) / 2
        chart.size = CGSize(width:CGFloat(bounds.x),height:CGFloat(bounds.y))
        chart.position = CGPoint(x:CGFloat(center.x),y:CGFloat(-center.y))
        district.zPosition = 1
        district.addChild(chart)
        crop.addChild(district)

        for mark in vesselMarks {
            mark.zPosition = 2
            crop.addChild(mark)
        }
        let arrow = CGMutablePath()
        arrow.addLines(between:[CGPoint(x:0,y:9),CGPoint(x:-6,y:-6),CGPoint(x:0,y:-3),CGPoint(x:6,y:-6)])
        arrow.closeSubpath()
        player.path = arrow
        objective.zRotation = .pi / 4
        for (marker,color,layer) in [(parked,ivory,3.0),(objective,gold,4.0),(player,mint,5.0)] {
            marker.fillColor = color
            marker.strokeColor = ink
            marker.lineWidth = 2
            marker.zPosition = layer
            crop.addChild(marker)
        }
        let rim = SKShapeNode(circleOfRadius:radius)
        rim.strokeColor = ink
        rim.lineWidth = 4
        rim.zPosition = 6
        addChild(rim)
        north.show(L10nString("harbor.hud.north"))
        north.zPosition = 7
        addChild(north)
    }

    required init?(coder: NSCoder) { nil }

    func update(world: World) {
        let position = world.player.position
        let scale: Float = world.aircraftOccupied ? 0.052 : world.vessel != nil ? 0.17 : world.currentCar != nil ? 0.32 : 0.57
        let yaw = world.cameraYaw
        let ahead = forward(yaw)
        let right = Vec(-ahead.y,ahead.x)
        func point(_ offset: Vec) -> CGPoint {
            CGPoint(x:CGFloat(dot(offset,right)),y:CGFloat(dot(offset,ahead)))
        }
        district.position = point(-position * scale)
        district.setScale(CGFloat(scale))
        district.zRotation = CGFloat(yaw)
        player.zRotation = CGFloat(yaw - world.player.yaw)
        north.position = point(Vec(0,-Float(Self.radius)))

        let visibleRadius = Float(Self.radius - 9)
        for (index,boat) in world.fleet.vessels.enumerated() {
            let offset = (boat.position - position) * scale
            let mark = vesselMarks[index]
            let show = world.captain != index && (boat.lane == nil || world.vessel != nil) && length(offset) <= visibleRadius
            mark.isHidden = !show
            if show {
                mark.position = point(offset)
                mark.zRotation = CGFloat(yaw - boat.yaw)
            }
        }
        parked.isHidden = true
        if world.player.activity == .onFoot, let car = world.cars.first(where:{ $0.id == world.lastCar }) {
            let offset = (car.position - position) * scale
            parked.isHidden = length(offset) > visibleRadius
            parked.position = point(offset)
        }
        let target = world.target ?? (world.aircraftOccupied ? world.aircraft?.position : nil)
        objective.isHidden = target == nil
        if let target {
            let offset = (target - position) * scale
            objective.position = point(offset * (visibleRadius / max(visibleRadius,length(offset))))
        }
    }
}

private final class MissionPromptView: SKNode {
    private let backdrop = SKShapeNode()
    private let instruction = HUDLabel(size:20,weight:.semibold)
    private var displayed: String?
    private let padding: CGFloat = 12

    override init() {
        super.init()
        backdrop.strokeColor = .clear
        backdrop.fillColor = ink.withAlphaComponent(0.88)
        addChild(backdrop)
        instruction.horizontalAlignmentMode = .left
        instruction.verticalAlignmentMode = .top
        instruction.numberOfLines = 0
        instruction.lineBreakMode = .byWordWrapping
        instruction.position = CGPoint(x:padding,y:-padding)
        instruction.zPosition = 1
        addChild(instruction)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func show(_ text: String?, width: CGFloat) {
        let lineWidth = max(1,width - 2 * padding)
        guard displayed != text || instruction.preferredMaxLayoutWidth != lineWidth else { return }
        displayed = text
        instruction.preferredMaxLayoutWidth = lineWidth
        isHidden = text == nil
        guard let text else { return }
        instruction.show(text)
        let bounds = instruction.frame.insetBy(dx:-padding,dy:-padding)
        backdrop.path = CGPath(roundedRect:bounds,cornerWidth:6,cornerHeight:6,transform:nil)
    }
}

@objc(HarborHUD) final class HUD: SKScene {
    private let minimap: HarborMinimap
    private let credit = HUDLabel(size:11,weight:.medium)
    private let clock = HUDLabel(size:27,weight:.heavy,color:gold)
    private let message = HUDLabel(size:23,weight:.semibold)
    private let prompt = MissionPromptView()
    private let cameraIcon = SKShapeNode()
    private let bracket = SKShapeNode()
    private let flash = SKSpriteNode(color:.white,size:.zero)
    private var safeFrame = CGRect.null
    private var clockSecond = -1

    init(world: World) {
        minimap = HarborMinimap(world:world)
        super.init(size:CGSize(width:1280,height:720))
        scaleMode = .aspectFit
        backgroundColor = .clear
        clock.horizontalAlignmentMode = .right
        credit.horizontalAlignmentMode = .left
        credit.show(world.layout?.credit ?? L10nString("harbor.hud.map_credit"))
        message.numberOfLines = 2
        message.lineBreakMode = .byTruncatingTail
        for node in [minimap,credit,clock,message,prompt,cameraIcon,bracket,flash] { addChild(node) }

        let cameraPath = CGMutablePath()
        cameraPath.addRoundedRect(in:CGRect(x:-15,y:-10,width:30,height:20),cornerWidth:3,cornerHeight:3)
        cameraPath.addEllipse(in:CGRect(x:-5,y:-5,width:10,height:10))
        cameraPath.addLines(between:[CGPoint(x:-8,y:10),CGPoint(x:-5,y:14),CGPoint(x:5,y:14),CGPoint(x:8,y:10)])
        cameraIcon.path = cameraPath
        cameraIcon.strokeColor = ink
        cameraIcon.lineWidth = 5
        let cameraFace = SKShapeNode(path:cameraPath)
        cameraFace.strokeColor = ivory
        cameraFace.lineWidth = 2
        cameraIcon.addChild(cameraFace)

        let frame = CGMutablePath()
        for x: CGFloat in [-104,104] { for y: CGFloat in [-62,62] {
            frame.addLines(between:[CGPoint(x:x*0.78,y:y),CGPoint(x:x,y:y),CGPoint(x:x,y:y*0.65)])
        }}
        frame.addLines(between:[CGPoint(x:-5,y:0),CGPoint(x:5,y:0)])
        frame.addLines(between:[CGPoint(x:0,y:-5),CGPoint(x:0,y:5)])
        bracket.path = frame
        bracket.lineWidth = 2
        flash.alpha = 0
        flash.zPosition = 40
    }

    required init?(coder: NSCoder) { nil }

    private func layout(viewport: CGSize) {
        guard viewport.width > 0, viewport.height > 0 else { return }
        let height: CGFloat = 720
        let newSize = CGSize(width:viewport.width * height / viewport.height,height:height)
        var safe = CGRect(origin:.zero,size:newSize)
        #if !os(macOS)
        if let view, view.bounds.height > 0 {
            let insets = view.safeAreaInsets
            let scale = height / view.bounds.height
            safe.origin = CGPoint(x:insets.left*scale,y:insets.bottom*scale)
            safe.size.width -= (insets.left + insets.right) * scale
            safe.size.height -= (insets.top + insets.bottom) * scale
        }
        #endif
        guard size != newSize || safeFrame != safe else { return }
        if size != newSize { size = newSize }
        safeFrame = safe
        let margin: CGFloat = 26
        let radius = HarborMinimap.radius
        minimap.position = CGPoint(x:safe.minX + margin + radius,y:safe.minY + 36 + radius)
        credit.position = CGPoint(x:safe.minX + margin,y:safe.minY + 13)
        credit.setScale(1)
        credit.setScale(min(1,max(1,safe.width - 2 * margin) / max(1,credit.frame.width)))
        prompt.position = CGPoint(x:safe.minX + margin,y:safe.maxY - margin)
        cameraIcon.position = CGPoint(x:safe.maxX - margin - 15,y:safe.maxY - 38)
        message.position = CGPoint(x:safe.midX,y:safe.minY + 82)
        message.preferredMaxLayoutWidth = max(1,safe.width - 2 * (margin + 2 * radius + 16))
        bracket.position = CGPoint(x:size.width / 2,y:size.height / 2)
        flash.size = size
        flash.position = bracket.position
    }

    func update(world: World, viewport: CGSize, aspect: Float) {
        layout(viewport:viewport)
        minimap.update(world:world)
        let seconds = Int(world.elapsed)
        if seconds != clockSecond {
            clockSecond = seconds
            clock.show(String(format:"%02d:%02d",seconds / 60,seconds % 60))
        }
        clock.position = CGPoint(x:cameraIcon.position.x + (world.photoMode ? -26 : 15),y:cameraIcon.position.y)
        cameraIcon.isHidden = !world.photoMode
        bracket.isHidden = !world.photoMode
        let shotReady = world.photoMode && world.targetID.map { world.photoTargets(aspect:aspect).contains($0) } == true
        bracket.strokeColor = shotReady ? mint : ivory
        message.show(world.toast.isEmpty ? nil : L10nString(world.toast))
        prompt.show(world.missions.prompt(at:world.elapsed),width:min(360,safeFrame.width * 0.41))
    }

    func shutter() {
        flash.removeAllActions()
        flash.alpha = 0.68
        flash.run(.fadeOut(withDuration:0.23))
    }
}
