@main
enum HarborChecks {
    static func main() throws {
        let group = CommandLine.arguments.dropFirst().first
        precondition(group == nil || group == "district" || group == "playthrough")
        if group != "playthrough" {
            try DistrictTests.check()
            try PlacementTests.check()
            try PedestrianTests.check()
            try FleetTests.check()
            try InteriorTests.check()
            FlightChecks.check()
        }
        if group != "district" { try Playthrough.check() }
    }
}
