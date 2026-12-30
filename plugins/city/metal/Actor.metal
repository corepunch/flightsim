// Rigid and posed actors share the same directional-light and fog pass as the city.
// See LCActorSurface and ActorInstance for the corresponding host layout.
struct ActorSurface { float4 tint, emission, params; float4x4 panel; uint flags; };
struct ActorInstance { float4x4 modelView; ActorSurface material; };
struct ActorRigid { packed_float3 p; char4 n; half2 uv; uchar4 color; };
struct ActorSkin { packed_float3 p,n; };
struct ActorUV { packed_float2 uv; uchar4 color; };
struct ActorLinearUV { packed_float2 uv; packed_float4 color; };
struct ActorRaster {
    float4 clip [[position]];
    float3 view,normal,local;
    float2 uv;
    float4 color;
    uint row [[flat]];
};
vertex ActorRaster actorVertex(uint i [[vertex_id]],uint instance [[instance_id]],
    device const uchar *vertices [[buffer(0)]],constant Frame &frame [[buffer(1)]],
    device const ActorInstance *instances [[buffer(2)]],device const ActorSkin *skin [[buffer(3)]]) {
    device const ActorInstance &row=instances[instance];
    uint flags=row.material.flags;
    ActorRaster out;
    float3 p,n;
    if (flags&LCActorSkinned) {
        p=skin[i].p; n=skin[i].n;
        if (flags&LCActorFloatColors) {
            ActorLinearUV v=reinterpret_cast<device const ActorLinearUV *>(vertices)[i];
            out.uv=v.uv; out.color=v.color;
        } else {
            ActorUV v=reinterpret_cast<device const ActorUV *>(vertices)[i];
            out.uv=v.uv; out.color=float4(v.color)/255.f;
        }
    } else {
        ActorRigid v=reinterpret_cast<device const ActorRigid *>(vertices)[i];
        p=v.p; n=float3(v.n.xyz)/127.f;
        out.uv=float2(v.uv); out.color=float4(v.color)/255.f;
    }
    out.row=instance;
    out.local=p;
    float4 view=row.modelView*float4(p,1);
    out.view=view.xyz;
    out.normal=normalize((row.modelView*float4(n,0)).xyz);
    out.clip=frame.projection*view;
    return out;
}

