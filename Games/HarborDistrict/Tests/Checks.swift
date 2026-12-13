@main
enum HarborChecks {
    static func main() throws {
        try DistrictTests.check()
        try PlacementTests.check()
        try PedestrianTests.check()
        try FleetTests.check()
        try InteriorTests.check()
        FlightChecks.check()
        try Playthrough.check()
    }
}
