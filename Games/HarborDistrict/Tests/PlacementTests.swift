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
        let insideDoor = moved.position + Vec(original.size.y/2-porch.depth/2,0)
        let behindDoor = insideDoor - Vec(porch.depth,0)
        func blocked(_ p: Vec, height: Float) -> Bool {
            layout.sectors.containsSolid(from:p,to:p,margin:0) {
                $0.placementID == id && $0.base <= height && $0.height >= height &&
                p.x > $0.lower.x && p.x < $0.upper.x && p.y > $0.lower.y && p.y < $0.upper.y
            }
        }
        precondition(!blocked(insideDoor,height:1) && blocked(insideDoor,height:porch.ceiling+0.1))
        precondition(blocked(behindDoor,height:1) && !blocked(original.center,height:1))

        let placement = #"{"placementID":"r1c1.corner","definitionID":"corner-shop","x":0,"z":0,"yaw":0,"seed":9}"#
        let porchData = #"{"placementID":"r1c1.corner","title":"Shop","subtitle":"Cafe","color":0,"signSides":[0],"porch":{"halfWidth":2,"depth":1000,"ceiling":2,"overhang":1}}"#
        for (placements,businesses) in [(placement+","+placement,""),
                                        ("",porchData),
                                        (placement.replacingOccurrences(of:"corner-shop",with:"wrong-recipe"),""),
                                        (placement.replacingOccurrences(of:"yaw\":0",with:"yaw\":1"),""),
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
