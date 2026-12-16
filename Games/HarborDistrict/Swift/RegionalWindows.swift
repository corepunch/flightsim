import Foundation
import simd

extension ElevationBuilder {
    /// One aperture drives the distant photograph, close glass and its backing.
    func window(_ batch: CityBatch,_ l: Float,_ r: Float,_ b: Float,_ t: Float,
                _ z: Float,_ depth: Float,_ room: Int,_ tile: Int,_ layout: Int,
                ground: Bool = false,privacy: Bool = false) {
        let seed = plan.seed+Int(round(l*13))+Int(round(b*17))
        let wear = privacy ? 3 : max(0,plan.wear-(seed%6==0 ? 1 : 0)-(ground && layout != 0 ? 1 : 0))
        guard close else {
            let cell = Vec(Float(tile%8+8*(wear%2)),Float(tile/8+16*(wear/2)))
            let grid = Vec(16,32)
            panel(batch,CityMesh.streetWindow,l,r,b,t,0,Vec(repeating:0.8125)/grid,(cell+0.09375)/grid)
            return
        }
        let deep = plan.style == .historic || plan.style == .office || plan.style == .tenement
        let inset = z+(depth==0 ? 0 : ground ? 0.14 : deep ? 0.22 : 0.16)
        let pane = inset-0.008
        // Interior projection is disabled until large showcase windows need it.
        // interior(batch,l,r,b,t,inset,z+depth,room)
        panel(batch,31,l,r,b,t,inset,[1,1])
        let exposure = ground ? (arcade ? 32 : 64) : privacy ? 58 : 45+10*(room%5)
        let shift = (plan.seed+Int(round(l*7))+Int(round(t*11))) & 7
        panel(batch,45,l,r,b,t,pane,[0.75,0.75],[Float(exposure)+0.125,Float(shift*4+wear)+0.125])

        let material: Int
        switch layout {
        case 0,5,14: material = 7
        case 6,12: material = 50
        case 4: material = 6
        default: material = 11
        }
        if depth>0 {
            let jamb = layout<=2 ? inset : pane-0.035
            let rail = layout<=2 ? inset : jamb-0.025
            side(batch,material,l,b,t,z,jamb)
            side(batch,material,r,b,t,jamb,z)
            slab(batch,material,l,r,t,rail,z)
            if layout != 0 { slab(batch,material,l,r,b,z,rail) }
        }
        if layout == 0 {
            ledge(batch,l-0.065,r+0.065,b,0.16,0.105,inset)
        }
        frame(batch,l,r,b,t,pane,layout,material)
    }

    /// The room shader unpacks the face number and room index from UVs.
    private func interior(_ batch: CityBatch,_ l: Float,_ r: Float,_ b: Float,_ t: Float,
                          _ z: Float,_ end: Float,_ room: Int) {
        let size = Vec(repeating:Float(0.75))
        let cell = Vec(Float(room)+0.125,0.125)
        face(batch,28,[l,b,end],[l,t,end],[r,t,end],[r,b,end],[0,0,-1],size,cell)
        guard end>z else { return }
        // The floor and right return reverse the depth coordinate.
        face(batch,28,[l,t,end],[l,t,z],[r,t,z],[r,t,end],[0,-1,0],size,cell+[0,1])
        face(batch,28,[l,b,z],[l,b,end],[r,b,end],[r,b,z],[0,1,0],[0.75,-0.75],cell+[0,2.75])
        face(batch,28,[l,b,z],[l,t,z],[l,t,end],[l,b,end],[1,0,0],size,cell+[0,3])
        face(batch,28,[r,b,end],[r,t,end],[r,t,z],[r,b,z],[-1,0,0],[-0.75,0.75],cell+[0.75,4])
    }

    private func frame(_ batch: CityBatch,_ l: Float,_ r: Float,_ b: Float,_ t: Float,
                       _ pane: Float,_ layout: Int,_ material: Int) {
        let w = r-l, h = t-b, front = pane-0.035
        func stile(_ x: Float,_ width: Float = 0.064,_ low: Float = 0) {
            fin(batch,material,l+x-width/2,l+x+width/2,b+low,t,front,pane)
        }
        func rail(_ y: Float,_ height: Float = 0.065) {
            let edge = front-0.025
            panel(batch,material,l,r,b+y,b+y+height,edge)
            slab(batch,material,l,r,b+y,front,edge)
            slab(batch,material,l,r,b+y+height,edge,front)
        }
        if layout==0 {
            let edge: Float = 0.055
            panel(batch,material,l,l+edge,b,t,front)
            panel(batch,material,r-edge,r,b,t,front)
            panel(batch,material,l+edge,r-edge,b,b+edge,front)
            if w>=1.5 && w>=h*0.7 {
                let x = (l+r)/2
                fin(batch,material,x-0.032,x+0.032,b+edge,t-edge,front,pane)
            } else if h>1.65 {
                rail(h*0.72)
            }
            panel(batch,material,l+edge,r-edge,t-edge,t,front)
            return
        }
        if layout==1 || layout==2 {
            let n = layout==1 ? 3 : 2
            for i in 1..<n { stile(w*Float(i)/Float(n)) }
            rail(h-0.38)
            return
        }
        let door = layout>=12
        let jamb: Float = door ? 0.075 : 0.045
        stile(jamb/2,jamb); stile(w-jamb/2,jamb)
        rail(h-jamb,jamb); rail(0,door ? 0.18 : jamb)
        switch layout {
        case 4:
            let side = min(0.43,w*0.22)
            stile(side,0.055); stile(w-side,0.055)
        case 5:
            stile(w/2,0.085); rail(h*0.47,0.082)
        case 6,9:
            let cafe = layout==6
            let n = (cafe ? [3,5,7] : [2,3,5])[w<2.1 ? 0 : w<3.2 ? 1 : 2]
            for i in 1..<n { stile(w*Float(i)/Float(n),cafe ? 0.038 : 0.042,cafe ? h-0.41 : 0) }
            if cafe { rail(h-0.44) }
            else { rail(h/3,0.042); rail(h*2/3,0.042) }
        case 12...14:
            let meeting = layout==13 ? w/2 : layout==14 ? w-0.95 : w
            if layout != 12 { stile(meeting,0.09) }
            rail(h-0.33,0.08)
            let offsets: [Float] = layout==13 ? [-0.025,0.025] : [layout==14 ? 0.025 : -0.04]
            for offset in offsets {
                let x = l+meeting+offset, finish = material==7 ? 11 : 7
                fin(batch,finish,x-0.014,x+0.014,b+0.82,b+1.23,front-0.055,front)
                slab(batch,finish,x-0.014,x+0.014,b+0.82,front,front-0.055)
                slab(batch,finish,x-0.014,x+0.014,b+1.23,front-0.055,front)
            }
        default: break
        }
    }
}
