import CoreText
import SceneKit

/// Material slots are shared with the three authoring modules under Tools.
enum CityMaterials {
    /// Window vertices encode whole tile cells and the fractional
    /// position inside the opening, including on broken panes.
    private static func glazing(_ image: FacadeImage) -> SCNMaterial {
        let fit = image.fit
        // Binding the same property to diffuse and the custom sampler turns panes white.
        let surface = SCNMaterial()
        surface.lightingModel = .constant
        surface.shaderModifiers = [.geometry:RoomProjection.windowGeometry,.surface:"""
        #pragma arguments
        texture2d<float> facadePhoto;
        texture2d<float> panes;
        float4 openingBounds;
        float3 bayGrid;
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));
        float2 code = _surface.diffuseTexcoord;
        float2 pane = saturate((fract(code)-0.125)/0.75);
        \(RoomProjection.windowVisibility)
        float2 bay = floor(code);
        float3 backing;
        if (bay.y < bayGrid.y) {
            float2 uv = (bay+mix(openingBounds.xy,openingBounds.zw,pane))/bayGrid.xy;
            backing = facadePhoto.sample(tiled,uv).rgb;
        } else {
            bay.y -= bayGrid.y;
            backing = panes.sample(tiled,(bay+0.04+0.92*pane)/bayGrid.z).rgb;
        }
        _surface.diffuse.rgb = backing*visibility;
        """]
        // Uniforms let every building reuse the same compiled Metal shader.
        let bounds = SIMD4(fit.left,fit.head,fit.right,fit.sill)
        surface.setValue(NSValue(scnVector4:SCNVector4(bounds)),forKey:"openingBounds")
        surface.setValue(NSValue(scnVector3:SCNVector3(SIMD3(fit.grid,8))),forKey:"bayGrid")
        surface.setValue(windowSheet,forKey:"panes")
        surface.setValue(ArchitecturePhotos.facades[image.rawValue].diffuse,forKey:"facadePhoto")
        return surface
    }

    private static let windowLight = """
        float3 daylight = float3(0.82,0.94,1.0)*mix(1.16,0.64,pane.y);
        float3 blind = float3(2.38,1.87,1.24);
        float3 transmission = cell == 2 ? blind : daylight*(cell == 4 ? 0.37 : 0.82);
        """

    private static let windowSheet: SCNMaterialProperty = {
        let photo = ArchitecturePhotos.glazing.diffuse.contents!
        let sheet = SCNMaterialProperty(contents:photo)
        sheet.mipFilter = .linear
        return sheet
    }()

    private static func tint(_ source: SCNMaterial, _ color: UInt32) -> SCNMaterial {
        let m = source.copy() as! SCNMaterial
        m.multiply.contents = paint(color)
        m.isDoubleSided = true
        return m
    }

    private static func enamel(_ color: UInt32) -> SCNMaterial {
        let m = material(color)
        m.isDoubleSided = true
        return m
    }

    // Let the steel seams and exposed patches show through the painted casing.
    private static func awning(_ color: UInt32, striped: Bool = false) -> SCNMaterial {
        let m = tint(ArchitecturePhotos.steel,color)
        let stripe = striped ? """
        float u = _surface.diffuseTexcoord.x / (0.46*\(Float(m.diffuse.contentsTransform.m11)));
        float spread = max(0.005,fwidth(u));
        float ivory = smoothstep(0.27-spread,0.27+spread,abs(fract(u)-0.5));
        dye = mix(dye,float3(0.96,0.84,0.60),mix(ivory,0.46,smoothstep(0.2,0.55,spread)));
        """ : ""
        m.shaderModifiers = [.surface:"""
        #pragma body
        float3 dye = _surface.multiply.rgb;
        \(stripe)
        float3 plate = _surface.diffuse.rgb;
        float wear = smoothstep(0.025,0.19,plate.g);
        _surface.diffuse.rgb = dye*(0.33+1.05*wear)+plate*(0.32+0.48*wear);
        _surface.multiply.rgb = 1.0;
        """]
        return m
    }

