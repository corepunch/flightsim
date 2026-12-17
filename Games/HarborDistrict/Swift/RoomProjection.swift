import SceneKit

/// Regional windows encode the room index and face within the texture coordinates.
enum RoomProjection {
    static let windowGeometry = """
    #pragma varyings
    float3 windowLight;
    #pragma body
    out.windowLight = _geometry.color.rgb;
    _geometry.color = float4(1.0);
    """

    // A perpendicular return blocks half the cosine-weighted hemisphere at
    // contact. Combine the nearest jamb and horizontal return at each pixel.
    static let aperture = """
    float2 visible = 0.5+0.5*d*rsqrt(1.0+d*d);
    float contact = visible.x*visible.y;
    """

    static let windowVisibility = """
    float2 d = min(pane,1.0-pane)*in.windowLight.yz;
    \(aperture)
    float visibility = in.windowLight.x*(in.windowLight.y > 0.0 ? contact : 1.0);
    """

    static let glass: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.blendMode = .alpha
        m.transparencyMode = .aOne
        m.writesToDepthBuffer = false
        let images = ["px", "nx", "py", "ny", "pz", "nz"].map {
            ArchitecturePhotos.require("Games/HarborDistrict/Data/Interiors/\($0).png")
        }
        let map = SCNMaterialProperty(contents: images)
        map.mipFilter = .linear
        m.setValue(map, forKey: "streetMap")
        m.setValue(ArchitecturePhotos.cast.diffuse, forKey: "paneStains")
        m.shaderModifiers = [
            .geometry: windowGeometry,
            .fragment: """
            #pragma arguments
            texturecube<float> streetMap;
            texture2d<float> paneStains;
            #pragma transparent
            #pragma body
            constexpr sampler env(filter::linear, mip_filter::linear);
            float3 v = normalize(_surface.view);
            float3 n = normalize(_surface.normal);
            float3 ray = (scn_frame.inverseViewTransform * float4(reflect(-v,n),0.0)).xyz;
            float3 city = streetMap.sample(env,float3(ray.x,ray.y,-ray.z),level(0.28)).rgb;
            float edge = 1.0-saturate(dot(v,n));
            // In daylight the sky reflection veils even a head-on view of the room.
            float alpha = 0.40 + 0.48*edge*edge*edge;
            float3 reflected = city*float3(0.92,1.02,1.09)+float3(0.009,0.016,0.025);
            // Integer UV components encode exposure and wear around each local pane.
            float2 code = _surface.diffuseTexcoord;
            float exposure = floor(code.x)*0.01;
            float3 wall = float3(0.055,0.062,0.075)*exposure;
            float3 radiance = mix(wall,reflected,exposure*exposure);
            float2 pane = saturate((fract(code)-0.125)/0.75);
            float wear = fmod(floor(code.y),4.0)/3.0;
            if (wear > 0.0) {
                constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
                float2 shift = floor(code.y*0.25)*float2(0.381,0.239);
                float film = paneStains.sample(tiled,pane*0.83+shift).g;
                float runs = paneStains.sample(tiled,pane*float2(1.7,0.21)+shift).g;
                float dust = 1.0-smoothstep(0.045,0.108,film);
                float streak = 1.0-smoothstep(0.05,0.092,runs);
                float rim = min(min(pane.x,1.0-pane.x),min(pane.y,(1.0-pane.y)*0.52));
                float deposit = 1.0-smoothstep(0.0,0.11,rim);
                float cover = wear*(0.03+0.08*dust+0.06*streak+0.14*deposit);
                float3 residue = float3(0.117,0.109,0.092)*(0.4+exposure)*(1.12-0.42*streak);
                radiance = mix(radiance,residue,cover);
                alpha += (1.0-alpha)*cover;
            }
            // Broken edges catch more sky than a polished, intact pane.
            if (exposure > 1.1) {
                radiance = reflected*0.94+float3(0.32,0.49,0.56);
                alpha = 0.84;
            } else if (exposure > 1.0) {
                float rim = smoothstep(1.0-clamp(fwidth(code.y)*1.6,0.022,0.6),1.0,code.y);
                radiance = reflected*0.9+float3(0.07,0.13,0.16)+rim*0.72;
                alpha = 0.62+0.38*rim;
            } else {
                \(windowVisibility)
                radiance *= visibility;
            }
            _output.color = float4(alpha*radiance,alpha);
            """
        ]
        return m
    }()

    static let atlas: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        let photo = ArchitecturePhotos.require("Games/HarborDistrict/Data/Interiors/rooms.jpg")
        let sheet = SCNMaterialProperty(contents: photo)
        sheet.mipFilter = .linear
        sheet.maxAnisotropy = 4
        m.setValue(sheet, forKey: "roomSheet")
        m.shaderModifiers = [
            .surface: """
            #pragma arguments
            texture2d<float> roomSheet;
            #pragma body
            constexpr sampler atlasSampler(filter::linear, mip_filter::linear,address::clamp_to_edge);
            constexpr float4 back[32]={float4(182,447,107,255),
            float4(182,447,108,248),
            float4(184,443,111,254),
            float4(182,445,114,257),
            float4(182,447,108,261),
            float4(182,447,106,261),
            float4(179,449,111,258),
            float4(175,451,111,257),
            float4(182,445,108,256),
            float4(180,451,105,267),
            float4(172,455,108,261),
            float4(166,462,105,258),
            float4(182,446,104,251),
            float4(179,448,106,257),
            float4(181,446,110,257),
            float4(180,446,110,257),
            float4(196,430,135,258),
            float4(192,433,133,259),
            float4(180,448,112,252),
            float4(180,448,112,249),
            float4(193,431,132,272),
            float4(189,437,131,274),
            float4(180,448,111,253),
            float4(180,448,111,253),
            float4(195,433,132,266),
            float4(192,435,131,264),
            float4(180,448,112,251),
            float4(180,448,112,251),
            float4(194,432,135,263),
            float4(194,433,134,258),
            float4(180,448,113,254),
            float4(180,448,111,246)};
            constexpr float4 front[32]={float4(26,604,43,584),
            float4(27,601,47,575),
            float4(13,620,52,565),
            float4(14,611,75,546),
            float4(23,604,42,588),
            float4(22,601,51,572),
            float4(8,619,73,551),
            float4(10,618,64,563),
            float4(26,601,66,550),
            float4(30,602,74,556),
            float4(10,619,75,542),
            float4(10,618,60,560),
            float4(29,598,61,572),
            float4(23,603,70,562),
            float4(10,617,81,545),
            float4(12,616,82,545),
            float4(12,616,47,571),
            float4(12,616,50,568),
            float4(11,616,70,559),
            float4(13,617,63,562),
            float4(12,616,51,573),
            float4(11,616,56,572),
            float4(10,616,60,558),
            float4(11,616,60,562),
            float4(10,616,49,571),
            float4(11,616,54,569),
            float4(10,616,68,561),
            float4(11,616,68,561),
            float4(10,616,61,565),
            float4(11,616,61,565),
            float4(11,616,69,559),
            float4(11,616,60,559)};
            float2 code = _surface.diffuseTexcoord;
            int slot = clamp(int(floor(code.x)),0,31);
            int face = int(floor(code.y));
            float2 param = saturate((fract(code)-0.125)/0.75);
            float u=param.x,v=param.y,z=1.0;
            if(face==1 || face==2){z=v;v=float(face-1);}
            if(face==3 || face==4){z=u;u=float(face-3);}
            float4 rear=back[slot]/float4(627,627,313.5,313.5);
            float4 edge=front[slot]/627.0;
            float2 nearUV=float2(mix(mix(edge.x,edge.y,u),mix(edge.z,edge.w,u),v),mix(0.013,0.987,v));
            float2 farUV=float2(mix(rear.x,rear.y,u),mix(rear.z,rear.w,v));
            float f=2.2*z/(1.0+1.2*z);
            float2 cell=(face==5)?float2(0.08+u*0.055,0.32+0.31*v):mix(nearUV,farUV,f);
            float2 coord=(float2(slot%4,slot/4)+cell)/float2(4,8);
            _surface.diffuse.rgb *= roomSheet.sample(atlasSampler,coord).rgb;
            """
        ]
        m.multiply.contents = paint(0xB7C0CF)
        return m
    }()
}
