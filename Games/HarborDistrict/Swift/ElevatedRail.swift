import Foundation
import simd

/// A local survey may include elevated paths and the frames that carry them.
struct ElevatedRail: Decodable {
    struct Track: Decodable {
        let points: [Vec]
        let phase, speed, headway: Float
    }
    struct Station: Decodable {
        struct Stair: Decodable {
            let low, high: Vec
            let width: Float
        }
        struct Platform: Decodable {
            let start, end, offset, width: Float
            let shelter, tactile: Bool
        }
        struct Bridge: Decodable {
            let offset, width: Float
            let covered: Bool
        }
        let platforms: [Platform]
        let bridges: [Bridge]
        let name: String
        let center, along: Vec
        let stairs: [Stair]
        static let mezzanine: Float = 4.66
    }

    static let columnHalfWidth: Float = 0.26
    static let columnHalfDepth: Float = 0.32
    let height: Float
    let tracks: [Track]
    let portals: [[Vec]]
    let stations: [Station]

    static func load(_ directory: URL,low: Vec,high: Vec) throws -> Self? {
        let url = directory.appendingPathComponent("elevated-rail.json")
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        guard let rail = try JSONDecoder().decode(Self?.self,from:Data(contentsOf:url)) else { return nil }
        func inside(_ p: Vec) -> Bool { all(p .>= low) && all(p .<= high) }
        guard (5...15).contains(rail.height), (1...8).contains(rail.tracks.count),
              rail.tracks.allSatisfy({ track in
                  (2...4096).contains(track.points.count) && track.points.allSatisfy(inside) &&
                  zip(track.points,track.points.dropFirst()).allSatisfy({ distance($0,$1)>0.001 }) &&
                  (2...25).contains(track.speed) && (15...600).contains(track.headway) && track.phase.isFinite
              }), rail.portals.count<=512, rail.portals.allSatisfy({ portal in
                  portal.count==2 && portal.allSatisfy(inside) && (4...22).contains(distance(portal[0],portal[1]))
              }) else { throw CocoaError(.fileReadCorruptFile) }
        for station in rail.stations {
            guard !station.name.isEmpty, inside(station.center), abs(length(station.along)-1)<0.001,
                  station.platforms.count==2, station.platforms.allSatisfy({
                      $0.start<0 && $0.end>0 && $0.end-$0.start<=length(high-low) &&
                      $0.width>=1 && abs($0.offset)>$0.width/2
                  }), station.bridges.allSatisfy({ bridge in
                      bridge.width>0 && station.platforms.allSatisfy { $0.start<bridge.offset && bridge.offset<$0.end }
                  }),
                  (2...8).contains(station.stairs.count), station.stairs.allSatisfy({
                      inside($0.low) && inside($0.high) && (1.5...2.6).contains($0.width) &&
                      (5...14).contains(distance($0.low,$0.high))
                  }) else { throw CocoaError(.fileReadCorruptFile) }
        }
        return rail
    }

    var columns: [CityMap.Building] {
        let supports = portals.flatMap { portal in
            let across = simd_normalize(portal[1]-portal[0])
            let width = across*Self.columnHalfWidth
            let depth = Vec(-across.y,across.x)*Self.columnHalfDepth
            return portal.map { foot in
                let corners = [foot-width-depth,foot+width-depth,foot+width+depth,foot-width+depth]
                return CityMap.Building(points:corners,ends:[4],bottom:0,top:height-0.65,
                                              low:corners.reduce(foot,simd_min),high:corners.reduce(foot,simd_max))
            }
        }
        let flights: [CityMap.Building] = stations.flatMap(\.stairs).map { stair in
            let u = simd_normalize(stair.high-stair.low)
            let v = Vec(-u.y,u.x)*stair.width/2
            let points = [stair.low-v,stair.high-v,stair.high+v,stair.low+v]
            return CityMap.Building(points:points,ends:[4],bottom:0,top:Station.mezzanine,
                                          low:points.reduce(stair.low,simd_min),high:points.reduce(stair.low,simd_max))
        }
        return supports+flights
    }
}
