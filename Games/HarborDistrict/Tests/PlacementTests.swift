import Foundation

struct PlacementTests {
    static func check() throws {
        let authored = try HarborDistrictDefinition.bundled()
        let id = "r1c1.corner"
        let original = authored.lots.first { $0.placementID == id }!
        precondition(authored.lots.count == 59 && authored.catalog.byID.count < authored.lots.count)
        precondition(original.definitionID == "corner-shop" && original.business?.title == "MERCER DELI")
        precondition(original.kind == .commercial && original.height == 9.6 && original.style == 0)
        let port = authored.lots.first { $0.placementID == "r2c3.corner" }!
        precondition(port.kind == .warehouse && port.height == 7.5 && port.style == 2)
        let porch = original.southPorch!
        precondition(original.solids.count == 4 && original.solids.allSatisfy { $0.placementID == id })

        let yaw: Float = .pi/12
        let arbitrary = HarborPlacementTransform(placementID:"arbitrary-yaw",definitionID:original.definitionID,
                                                 x:13,z:41,yaw:yaw,seed:original.transform.seed)
        let rotated = Lot(transform:arbitrary,size:original.size,height:original.height,style:original.style,
                          kind:original.kind,business:nil)
        let local = Vec(original.size.x/2-0.08,-original.size.y/2+0.08)
        let worldPoint = rotated.center+arbitrary.rotate(local)
        let orientedSolid = rotated.solids[0]
        precondition(rotated.contains(worldPoint) && orientedSolid.contains(worldPoint))
        precondition(distance(arbitrary.unrotate(arbitrary.rotate(local)),local) < 0.0001)
        let broadphaseCorner = rotated.center+rotated.footprint/2-0.03
        precondition(!orientedSolid.contains(broadphaseCorner),"The AABB corner passed the oriented solid narrow phase")
        precondition(orientedSolid.intersects(from:rotated.center-arbitrary.rotate([rotated.size.x,0]),
                                               to:rotated.center+arbitrary.rotate([rotated.size.x,0])),
                     "A ray through a rotated lot missed its footprint")
        precondition(!orientedSolid.intersects(from:broadphaseCorner,to:broadphaseCorner),
                     "A point ray at the rotated AABB corner hit the solid")
        let cameraStart = SIMD3<Float>(rotated.center.x,rotated.height+2,rotated.center.y)
        let cameraEnd = SIMD3<Float>(rotated.center.x,-1,rotated.center.y)
        precondition(orientedSolid.rayEntry(from:cameraStart,to:cameraEnd,margin:0) != nil)
        let cameraCorner = SIMD3<Float>(broadphaseCorner.x,rotated.height+2,broadphaseCorner.y)
        precondition(orientedSolid.rayEntry(from:cameraCorner,to:cameraCorner-[0,rotated.height+3,0],margin:0) == nil)

        let arcLots = authored.lots.filter { $0.arc != nil }
        let circle = HarborCircle.market.center
        let c = cos(yaw), s = sin(yaw)
        func rotatedPlacement(_ transform: HarborPlacementTransform) -> HarborPlacementTransform {
            let offset = transform.position-circle
            let center = circle+Vec(c*offset.x+s*offset.y,-s*offset.x+c*offset.y)
            return HarborPlacementTransform(placementID:transform.placementID,definitionID:transform.definitionID,
                                            muralSide:transform.muralSide,x:center.x,z:center.y,
                                            yaw:transform.yaw+yaw,seed:transform.seed,frontage:transform.frontage)
        }
        let orbiting = try authored.replacingPlacements(authored.lots.map {
            $0.arc == nil ? $0.transform : rotatedPlacement($0.transform)
        })
        precondition(orbiting.lots.filter { $0.arc != nil }.count == arcLots.count,
                     "Orbiting the roundabout buildings broke their curved wall alignment")
        if let roomLot = authored.lots.first(where: { $0.kind == .terrace }) {
            let front = HarborPlacementTransform(placementID:roomLot.placementID,definitionID:roomLot.definitionID,
                                                 muralSide:roomLot.transform.muralSide,x:roomLot.transform.x,
                                                 z:roomLot.transform.z,yaw:roomLot.transform.yaw,
                                                 seed:roomLot.transform.seed,frontage:2)
            let withFrontage = try authored.replacingPlacements(authored.lots.map {
                $0.placementID == roomLot.placementID ? front : $0.transform
            })
            let authoredRoom = withFrontage.lots.first { $0.placementID == roomLot.placementID }!
            precondition(GroundFloor(authoredRoom)?.side == 2,"Explicit local frontage was ignored")
        }

        let moved = HarborPlacementTransform(placementID:id,definitionID:original.definitionID,
                                             x:22,z:36,yaw:.pi/2,seed:original.transform.seed)
        let hall = authored.lots.first { $0.size.x != $0.size.y }!
        let copy = HarborPlacementTransform(placementID:"new-hall",definitionID:hall.definitionID,
                                            x:-48,z:0,yaw:-.pi/2,seed:99)
        let placements = authored.lots.filter { $0.placementID != id }.map(\.transform)
        let edited = try authored.replacingPlacements([moved,copy]+placements)
        let layout = CityLayout(district:edited)
        let relocated = layout.lots[0], duplicate = layout.lots[1]
        precondition(duplicate.footprint == Vec(hall.size.y,hall.size.x))
        precondition(duplicate.business == nil && duplicate.kind == hall.kind)
        precondition(relocated.center == moved.position && relocated.transform == moved)
        precondition(relocated.business == original.business)
        let insideDoor = moved.position + moved.rotate([0,original.size.y/2-porch.depth/2])
        let behindDoor = insideDoor - moved.rotate([0,porch.depth])
        func blocked(_ p: Vec, height: Float) -> Bool {
            layout.sectors.containsSolid(from:p,to:p,margin:0) {
                $0.placementID == id && $0.base <= height && $0.height >= height &&
                $0.contains(p)
            }
        }
        precondition(!blocked(insideDoor,height:1) && blocked(insideDoor,height:porch.ceiling+0.1))
        precondition(blocked(behindDoor,height:1) && !blocked(original.center,height:1))

        let placement = #"{"placementID":"r1c1.corner","definitionID":"corner-shop","x":0,"z":0,"yaw":0,"seed":9}"#
        let porchData = #"{"placementID":"r1c1.corner","title":"Shop","subtitle":"Cafe","color":0,"signSides":[0],"porch":{"halfWidth":2,"depth":1000,"ceiling":2,"overhang":1}}"#
        for (placements,businesses) in [(placement+","+placement,""),
                                        ("",porchData),
                                        (placement.replacingOccurrences(of:"corner-shop",with:"wrong-recipe"),""),
                                        (placement.replacingOccurrences(of:"yaw\":0",with:"yaw\":30"),""),
                                        (placement.replacingOccurrences(of:"\"seed\":9",with:"\"seed\":9,\"frontage\":4"),""),
                                        (placement.replacingOccurrences(of:"x\":0",with:"x\":119"),""),
                                        (placement,porchData)] {
            let invalid = Data("""
                {"version":1,"blocks":[],"placements":[\(placements)],"businesses":[\(businesses)]}
                """.utf8)
            do {
                _ = try HarborDistrictDefinition.decode(invalid,catalog:authored.catalog)
                preconditionFailure("Accepted an invalid building placement")
            } catch HarborDistrictDefinition.DefinitionError.invalidPlacements {}
        }
        let model = #"{"id":"shop","kind":"commercial","width":13,"depth":10,"height":6,"style":1}"#
        for models in [model+","+model,model.replacingOccurrences(of:"13",with:"0"),
                       model.replacingOccurrences(of:"style\":1",with:"style\":6")] {
            let data = Data("{\"version\":1,\"definitions\":[\(models)]}".utf8)
            do {
                _ = try BuildingCatalog.decode(data)
                preconditionFailure("Accepted an invalid building catalog")
            } catch HarborDistrictDefinition.DefinitionError.invalidCatalog {}
        }
        print("PASS: reusable definitions, stable business IDs and rotated porch collision.")
    }
}
