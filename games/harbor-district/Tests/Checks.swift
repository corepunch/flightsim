import Darwin
@testable import HarborSimulation
import Metal

@main
enum HarborChecks {
    static func main() throws {
        guard let group = CommandLine.arguments.dropFirst().first else {
            fputs("Run games/harbor-district/Tests/check.sh to check all groups.\n",stderr)
            exit(EXIT_FAILURE)
        }
        if group == "geometry" {
            try BuildingTests.checkGeometry()
            return
        }
        // Without a device SCNRenderer can silently leave every sedan stationary.
        guard MTLCreateSystemDefaultDevice() != nil else {
            fputs("Harbor physics requires Metal. Run games/harbor-district/Tests/check.sh with access to a Metal device.\n", stderr)
            exit(EXIT_FAILURE)
        }
        if group == "--check-metal" { return }
        try HarborData.selectMap(nil)
        let trafficGroups = ["district","buildings","simulation"]
        precondition(trafficGroups.contains(group) || group == "playthrough")
        if group == "district" { try DistrictTests.check() }
        if group == "buildings" {
            try BuildingTests.check()
        }
        if group == "simulation" {
            try PedestrianTests.check()
        }
        if group == "playthrough" { try Playthrough.check() }
        // Share the full laps across processes that already have the survey in memory.
        for (index,name) in trafficGroups.enumerated() where group == name {
            try TrafficTests.check(shard:index,count:trafficGroups.count)
        }
    }
}
