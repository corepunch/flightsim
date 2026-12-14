import SpriteKit

private let ivory = SKColor(red:0.98,green:0.94,blue:0.83,alpha:1)
private let mint = SKColor(red:0.45,green:0.96,blue:0.77,alpha:1)
private let gold = SKColor(red:1,green:0.70,blue:0.30,alpha:1)
private let muted = SKColor(red:0.68,green:0.78,blue:0.80,alpha:1)
private let ink = SKColor(red:0.034,green:0.083,blue:0.10,alpha:0.95)

@objc(HarborHUD) final class HUD: SKScene {
    private let title = SKLabelNode(fontNamed:"AvenirNext-Heavy")
    private let objective = SKLabelNode(fontNamed:"AvenirNext-DemiBold")
    private let distanceText = SKLabelNode(fontNamed:"AvenirNext-Medium")
    private let place = SKLabelNode(fontNamed:"AvenirNext-Heavy")
    private let status = SKLabelNode(fontNamed:"AvenirNext-DemiBold")
    private let hint = SKLabelNode(fontNamed:"AvenirNext-DemiBold")
    private let mode = SKLabelNode(fontNamed:"AvenirNext-Heavy")
    private let map = SKCropNode()
    private let district = SKNode()
    private let beaches = SKNode()
    private var vesselMarks = [SKShapeNode]()
    private let parked = SKShapeNode(rectOf:CGSize(width:7,height:7),cornerRadius:1)
    private let playerDot = SKShapeNode(circleOfRadius:6)
    private let objectiveDot = SKShapeNode(circleOfRadius:5)
    private let bracket = SKShapeNode()
    private let flash = SKSpriteNode(color:.white,size:CGSize(width:1920,height:1080))

