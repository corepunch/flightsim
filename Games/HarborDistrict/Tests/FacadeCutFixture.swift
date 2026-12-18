#if canImport(HarborSimulation)
@testable import HarborSimulation
#endif

/// The review and the area check share a ten-metre section of wall.
enum FacadeCutFixture {
    static let wall = FacadeRect(l:0,r:10,b:0,t:4)
    static let window = FacadeCut(rect:.init(l:0,r:1,b:1,t:3),depth:0.22)
    static let arch = FacadeCut(rect:.init(l:2,r:4,b:0,t:3),depth:2.55,arched:true)
    static let garage = FacadeCut(rect:.init(l:5,r:9,b:0,t:3),depth:11.5)
    static let cuts = [window,arch,garage]
}
