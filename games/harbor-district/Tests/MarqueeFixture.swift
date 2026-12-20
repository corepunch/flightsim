import Foundation
#if canImport(HarborSimulation)
@testable import HarborSimulation
#endif

/// Survey inputs shared by the geometry checks and street-level review.
/// The generator selects the sign from the trade and available frontage.
enum MarqueeFixture: String, CaseIterable {
    case cinema, theatre, deli, hotel, market

    func plan(mirrored: Bool = false) throws -> RegionalBuilding {
        let width: Float = self == .hotel ? 24 : (self == .deli ? 7 : 16)
        let trade = rawValue.capitalized
        let kind: RegionalBuilding.Shop.Kind
        switch self {
        case .cinema,.theatre: kind = .services
        case .hotel: kind = .hotel
        default: kind = .retail
        }
        let use: RegionalBuilding.Use = self == .hotel ? .hotel : .retail
        let style: RegionalBuilding.Style = self == .market ? .weathered : .historic
        let seed: UInt8 = self == .theatre ? 2 : 1
        var data = Data()
        func floats(_ values: Float...) { values.withUnsafeBytes { data.append(contentsOf:$0) } }
        func bytes(_ values: UInt8...) { data.append(contentsOf:values) }
        floats(-0.2,16,0)
        bytes(seed,0,0,0,UInt8(style.rawValue),4,0,UInt8(use.rawValue)|64,1,0,2,0)
        bytes(0,212,212,212,0,1,UInt8(kind.rawValue),UInt8(trade.utf8.count))
        floats(1)
        data.append(contentsOf:trade.utf8)
        bytes(4,0)
        floats(0,0,width,0,width,14,0,14)
        floats(0,0,width,0,-0.2,16)
        bytes(1,255,255,255,255)
        floats(0,0,2.52)
        bytes(0,0)
        floats(0)
        let pairs = Int(width/6), pitch = (width-2.2)/Float(2*pairs)
        bytes(UInt8(2*pairs+1),0)
        for i in 0...2*pairs {
            let door = i == pairs
            let x = Float(min(i,pairs))*pitch+(i>pairs ? 2.2+Float(i-pairs-1)*pitch : 0)
            floats(x+0.12,x+(door ? 2.2 : pitch)-0.12,door ? 0.1 : 0.32)
            bytes(door ? (self == .hotel ? 34 : 13) : 3,UInt8(i),UInt8(i),55)
        }
        let count = Int(width/3)
        floats(0,width)
        bytes(UInt8(count),0)
        data.append(Data(repeating:210,count:count))
        if mirrored { floats(0,14,0,0,-0.2,16) }
        else { floats(width,0,width,14,-0.2,16) }
        bytes(2,255,255,255,255)
        floats(0,14)
        bytes(4,0)
        data.append(Data(repeating:160,count:8))
        var reader = MeshReader(data:data)
        return try RegionalBuilding(&reader)
    }
}