    init(world:World) {
        super.init(size:CGSize(width:1920,height:1080))
        scaleMode = .aspectFit
        backgroundColor = .clear
        let mapMask = SKShapeNode(rectOf:CGSize(width:254,height:286),cornerRadius:11)
        mapMask.fillColor = .white; mapMask.strokeColor = .clear
        map.maskNode = mapMask
        func plate(_ x: CGFloat,_ y:CGFloat,_ width:CGFloat,_ height:CGFloat) {
            let rect = SKShapeNode(rect:CGRect(x:x,y:y,width:width,height:height),cornerRadius:13)
            rect.fillColor = ink; rect.strokeColor = SKColor(white:0.88,alpha:0.14); rect.lineWidth = 2
            addChild(rect)
        }
        func label(_ node:SKLabelNode,_ x:CGFloat,_ y:CGFloat,_ point:CGFloat,_ color:SKColor, align:SKLabelHorizontalAlignmentMode = .left) {
            node.fontSize = point; node.fontColor = color; node.position = CGPoint(x:x,y:y)
            node.horizontalAlignmentMode = align; node.verticalAlignmentMode = .center
            addChild(node)
        }
        plate(70,884,674,134); plate(1592,86,254,286)
        plate(70,67,1395,56)
        label(title,96,984,28,gold); label(objective,96,940,29,ivory); label(distanceText,96,902,19,muted)
        label(place,1719,346,19,mint,align:.center); place.text = L10nString("game.title").uppercased()
        label(hint,96,95,20,ivory)
        label(status,960,158,29,mint,align:.center)
        label(mode,1719,111,19,ivory,align:.center)
        map.position = CGPoint(x:1719,y:225)
        addChild(map)
        func point(_ p:Vec) -> CGPoint { CGPoint(x:Double(p.x)*0.82,y:Double(-p.y)*0.82) }
        let water = SKShapeNode(rectOf:CGSize(width:254,height:286),cornerRadius:10)
        water.fillColor = SKColor(red:0.07,green:0.29,blue:0.40,alpha:1)
        water.strokeColor = .clear
        map.addChild(water)
        map.addChild(district)
        district.addChild(beaches)
        for outline in Coast.shores(low:world.roads.low,high:world.roads.high) {
            let path = CGMutablePath()
            if let first = outline.first {
                path.move(to:point(first))
                for p in outline.dropFirst() { path.addLine(to:point(p)) }
                path.closeSubpath()
            }
            let land = SKShapeNode(path:path)
            land.fillColor = SKColor(red:0.70,green:0.65,blue:0.54,alpha:0.94)
            land.strokeColor = SKColor(red:0.88,green:0.82,blue:0.68,alpha:0.88)
            land.lineWidth = 1.1
            district.insertChild(land,at:0)
        }
        for site in Coast.beaches {
            let mark = SKShapeNode(circleOfRadius:4)
            mark.fillColor = ivory
            mark.strokeColor = .black
            mark.position = point(site.center)
            beaches.addChild(mark)
        }
        let blockPath = CGMutablePath()
        for block in world.roads.blocks where block.outline.count >= 3 {
            blockPath.move(to:point(block.outline[0]))
            for corner in block.outline.dropFirst() { blockPath.addLine(to:point(corner)) }
            blockPath.closeSubpath()
        }
        let blockShape = SKShapeNode(path:blockPath)
        blockShape.fillColor = SKColor(red:0.15,green:0.23,blue:0.22,alpha:0.72)
        blockShape.strokeColor = SKColor(red:0.54,green:0.65,blue:0.61,alpha:0.72)
        blockShape.lineWidth = 0.8
        district.addChild(blockShape)
        for pier in Marina.piers {
            let mark = SKShapeNode(rectOf:CGSize(width:CGFloat(pier.half.x)*1.64,height:CGFloat(pier.half.y)*1.64))
            mark.fillColor = ivory
            mark.strokeColor = .clear
            mark.position = point(pier.center)
            beaches.addChild(mark)
        }
        for coastal in [false,true] {
            let path = CGMutablePath()
            for road in world.roads.links where (road.surface == .bridge || road.low.x > world.extent) == coastal {
                path.move(to:point(road.sections[0].center))
                for row in road.sections.dropFirst() { path.addLine(to:point(row.center)) }
            }
            let roads = SKShapeNode(path:path)
            roads.lineWidth = 6
            roads.strokeColor = SKColor(white:0.65,alpha:coastal ? 1 : 0.60)
            (coastal ? beaches : district).addChild(roads)
        }
        let junction = HarborCircle.market
        let rim = SKShapeNode(circleOfRadius:CGFloat(junction.island)*0.82+2)
        rim.position = point(junction.center)
        rim.strokeColor = SKColor(white:0.65,alpha:0.7)
        rim.lineWidth = 3.5
        rim.fillColor = SKColor(red:0.15,green:0.38,blue:0.26,alpha:1)
        district.addChild(rim)
        let buildings = CGMutablePath()
        for lot in world.lots {
            let h = lot.size/2
            let corners = [Vec(-h.x,-h.y),Vec(h.x,-h.y),Vec(h.x,h.y),Vec(-h.x,h.y)]
                .map { point(lot.center+lot.transform.rotate($0)) }
            buildings.move(to:corners[0])
            for corner in corners.dropFirst() { buildings.addLine(to:corner) }
            buildings.closeSubpath()
        }
        let lotShape = SKShapeNode(path:buildings)
        lotShape.fillColor = SKColor(white:0.73,alpha:0.28)
        lotShape.strokeColor = SKColor(white:0.88,alpha:0.32)
        lotShape.lineWidth = 0.7
        district.addChild(lotShape)
        for boat in world.fleet.vessels {
            let mark = SKShapeNode(rectOf:CGSize(width:boat.large ? 6 : 4,height:boat.large ? 13 : 7),cornerRadius:2)
            mark.fillColor = SKColor(red:0.36,green:0.90,blue:1,alpha:1)
            mark.strokeColor = ink
            map.addChild(mark)
            vesselMarks.append(mark)
        }
        if let bank = world.bank {
            let mark = SKShapeNode(rectOf:CGSize(width:11,height:11),cornerRadius:2)
            mark.position = point(bank.room.lot.center)
            mark.fillColor = SKColor(red:0.11,green:0.51,blue:0.29,alpha:1)
            mark.strokeColor = ivory
            let sign = SKLabelNode(text:"$")
            sign.fontName = "AvenirNext-Heavy"
            sign.fontSize = 10
            sign.verticalAlignmentMode = .center
            mark.addChild(sign)
            district.addChild(mark)
        }
        for (dot,c) in [(objectiveDot,gold),(parked,ivory),(playerDot,mint)] {
            dot.fillColor = c; dot.strokeColor = .black; dot.lineWidth = 2; map.addChild(dot)
        }
        let frame = CGMutablePath()
        for x:CGFloat in [-152,152] { for y:CGFloat in [-93,93] {
            frame.move(to:CGPoint(x:x*0.78,y:y)); frame.addLine(to:CGPoint(x:x,y:y)); frame.addLine(to:CGPoint(x:x,y:y*0.65))
        }}
        frame.move(to:CGPoint(x:-8,y:0)); frame.addLine(to:CGPoint(x:8,y:0))
        frame.move(to:CGPoint(x:0,y:-8)); frame.addLine(to:CGPoint(x:0,y:8))
        bracket.path = frame; bracket.strokeColor = ivory; bracket.lineWidth = 4
        bracket.position = CGPoint(x:960,y:540); addChild(bracket)
        flash.position = CGPoint(x:960,y:540); flash.alpha = 0; flash.zPosition = 40; addChild(flash)
    }
    required init?(coder:NSCoder) { nil }
    func update(world:World,hint controls:String,aspect:Float) {
        title.text = world.missions.mission?.title ?? L10nString("harbor.hud.assignment_complete")
        objective.text = world.missions.step?.objective ?? L10nString("harbor.hud.free_roam_objective")
        let p = world.player.position
        let range = max(abs(p.x),abs(p.y))
        let coastal = range > 100
        let scale = coastal ? 95/Double(max(world.vessel == nil ? 202 : 288,range)) : 0.82
        district.setScale(CGFloat(scale/0.82))
        beaches.isHidden = !coastal
        func point(_ p:Vec) -> CGPoint { CGPoint(x:Double(p.x)*scale,y:Double(-p.y)*scale) }
        for (i,boat) in world.fleet.vessels.enumerated() {
            let mark = vesselMarks[i]
            mark.isHidden = !coastal || world.captain == i || (boat.lane != nil && world.vessel == nil)
            if !mark.isHidden {
                mark.position = point(boat.position)
                mark.isHidden = max(abs(mark.position.x),abs(mark.position.y)) > 96
                mark.zRotation = CGFloat(-boat.yaw)
                mark.alpha = boat.lane == nil ? 1 : 0.55
            }
        }
        parked.isHidden = true
        if coastal && world.player.activity == .onFoot,
           let car = world.cars.first(where:{ $0.id == world.lastCar }) {
            parked.isHidden = false
            parked.position = point(car.position)
        }
        if let target = world.target {
            let steps = world.missions.mission?.steps.count ?? 1
            distanceText.text = String(format:L10nString("harbor.hud.objective_distance"),
                                       world.missions.stepIndex+1,steps,Int(distance(world.player.position,target)))
            objectiveDot.position = point(target)
            objectiveDot.isHidden = false
        } else {
            let airport = world.aircraft.position
            distanceText.text = world.aircraftOccupied
                ? L10nString("harbor.hud.free_flight")
                : String(format:L10nString("harbor.hud.free_roam_distance"),
                         Int(distance(world.player.position,airport)))
            objectiveDot.position = point(airport)
            objectiveDot.isHidden = world.aircraftOccupied
        }
        playerDot.position = point(p)
        bracket.isHidden = !world.photoMode
        let shotReady = world.photoMode && world.targetID.map { world.photoTargets(aspect:aspect).contains($0) } == true
        bracket.strokeColor = shotReady ? mint : ivory
        status.text = world.toast.isEmpty ? "" : L10nString(world.toast)
        mode.text = world.photoMode ? L10nString("harbor.hud.viewfinder") : world.currentCar.map {
            String(format:L10nString("harbor.hud.speed_kmh"),Int(abs($0.speed)*3.6))
        } ?? L10nString("harbor.hud.on_foot")
        if !world.photoMode && world.resting { mode.text = L10nString("harbor.hud.resting") }
        if !world.photoMode && world.swimming { mode.text = L10nString("harbor.hud.swimming") }
        if let boat = world.vessel {
            let format = boat.large ? L10nString("harbor.hud.liner") : L10nString("harbor.hud.launch")
            mode.text = String(format:format,Int(abs(boat.speed)*1.944))
        }
        if world.aircraftOccupied {
            let plane = world.aircraft
            mode.text = String(format:L10nString("harbor.hud.aircraft_readout"),
                               Int(abs(plane.speed)*3.6),Int(plane.height))
        }
        hint.text = controls
    }
    func shutter() {
        flash.removeAllActions()
        flash.alpha = 0.68; flash.run(.fadeOut(withDuration:0.23))
    }
}