    // Narrow courses keep the aggregate at the same scale on the top,
    // nose and underside. A second photo breaks up long runs of stone.
    private static let stone: SCNMaterial = {
        let m = ArchitecturePhotos.deck.copy() as! SCNMaterial
        m.name = "CityMap:weathered-stone"
        m.diffuse.wrapT = .clamp
        m.isDoubleSided = true
        m.multiply.contents = paint(0xBEB6A7)
        m.setValue(ArchitecturePhotos.plaster.diffuse,forKey:"plaster")
        m.setValue(ArchitecturePhotos.cast.diffuse,forKey:"patina")
        m.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> plaster;
        texture2d<float> patina;
        #pragma body
        \(SurfaceTile.stripSampler)
        float2 uv = _surface.diffuseTexcoord;
        float mineral = patina.sample(stripTile,uv*float2(0.42,0.65)).g;
        float pores = patina.sample(stripTile,uv*1.73).g;
        float shade = 0.74+0.39*smoothstep(0.045,0.115,mineral);
        float grain = 0.84+0.30*smoothstep(0.05,0.115,pores);
        float3 finish = plaster.sample(stripTile,uv).rgb*_surface.multiply.rgb;
        float3 stone = _surface.diffuse.rgb*float3(1.48,1.52,1.69)*shade*grain;
        float edge = 1.0+0.12*(1.0-smoothstep(0.0,0.015,uv.y));
        _surface.diffuse.rgb = mix(finish,stone,0.5)*edge;
        _surface.multiply.rgb = 1.0;
        """]
        return m
    }()

    // World-space grain and saw cuts stay continuous where neighbouring
    // foundations share a slab or the ground crosses a streaming boundary.
    private static let groundConcrete: SCNMaterial = {
        let slab = ArchitecturePhotos.deck.copy() as! SCNMaterial
        slab.name = "CityMap:ground-concrete"
        StreetWeather.bind(slab)
        slab.setValue(ArchitecturePhotos.cast.diffuse,forKey:"stains")
        slab.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> stains;
        \(StreetWeather.arguments)
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        \(StreetWeather.concrete)
        float3 grain = _surface.diffuse.rgb;
        float3 stain = stains.sample(tiled,p/8.5).rgb;
        float2 cut = abs(fract(p/3.0+0.5)-0.5)*3.0;
        float2 width = max(fwidth(p),float2(0.002));
        float2 joint = (1.0-smoothstep(float2(0.0),width+0.012,cut))*saturate(0.025/width);
        float3 cement = mix(grain,stain,0.10);
        float seam = max(joint.x,joint.y);
        _surface.diffuse.rgb = (cement*0.70+float3(0.14,0.15,0.16))*weather*(1.0-0.44*seam);
        _surface.diffuse.rgb *= 1.0-0.68*crack-0.25*chip;
        """]
        return slab
    }()

    private static func lens(_ color: UInt32, phase: Int) -> SCNMaterial {
        let m = material(color,flat:true)
        // Perpendicular approaches alternate. One second of all-red separates phases.
        m.shaderModifiers = [.surface:"""
        #pragma body
        float3 axis = (scn_frame.inverseViewTransform * float4(_surface.normal,0.0)).xyz;
        float offset = abs(axis.x)>abs(axis.z) ? 15.0 : 0.0;
        float seconds = fmod(scn_frame.time+offset,30.0);
        int activeLens = seconds<11.0 ? 2 : (seconds<14.0 ? 1 : 0);
        bool active = \(phase==3 ? "activeLens!=2" : "activeLens==\(phase)");
        _surface.diffuse.rgb *= active ? 1.0 : 0.045;
        """]
        return m
    }

    // A single font sheet serves all the variable names in the sign inventory.
    private static let lettering: SCNMaterial = {
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString,34,nil)
        let ink = CGContext(data:nil,width:768,height:336,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ink.setFillColor(red:1,green:1,blue:1,alpha:1)
        let symbols = String(RoadFace.symbols.prefix(5))
        let arrows = CTFontCreateForString(font,symbols as CFString,CFRange(location:0,length:symbols.utf16.count))
        let codes = (32...126).map { UniChar($0) } + Array(String(RoadFace.symbols).utf16)
        for (i,code) in codes.enumerated() {
            let face = (95..<100).contains(i) ? arrows : font
            var c = code, glyph = CGGlyph()
            guard CTFontGetGlyphsForCharacters(face,&c,&glyph,1) else { continue }
            let bounds = CTFontGetBoundingRectsForGlyphs(face,.horizontal,&glyph,nil,1)
            var p = CGPoint(x:CGFloat(48*(i%16)+24)-bounds.midX,y:CGFloat(48*(6-i/16)+12))
            CTFontDrawGlyphs(face,&glyph,&p,1,ink)
        }
        let m = material(0xFFFFFF,flat:true)
        m.diffuse.contents = ink.makeImage()
        m.diffuse.mipFilter = .linear
        m.shaderModifiers = [.surface:"""
        #pragma body
        if (_surface.diffuse.a<0.35) { discard_fragment(); }
        """]
        return m
    }()

    static let parkingLetter: SCNMaterial = {
        let letter = lettering.copy() as! SCNMaterial
        let cell = RoadFace.glyphOrigin("P")
        var transform = simd_float4x4(diagonal:[1/16,1/7,1,1])
        transform.columns.3 = [cell.x/16,cell.y/7,0,1]
        letter.diffuse.contentsTransform = SCNMatrix4(transform)
        return letter
    }()

    // Weathered graphite has a diffuse sky value even in shadow. Use the
    // steel scan for small variations only, including along the top rail.
    private static func ironGuard(bars: Bool) -> SCNMaterial {
        let rail = ArchitecturePhotos.steel.copy() as! SCNMaterial
        let pattern = bars ? """
        float2 p = _surface.diffuseTexcoord / \(Float(rail.diffuse.contentsTransform.m11));
        if (fract(p.x*8.0)>0.20 && fract(p.y*4.0)>0.11) { discard_fragment(); }
        """ : ""
        rail.shaderModifiers = [.surface:"""
        #pragma body
        \(pattern)
        float mill = smoothstep(0.035,0.24,_surface.diffuse.g);
        _surface.diffuse.rgb = float3(0.22,0.25,0.27)*(0.82+0.38*mill);
        """]
        return rail
    }

    static func palette(earth: SCNMaterial) -> [SCNMaterial] {
        let concrete = tint(ArchitecturePhotos.cast,0xE2DFD1)
        let trim = tint(ArchitecturePhotos.plaster,0xFFF9E6)
        let door = material(0xFFFFFF)
        door.diffuse.contents = ArchitecturePhotos.building("doors.jpg")
        door.diffuse.mipFilter = .linear
        door.diffuse.maxAnisotropy = 4
        // A single photo sheet serves both the recessed backing and the
        // flat window. The near mesh adds its own reflection over the photo.
        let windows = material(0xFFFFFF,flat:true)
        windows.setValue(windowSheet,forKey:"panes")
        windows.shaderModifiers = [.geometry:RoomProjection.windowGeometry,.surface:"""
        #pragma arguments
        texture2d<float> panes;
        #pragma body
        constexpr sampler panesSampler(filter::linear,mip_filter::linear,address::clamp_to_edge);
        float2 code = _surface.diffuseTexcoord;
        int cell = int(floor(code.x))%64;
        float2 pane = saturate((fract(code)-0.125)/0.75);
        float2 tex = (float2(cell%8,cell/8)+0.04+pane*0.92)/8.0;
        \(RoomProjection.windowVisibility)
        \(windowLight)
        _surface.diffuse.rgb = panes.sample(panesSampler,tex).rgb*transmission*(0.35*visibility);
        """]
        let shutter = tint(ArchitecturePhotos.steel,0x758586)
        shutter.shaderModifiers = [.surface:"""
        #pragma body
        _surface.diffuse.rgb *= 0.62+0.38*smoothstep(0.0,0.18,fract(_surface.diffuseTexcoord.y*22.0));
        """]
        // Garage beams, piers and trim meet at separate panels. World
        // coordinates carry the same vertical water marks across the joins.
        trim.setValue(ArchitecturePhotos.cast.diffuse,forKey:"concrete")
        trim.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> concrete;
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float3 position = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xyz;
        float3 n = (scn_frame.inverseViewTransform * float4(_surface.normal,0.0)).xyz;
        float2 wall = float2(dot(position.xz,float2(-n.z,n.x)),position.y);
        float2 uv = abs(n.y)>0.7 ? position.xz : wall;
        float streak = concrete.sample(tiled,uv*float2(0.36,0.12)).g;
        float damp = concrete.sample(tiled,uv*float2(0.083,0.21)).g;
        _surface.diffuse.rgb *= 1.0-0.07*(1.0-smoothstep(0.045,0.088,streak))*(1.0-smoothstep(0.06,0.105,damp));
        """]
        let roof = tint(ArchitecturePhotos.roofs[1],0xBCA791)
        roof.shaderModifiers = [.geometry:"""
        #pragma varyings
        float4 roofFinish;
        #pragma body
        out.roofFinish = _geometry.color;
        if (_geometry.color.a == 0.0) { _geometry.color = float4(1.0); }
        """,.surface:"""
        #pragma arguments
        texture2d<float> mineral;
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;
        float3 grain = mineral.sample(tiled,p/9.81).rgb;
        float2 rotated = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);
        float runoff = mineral.sample(tiled,rotated/23.1).g;
        float aged = 1.0-smoothstep(0.056,0.099,0.64*runoff+0.36*grain.g);
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,grain,0.32)*(0.96-0.08*aged);
        if (in.roofFinish.a < 0.5) {
            float patina = clamp(0.61+3.1*_surface.diffuse.g,0.68,1.22);
            _surface.diffuse.rgb = in.roofFinish.rgb*patina;
            _surface.multiply.rgb = 1.0;
        }
        """]
        roof.setValue(ArchitecturePhotos.cast.diffuse,forKey:"mineral")
        // Opaque backing for the sliding and revolving door leaves.
        let doorGlass = tint(ArchitecturePhotos.steel,0x35424C)
        var slots = [earth,StreetBlockRenderer.cityLanes,CoastRenderer.sidewalk,
                     tint(StreetBlockRenderer.curb,0xEDE9E5),roof,
                     doorGlass,tint(trim,0xB54B34),trim,
                     concrete,StreetBlockRenderer.cityPaint,StreetBlockRenderer.pavedLot,ArchitecturePhotos.steel]
        // The glazing shader owns the original sampler. SceneKit requires
        // a separate diffuse property for the same photograph on solid walls.
        let facades = ArchitecturePhotos.facades.map { $0.copy() as! SCNMaterial }
        // Keep the original material numbers for previously cooked terrain.
        func primary(_ slot: Int) -> SCNMaterial { facades[FacadeImage.choices(slot)[0].rawValue] }
        slots += (12...19).map(primary)
        slots += (12...19).map(primary)
        let recess = tint(ArchitecturePhotos.plaster,0x72655B)
        slots += [recess,door,ironGuard(bars:true),windows,shutter,
                  stone,tint(concrete,0xC77556)]
        slots += [CoastRenderer.sidewalk,tint(concrete,0xC5AC84),
                  CoastRenderer.trail,enamel(0xD32223),enamel(0xFFFCED),
                  enamel(0x125BB0),enamel(0x23252B),lens(0xFF2519,phase:0),lens(0xFFC22A,phase:1),
                  lens(0x00F399,phase:2),RoomProjection.glass]
        slots += [StreetBlockRenderer.repairStamp,StreetBlockRenderer.dustStamp,concrete]
        slots.append(windows)
        slots.append(tint(trim,0x467966))
        slots.append(shutter) // Reserved shutter slot in cooked terrain.
        slots.append(tint(trim,0xFF7324))
        slots.append(groundConcrete)
        slots.append(StreetBlockRenderer.yellowPaint)
        let warning = tint(ArchitecturePhotos.plaster,0xF5BD53)
        warning.shaderModifiers = [.surface:"""
        #pragma body
        float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz*20.0;
        float2 dotUV = fract(p)-0.5;
        float weight = saturate(1.0-length(fwidth(p)));
        _surface.diffuse.rgb *= 1.0+weight*(1.9*dotUV.y-0.24)*(1.0-smoothstep(0.18,0.27,length(dotUV)));
        """]
        slots.append(warning)
        slots.append(tint(ArchitecturePhotos.cast,0x624935))
        slots.append(lettering)
        slots.append(lens(0xFF4522,phase:3))
        slots.append(lens(0xFFF9E5,phase:2))
        let timber = SCNMaterial()
        timber.lightingModel = .lambert
        timber.diffuse.contents = ArchitecturePhotos.require("StreetProps/wood2.jpg")
        SurfaceTile.apply(to:timber)
        slots += [ArchitecturePhotos.brick,StreetBlockRenderer.paverWalk,timber,
                  tint(ArchitecturePhotos.cast,0xDBC3A4),tint(ArchitecturePhotos.steel,0x413C39),
                  concrete,StreetBlockRenderer.asphaltWalk,groundConcrete,StreetBlockRenderer.asphaltLot,
                  CoastRenderer.trail,CoastRenderer.sidewalk]
        for image in [ArchitecturePhotos.map.prints,ArchitecturePhotos.map.storefronts,
                      ArchitecturePhotos.map.districtSigns,ArchitecturePhotos.map.localSigns,
                      ArchitecturePhotos.map.streetArt,ArchitecturePhotos.map.capitalSigns,
                      ArchitecturePhotos.map.streetTags] {
            let prints = material(0xFFFFFF)
            prints.diffuse.contents = image
            prints.diffuse.mipFilter = .linear
            prints.diffuse.maxAnisotropy = 4
            if slots.count == CityMesh.streetArt {
                // Leave the actual masonry, its joints and contact shade visible through the paint.
                prints.transparency = 0.83
                prints.writesToDepthBuffer = false
            } else if slots.count == CityMesh.streetTags {
                // Keep bare stucco and depth visible through gaps in the spray.
                prints.shaderModifiers = [.surface:"""
                #pragma body
                if (_surface.diffuse.a < 0.4) discard_fragment();
                """]
            }
            slots.append(prints)
        }
        // Reserve unused material indices stored in existing terrain plans.
        slots += [trim,concrete,concrete]
        let poster = material(0xFFFFFF)
        poster.diffuse.contents = ArchitecturePhotos.map.shelterPosters
        // Keep the print legible under the roof while retaining its contact shadows.
        poster.diffuse.intensity = 1.65
        poster.diffuse.mipFilter = .linear
        poster.diffuse.maxAnisotropy = 4
        slots.append(poster)
        slots.append(material(0xFFF3CF,flat:true))
        slots += [concrete,concrete,concrete]
        slots += [awning(0xB52429),awning(0x143B72),awning(0xFFBD27)]
        slots += [primary(CityMesh.hotelSkyline),StreetBlockRenderer.bikeLane]
        slots += [concrete,concrete,concrete,concrete]
        slots += [trim,awning(0x126052),ironGuard(bars:false),awning(0xBE3825,striped:true)]
        // Only the last column is ink on black. Let the painted return
        // show through its unprinted areas, including the badge corners.
        let signs = ArchitecturePhotos.shopSigns.copy() as! SCNMaterial
        signs.shaderModifiers = [.surface:"""
        #pragma body
        if (_surface.diffuseTexcoord.x >= \(ShopPrint.badgeStart) && _surface.diffuse.r < 0.065) {
            discard_fragment();
        }
        """]
        slots += [signs,primary(CityMesh.historicBrickSkyline),
                  concrete,concrete,
                  primary(CityMesh.apartmentSkyline)]
        slots += facades
        slots += FacadeImage.allCases.map(glazing)
        slots += ArchitecturePhotos.bays
        slots += ArchitecturePhotos.panels
        // Break up the long horizontal water stain in the photographed stucco.
        // Keep the fine grain in metres, independent of the height of the blank band.
        let plaster = ArchitecturePhotos.plaster.copy() as! SCNMaterial
        let stucco = ArchitectureCatalog.shared.panels.firstIndex { $0.name=="photo_stucco" }!
        plaster.setValue(ArchitecturePhotos.panels[stucco].diffuse,forKey:"weathering")
        plaster.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> weathering;
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(4));
        float2 uv = _surface.diffuseTexcoord;
        float3 grain = weathering.sample(tiled,uv*0.68).rgb;
        float3 patches = weathering.sample(tiled,float2(uv.y,-uv.x)*0.43).rgb;
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,grain,0.44)+0.26*(patches-0.42);
        """]
        slots.append(plaster)
        slots.append(awning(0x302F31))
        // Ribs run from the wall to the street, about four per metre.
        let zinc = ArchitectureCatalog.shared.panels.firstIndex { $0.name=="photo_corrugated" }!
        let canopy = tint(ArchitecturePhotos.panels[zinc],0xACA99D)
        canopy.diffuse.contentsTransform = SCNMatrix4MakeScale(0.2,0.4,1)
        slots.append(canopy)
        // The schedule is a one-channel ink mask on a warm backlit board.
        let cinema = SCNMaterial()
        cinema.lightingModel = .constant
        cinema.diffuse.contents = ArchitecturePhotos.building("cinema-ink.png")
        cinema.diffuse.mipFilter = .linear
        cinema.diffuse.maxAnisotropy = 8
        cinema.shaderModifiers = [.surface:"""
        #pragma body
        float ink = _surface.diffuse.r;
        _surface.diffuse.rgb = mix(float3(1.0,0.86,0.55),float3(0.035,0.018,0.014),ink);
        """]
        let theatre = cinema.copy() as! SCNMaterial
        theatre.shaderModifiers = [.surface:"""
        #pragma body
        float ink = _surface.diffuse.r;
        _surface.diffuse.rgb = mix(float3(0.012,0.065,0.078),float3(1.0,0.82,0.47),ink);
        """]
        let lit = ArchitecturePhotos.shopSigns.copy() as! SCNMaterial
        lit.lightingModel = .constant
        let faded = ArchitecturePhotos.shopSigns.copy() as! SCNMaterial
        faded.setValue(ArchitecturePhotos.steel.diffuse,forKey:"wearPlate")
        faded.shaderModifiers = [.surface:"""
        #pragma arguments
        texture2d<float> wearPlate;
        #pragma body
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float3 plate = wearPlate.sample(tiled,_surface.diffuseTexcoord*float2(18,9)).rgb;
        float3 dye = _surface.diffuse.rgb;
        float ash = dot(dye,float3(0.30,0.59,0.11));
        float3 faded = mix(dye,float3(ash),0.38)*0.75 + plate*0.55 + 0.06;
        _surface.diffuse.rgb = faded*float3(1.0,0.90,0.69);
        """]
        slots += [cinema,theatre,lit,faded,ArchitecturePhotos.hotelFascias]
        slots += PhotoElevation.catalog.map { LCTexture(record:$0.record).material }
        precondition(slots.count==CityMesh.materialCount)
        return slots
    }
}