struct ActorPixel {float4 lit [[color(0)]], shaded [[color(1)]]; float depth [[color(2)]];};
fragment ActorPixel actorFragment(ActorRaster in [[stage_in]], bool front [[front_facing]],
    constant Frame &frame [[buffer(1)]], device const ActorInstance *instances [[buffer(2)]],
    constant CityLocalLightFrame& lights [[buffer(3)]],texture2d<float> albedo [[texture(0)]],
    texturecube<float> environment [[texture(1)]], texture2d<float> panelDetail [[texture(2)]],
    texture2d<float> companySign [[texture(3)]], texture2d<float> roadGrain [[texture(4)]],
    texture2d<float> panelShade [[texture(5)]]) {
    constexpr sampler linearSampler(filter::linear,mip_filter::linear,address::clamp_to_edge);
    device const ActorSurface &m=instances[in.row].material;
    uint flags=m.flags;
    float3 N=normalize(in.normal)*(front ? 1.f : -1.f);
    float3 V=-normalize(in.view);
    float4 diffuse=albedo.sample(linearSampler,in.uv)*m.tint;
    float3 emissive=m.emission.xyz;
    float specular=m.params.x;
    float3 reflection=0;
    float3 panelPoint=in.local;
    float4x4 panelData=m.panel;
    float printOpacity=1;
    float vehicleShade=1;
    float vehicleNight=(flags&LCActorPowered) ? frame.night : 0;
    float3 ray=(frame.inverseViewTransform*float4(reflect(-V,N),0)).xyz;
    if (m.params.z>0) reflection=environment.sample(linearSampler,ray).rgb*m.params.z;
    if (flags&LCActorDetail) {
        float arch=0,low=0,edge=0,age=0,grit=0,pits=0,side=0,lip=0;
        if (flags&LCActorWear) {
            float4 roadProfile = panelData[3];
            float sillHeight = panelData[0].w;
            constexpr sampler roadSampler(filter::linear,mip_filter::linear,address::repeat);
            age = roadProfile.w;
            float r = roadProfile.z;
            float2 offsets = abs(panelPoint.z-roadProfile.xy);
            float nearest = min(offsets.x,offsets.y);
            float sill = panelPoint.y-sillHeight;
            lip = length(float2(nearest,max(0.0,panelPoint.y-r)))-1.13235*r;
            side = smoothstep(0.65,0.82,abs(panelPoint.x));
            arch = side*(1.0-smoothstep(0.0,0.11,abs(lip)));
            low = 1.0-smoothstep(0.0,0.55,sill);
            edge = max(arch,1.0-smoothstep(0.0,0.10,sill));
            float2 uv = float2(panelPoint.z + 0.63*panelPoint.x,panelPoint.y);
            // Cross the grain at different angles so the mineral streaks
            // cannot line up into stripes on long, flat doors.
            float2 coarseUV = float2(0.8*uv.x-0.6*uv.y,0.6*uv.x+0.8*uv.y);
            float2 fineUV = float2(0.6*uv.x+0.8*uv.y,0.6*uv.y-0.8*uv.x);
            float broad = roadGrain.sample(roadSampler,coarseUV*1.35).g;
            float fine = roadGrain.sample(roadSampler,fineUV*3.1).g;
            grit = saturate(0.5+3.0*(broad-fine)/max(0.08,broad+fine));
            float flakes = roadGrain.sample(roadSampler,uv*float2(6.7,5.3)).g;
            pits = saturate(0.5+2.2*(fine-flakes)/max(0.08,fine+flakes));
            float chips = smoothstep(0.56,0.80,0.6*pits+0.4*grit);
            printOpacity = 1.0-smoothstep(0.15,1.0,age)*(0.28+0.72*chips);
        }
        if (flags&LCActorBadge) {
            float3 signRect = panelData[0].xyz;
            if (signRect.z > 0.0) {
                float2 signUV = (panelPoint.zy-signRect.xy)*float2(-sign(panelPoint.x),-2.0)/signRect.z + 0.5;
                constexpr sampler signSampler(filter::linear,mip_filter::linear,address::clamp_to_zero);
                float4 ink = companySign.sample(signSampler,signUV);
                if (abs(panelPoint.x)>0.68) {
                    diffuse.rgb = mix(diffuse.rgb,ink.rgb,ink.a*printOpacity);
                }
            }
        }
        constexpr sampler paintSampler(filter::linear,mip_filter::linear,address::clamp_to_edge);
        float2 paintUV = in.uv;
        if (flags&LCActorShade) vehicleShade=panelShade.sample(paintSampler,paintUV).r*1.35;
        // The lower copy only supplies the right side and right half-decks.
        float2 detailUV = paintUV;
        if (panelDetail.get_height() == 512) { detailUV.y *= 0.5; }
        // Take derivatives before switching halves. A discontinuity would
        // select the smallest mip and draw a line down the car's center.
        auto footprint = gradient2d(dfdx(detailUV),dfdy(detailUV));
        if (panelDetail.get_height() == 512 && paintUV.y < 0.625 && panelPoint.x > 0.0) {
            detailUV.y += 0.5;
        }
        float4 hardware = panelDetail.sample(paintSampler,detailUV,footprint);
        diffuse.rgb = mix(diffuse.rgb,hardware.rgb,hardware.a);
        vehicleShade = mix(vehicleShade,1.0,hardware.a);
        float4 lampRows = panelData[1], frontBeams = panelData[2];
        if (vehicleNight > 0.001 && paintUV.y > 0.625) {
            float u=abs(paintUV.x-0.25)*(256.0/62.0);
            float front=step(lampRows.x,paintUV.y)*step(paintUV.y,lampRows.y)*step(paintUV.x,0.5);
            float lenses=max(step(frontBeams.x,u)*step(u,frontBeams.y),step(frontBeams.z,u)*step(u,frontBeams.w));
            float white=front*lenses*smoothstep(.07,.55,dot(hardware.rgb,float3(.2126,.7152,.0722)));
            float rear=step(lampRows.z,paintUV.y)*step(paintUV.y,lampRows.w)*step(.5,paintUV.x);
            float red=rear*smoothstep(.06,.30,hardware.r-max(hardware.g,hardware.b));
            emissive += (float3(1.16,1.08,.88)*white+float3(.88,.045,.02)*red)*vehicleNight*hardware.a;
        }
        if (flags&LCActorWear) {
            float spray = side*(1.0-smoothstep(0.0,0.34,abs(lip)));
            float dirt = 0.30*age*saturate(0.64*low+0.38*spray+0.24*edge)*(0.18+0.78*grit);
            float3 dust = mix(float3(0.075,0.052,0.033),float3(0.37,0.29,0.19),grit);
            diffuse.rgb = mix(diffuse.rgb,dust,dirt);
            float corrosion = edge*0.55*smoothstep(0.48,1.0,age)*smoothstep(0.69,0.92,grit*0.40+edge*0.47+pits*0.18);
            float3 oxide = mix(float3(0.052,0.016,0.006),float3(0.34,0.078,0.015),pits);
            diffuse.rgb = mix(diffuse.rgb,oxide,corrosion);
            float polish = (1.0-0.32*age)*(1.0-saturate(dirt+corrosion));
            specular *= polish;
            reflection *= polish;
        }
    }
    if (vehicleNight>0 && (flags&LCActorFrontLamp)) {
        float u=in.uv.x*248.f;
        float lens=max(step(97.f,u)*step(u,141.f),step(143.f,u)*step(u,193.f));
        emissive+=float3(1.16,1.08,.88)*lens*smoothstep(.07f,.55f,dot(diffuse.rgb,float3(.2126,.7152,.0722)))*vehicleNight;
    }
    if (vehicleNight>0 && (flags&LCActorRearLamp))
        emissive+=float3(.88,.045,.02)*smoothstep(.06f,.30f,diffuse.r-max(diffuse.g,diffuse.b))*vehicleNight;
    float3 ambient=frame.ambient.rgb;
    if (flags&LCActorSkyVisibility) ambient*=float3(.824,.761,.714)*in.color.r*vehicleShade;
    else diffuse*=in.color;
    if (flags&LCActorExposure) {
        float sky=smoothstep(-.15f,1.f,(frame.inverseViewTransform*float4(N,0)).y);
        float clearance=smoothstep(.19f,1.13f,panelPoint.y);
        ambient*=(mix(.40f,.94f,clearance)+.30f*sky)*(.78f+.65f*sky);
        if (flags&LCActorPaint) reflection*=mix(.08f,1.f,clearance);
    }
    float3 indirect=diffuse.rgb*(ambient+cityLocalDiffuse(in.view,N,lights))+emissive;
    float3 sun=0;
    for (int k=0;k<2;k++) {
        float3 L=k==0?frame.sunDirection.xyz:frame.fillDirection.xyz;
        float3 radiance=k==0?frame.sun.rgb:frame.fill.rgb;
        float weight=saturate(dot(L,N));
        float highlight=specular>0 && weight>0 ? specular*powr(saturate(dot(normalize(V+L),N)),m.params.y*128.f) : 0;
        float3 value=radiance*(diffuse.rgb*weight+highlight);
        if (k==0) sun=value; else indirect+=value;
    }
    if (flags&LCActorUnlit) { indirect=diffuse.rgb+emissive;sun=0; }
    float grazing=1.f-saturate(dot(V,N));
    if (flags&(LCActorChrome|LCActorPaint)) indirect+=specular*reflection;
    if (flags&LCActorChrome) { indirect=indirect*.19f+.60f*reflection; sun*=.19f; }
    else if (flags&LCActorPaint) {
        float gloss=(.065f+.48f*powr(grazing,5.f))*mix(.13f,1.f,smoothstep(-.32f,.12f,ray.y));
        indirect=mix(indirect,reflection,gloss);
        sun*=1-gloss;
    } else if (flags&LCActorGlass) indirect+=reflection*powr(grazing,2.8f);
    float haze=powr(saturate((length(in.view)-frame.fog.x)/(frame.fog.y-frame.fog.x)),frame.fog.z);
    float range=frame.sunDirection.w;
    float coverage=frame.fog.w*(1.f-smoothstep(range*.9f,range,-in.view.z));
    float opacity=(flags&LCActorGlass)?diffuse.a:1;
    float3 color=mix(indirect+sun,frame.fogColor.xyz,haze);
    return {float4(color*opacity,opacity),float4((color-sun*(coverage*(1-haze)))*opacity,opacity),in.clip.z};
}
