import Foundation
import SceneKit
import simd

@main struct ReviewStreetAO {
    static func main() throws {
        let map = try CityMap.packaged.get()
        let box = HarborAOBox(low:[0,0,-1],high:[1,2,1])
        let near: SIMD3<Float> = [-0.1,0,0]
        let floor: SIMD3<Float> = [0,1,0]
        [box,box].withUnsafeBufferPointer { boxes in
            let shadow = HarborContactVisibility(near,floor,boxes.baseAddress,1)
            precondition(shadow < 1 && shadow == HarborContactVisibility(near,floor,boxes.baseAddress,2))
            precondition(HarborContactVisibility([-2,0,0],floor,boxes.baseAddress,1) == 1)
        }
        for key in [55,56] {
            let plans = try map.architecture.plans(key)
            let street = try map.archive.mesh(key,.base)!
            // Road strips store visibility in red. Walls pack the finish
            // and weathering coordinates into RGB and visibility into alpha.
            func check(_ mesh: CityMesh, walls: Bool) {
                mesh.colors.withUnsafeBytes { bytes in
                    let values = bytes.bindMemory(to:SIMD4<Float>.self)
                    precondition(values.count == mesh.vertices.count/CityMesh.stride)
                    var shaded = false, open = false
                    for group in mesh.groups where !walls || (12...27).contains(group.slot) ||
                        CityMesh.isFittedFacade(group.slot) {
                        group.indices.withUnsafeBytes { data in
                            for i in data.bindMemory(to:UInt32.self) {
                                let color = values[Int(i)]
                                let light = walls ? color.w : color.x
                                // The sunlit curb lip has a 1.3 gain in TerrainPlan.
                                let maximum: Float = !walls && group.slot==3 ? 1.3 : 1
                                precondition((0...maximum).contains(light))
                                shaded = shaded || light<0.95
                                open = open || light>0.95
                            }
                        }
                    }
                    precondition(shaded && open)
                }
            }
            check(street,walls:false)
            for level in [BuildingDetail.close,.flat,.skyline] {
                check(LCBuildingGenerator.generate(plans,detail:level).shell!,walls:true)
            }
        }
        print("PASS: contact falloff, overlapping solids, street visibility and near and distant wall shading.")
    }
}
