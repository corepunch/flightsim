#import "CityRender.h"
#import "../../../sources/render/ReviewModels.h"
#import "../src/City.h"
#import <CoreText/CoreText.h>

static NSString *const GlazingShader =
    @"#pragma arguments\n"
    @"texture2d<float> facadePhoto;\n"
    @"texture2d<float> panes;\n"
    @"float4 openingBounds;\n"
    @"float3 bayGrid;\n"
    @"float nightWindows;\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(8));\n"
    @"float2 code = _surface.diffuseTexcoord;\n"
    @"float2 pane = saturate((fract(code)-0.125)/0.75);\n"
    @"float2 d = float2(min(pane.x,1.0-pane.x),pane.y)*in.windowLight.yz;\n"
    @"float2 visible = 0.5+0.5*d*rsqrt(1.0+d*d);\n"
    @"float contact = visible.x*visible.y;\n"
    @"\n"
    @"float visibility = in.windowLight.x*(in.windowLight.y > 0.0 ? contact : 1.0);\n"
    @"\n"
    @"float2 bay = floor(code);\n"
    @"float3 backing;\n"
    @"if (bay.y < bayGrid.y) {\n"
    @"    float2 uv = (bay+mix(openingBounds.xy,openingBounds.zw,pane))/bayGrid.xy;\n"
    @"    backing = facadePhoto.sample(tiled,uv).rgb;\n"
    @"} else {\n"
    @"    bay.y -= bayGrid.y;\n"
    @"    backing = panes.sample(tiled,(bay+0.04+0.92*pane)/bayGrid.z).rgb;\n"
    @"}\n"
    @"_surface.diffuse.rgb = backing;\n"
    @"// Stable per-bay selection; reuse the actual photo's spatial detail.\n"
    @"float lit = step(0.62,fract(sin(dot(floor(code),float2(12.9898,78.233))+openingBounds.x*93.7)*43758.5453));\n"
    @"_surface.emission.rgb += sqrt(saturate(backing*1.6))*float3(1.08,.72,.32)*lit*nightWindows*(.55+.45*visibility);\n"
    @"_surface.ambient.rgb *= visibility;\n";
static NSString *const WindowGeometry =
    @"#pragma varyings\n"
    @"float3 windowLight;\n"
    @"#pragma body\n"
    @"out.windowLight = _geometry.color.rgb;\n"
    @"_geometry.color = float4(1.0);\n";
static NSString *const GlassShader =
    @"#pragma arguments\n"
    @"texturecube<float> streetMap;\n"
    @"texture2d<float> paneStains;\n"
    @"float skyReflection;\n"
    @"#pragma transparent\n"
    @"#pragma body\n"
    @"constexpr sampler env(filter::linear, mip_filter::linear);\n"
    @"float3 v = normalize(_surface.view);\n"
    @"float3 n = normalize(_surface.normal);\n"
    @"float3 ray = (scn_frame.inverseViewTransform * float4(reflect(-v,n),0.0)).xyz;\n"
    @"float3 city = streetMap.sample(env,float3(ray.x,ray.y,-ray.z),level(0.28)).rgb;\n"
    @"float edge = 1.0-saturate(dot(v,n));\n"
    @"// In daylight the sky reflection veils even a head-on view of the room.\n"
    @"float alpha = mix(0.18,0.40,skyReflection) + 0.48*edge*edge*edge;\n"
    @"float3 reflected = city*float3(0.92,1.02,1.09)+float3(0.009,0.016,0.025);\n"
    @"// Integer UV components encode exposure and wear around each local pane.\n"
    @"float2 code = _surface.diffuseTexcoord;\n"
    @"float exposure = floor(code.x)*0.01;\n"
    @"float3 wall = float3(0.055,0.062,0.075)*exposure;\n"
    @"float3 radiance = mix(wall,reflected,exposure*exposure);\n"
    @"float2 pane = saturate((fract(code)-0.125)/0.75);\n"
    @"float wear = fmod(floor(code.y),4.0)/3.0;\n"
    @"if (wear > 0.0) {\n"
    @"    constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"    float2 shift = floor(code.y*0.25)*float2(0.381,0.239);\n"
    @"    float film = paneStains.sample(tiled,pane*0.83+shift).g;\n"
    @"    float runs = paneStains.sample(tiled,pane*float2(1.7,0.21)+shift).g;\n"
    @"    float dust = 1.0-smoothstep(0.045,0.108,film);\n"
    @"    float streak = 1.0-smoothstep(0.05,0.092,runs);\n"
    @"    float rim = min(min(pane.x,1.0-pane.x),min(pane.y,(1.0-pane.y)*0.52));\n"
    @"    float deposit = 1.0-smoothstep(0.0,0.11,rim);\n"
    @"    float cover = wear*(0.03+0.08*dust+0.06*streak+0.14*deposit);\n"
    @"    float3 residue = float3(0.117,0.109,0.092)*(0.4+exposure)*(1.12-0.42*streak);\n"
    @"    radiance = mix(radiance,residue,cover);\n"
    @"    alpha += (1.0-alpha)*cover;\n"
    @"}\n"
    @"float2 d = float2(min(pane.x,1.0-pane.x),pane.y)*in.windowLight.yz;\n"
    @"float2 visible = 0.5+0.5*d*rsqrt(1.0+d*d);\n"
    @"float contact = visible.x*visible.y;\n"
    @"\n"
    @"float visibility = in.windowLight.x*(in.windowLight.y > 0.0 ? contact : 1.0);\n"
    @"\n"
    @"// This layer is environment reflection only; it has no solar or emissive contribution.\n"
    @"radiance *= visibility*skyReflection;\n"
    @"_output.color = float4(alpha*radiance,alpha);\n";
static NSString *const RoomShader =
    @"#pragma arguments\n"
    @"texture2d<float> roomSheet;\n"
    @"#pragma body\n"
    @"constexpr sampler atlasSampler(filter::linear, mip_filter::linear,address::clamp_to_edge);\n"
    @"constexpr float4 back[32]={float4(182,447,107,255),\n"
    @"float4(182,447,108,248),\n"
    @"float4(184,443,111,254),\n"
    @"float4(182,445,114,257),\n"
    @"float4(182,447,108,261),\n"
    @"float4(182,447,106,261),\n"
    @"float4(179,449,111,258),\n"
    @"float4(175,451,111,257),\n"
    @"float4(182,445,108,256),\n"
    @"float4(180,451,105,267),\n"
    @"float4(172,455,108,261),\n"
    @"float4(166,462,105,258),\n"
    @"float4(182,446,104,251),\n"
    @"float4(179,448,106,257),\n"
    @"float4(181,446,110,257),\n"
    @"float4(180,446,110,257),\n"
    @"float4(196,430,135,258),\n"
    @"float4(192,433,133,259),\n"
    @"float4(180,448,112,252),\n"
    @"float4(180,448,112,249),\n"
    @"float4(193,431,132,272),\n"
    @"float4(189,437,131,274),\n"
    @"float4(180,448,111,253),\n"
    @"float4(180,448,111,253),\n"
    @"float4(195,433,132,266),\n"
    @"float4(192,435,131,264),\n"
    @"float4(180,448,112,251),\n"
    @"float4(180,448,112,251),\n"
    @"float4(194,432,135,263),\n"
    @"float4(194,433,134,258),\n"
    @"float4(180,448,113,254),\n"
    @"float4(180,448,111,246)};\n"
    @"constexpr float4 front[32]={float4(26,604,43,584),\n"
    @"float4(27,601,47,575),\n"
    @"float4(13,620,52,565),\n"
    @"float4(14,611,75,546),\n"
    @"float4(23,604,42,588),\n"
    @"float4(22,601,51,572),\n"
    @"float4(8,619,73,551),\n"
    @"float4(10,618,64,563),\n"
    @"float4(26,601,66,550),\n"
    @"float4(30,602,74,556),\n"
    @"float4(10,619,75,542),\n"
    @"float4(10,618,60,560),\n"
    @"float4(29,598,61,572),\n"
    @"float4(23,603,70,562),\n"
    @"float4(10,617,81,545),\n"
    @"float4(12,616,82,545),\n"
    @"float4(12,616,47,571),\n"
    @"float4(12,616,50,568),\n"
    @"float4(11,616,70,559),\n"
    @"float4(13,617,63,562),\n"
    @"float4(12,616,51,573),\n"
    @"float4(11,616,56,572),\n"
    @"float4(10,616,60,558),\n"
    @"float4(11,616,60,562),\n"
    @"float4(10,616,49,571),\n"
    @"float4(11,616,54,569),\n"
    @"float4(10,616,68,561),\n"
    @"float4(11,616,68,561),\n"
    @"float4(10,616,61,565),\n"
    @"float4(11,616,61,565),\n"
    @"float4(11,616,69,559),\n"
    @"float4(11,616,60,559)};\n"
    @"float2 code = _surface.diffuseTexcoord;\n"
    @"int slot = clamp(int(floor(code.x)),0,31);\n"
    @"int face = int(floor(code.y));\n"
    @"float2 param = saturate((fract(code)-0.125)/0.75);\n"
    @"float u=param.x,v=param.y,z=1.0;\n"
    @"if(face==1 || face==2){z=v;v=float(face-1);}\n"
    @"if(face==3 || face==4){z=u;u=float(face-3);}\n"
    @"float4 rear=back[slot]/float4(627,627,313.5,313.5);\n"
    @"float4 edge=front[slot]/627.0;\n"
    @"float2 nearUV=float2(mix(mix(edge.x,edge.y,u),mix(edge.z,edge.w,u),v),mix(0.013,0.987,v));\n"
    @"float2 farUV=float2(mix(rear.x,rear.y,u),mix(rear.z,rear.w,v));\n"
    @"float f=2.2*z/(1.0+1.2*z);\n"
    @"float2 cell=(face==5)?float2(0.08+u*0.055,0.32+0.31*v):mix(nearUV,farUV,f);\n"
    @"float2 coord=(float2(slot%4,slot/4)+cell)/float2(4,8);\n"
    @"_surface.diffuse.rgb *= roomSheet.sample(atlasSampler,coord).rgb;\n";
static NSString *const StoneShader =
    @"#pragma arguments\n"
    @"texture2d<float> plaster;\n"
    @"texture2d<float> patina;\n"
    @"#pragma body\n"
    @"constexpr sampler stripTile(filter::linear,mip_filter::linear,s_address::repeat,t_address::clamp_to_edge,max_anisotropy(8));\n"
    @"\n"
    @"float2 uv = _surface.diffuseTexcoord;\n"
    @"float mineral = patina.sample(stripTile,uv*float2(0.42,0.65)).g;\n"
    @"float pores = patina.sample(stripTile,uv*1.73).g;\n"
    @"float shade = 0.74+0.39*smoothstep(0.045,0.115,mineral);\n"
    @"float grain = 0.84+0.30*smoothstep(0.05,0.115,pores);\n"
    @"float3 finish = plaster.sample(stripTile,uv).rgb*_surface.multiply.rgb;\n"
    @"float3 stone = _surface.diffuse.rgb*float3(1.48,1.52,1.69)*shade*grain;\n"
    @"float edge = 1.0+0.12*(1.0-smoothstep(0.0,0.015,uv.y));\n"
    @"_surface.diffuse.rgb = mix(finish,stone,0.5)*edge;\n"
    @"_surface.multiply.rgb = 1.0;\n";
static NSString *const LensShader =
    @"#pragma body\n"
    @"float3 axis = (scn_frame.inverseViewTransform * float4(_surface.normal,0.0)).xyz;\n"
    @"float offset = abs(axis.x)>abs(axis.z) ? 15.0 : 0.0;\n"
    @"float seconds = fmod(scn_frame.time+offset,30.0);\n"
    @"int activeLens = seconds<11.0 ? 2 : (seconds<14.0 ? 1 : 0);\n"
    @"bool active = %@;\n"
    @"_surface.diffuse.rgb *= active ? 1.0 : 0.045;\n";
static NSString *const LettersShader =
    @"#pragma body\n"
    @"if (_surface.diffuse.a<0.35) { discard_fragment(); }\n";
static NSString *const BarsShader =
    @"float2 p = _surface.diffuseTexcoord / %g;\n"
    @"if (fract(p.x*8.0)>0.20 && fract(p.y*4.0)>0.11) { discard_fragment(); }\n";
static NSString *const IronShader =
    @"#pragma body\n"
    @"%@\n"
    @"float mill = smoothstep(0.035,0.24,_surface.diffuse.g);\n"
    @"_surface.diffuse.rgb = float3(0.22,0.25,0.27)*(0.82+0.38*mill);\n";
static NSString *const WindowShader =
    @"#pragma arguments\n"
    @"texture2d<float> panes;\n"
    @"float nightWindows;\n"
    @"#pragma body\n"
    @"constexpr sampler panesSampler(filter::linear,mip_filter::linear,address::clamp_to_edge);\n"
    @"float2 code = _surface.diffuseTexcoord;\n"
    @"int cell = int(floor(code.x))%64;\n"
    @"float2 pane = saturate((fract(code)-0.125)/0.75);\n"
    @"float2 tex = (float2(cell%8,cell/8)+0.04+pane*0.92)/8.0;\n"
    @"float2 d = float2(min(pane.x,1.0-pane.x),pane.y)*in.windowLight.yz;\n"
    @"float2 visible = 0.5+0.5*d*rsqrt(1.0+d*d);\n"
    @"float contact = visible.x*visible.y;\n"
    @"\n"
    @"float visibility = in.windowLight.x*(in.windowLight.y > 0.0 ? contact : 1.0);\n"
    @"\n"
    @"float3 daylight = float3(0.82,0.94,1.0)*mix(1.16,0.64,pane.y);\n"
    @"float3 blind = float3(2.38,1.87,1.24);\n"
    @"float3 transmission = cell == 2 ? blind : daylight*(cell == 4 ? 0.37 : 0.82);\n"
    @"\n"
    @"float3 backing=panes.sample(panesSampler,tex).rgb;\n"
    @"_surface.diffuse.rgb = backing*transmission*0.35;\n"
    @"float lit = step(0.61,fract(sin(float(cell+7)*12.9898)*43758.5453));\n"
    @"_surface.emission.rgb += sqrt(saturate(backing*1.6))*float3(1.04,.68,.30)*lit*nightWindows*(.55+.45*visibility);\n"
    @"_surface.ambient.rgb *= visibility;\n";
static NSString *const ShutterShader =
    @"#pragma body\n"
    @"_surface.diffuse.rgb *= 0.62+0.38*smoothstep(0.0,0.18,fract(_surface.diffuseTexcoord.y*22.0));\n";
static NSString *const TrimShader =
    @"#pragma arguments\n"
    @"texture2d<float> concrete;\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float3 position = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xyz;\n"
    @"float3 n = (scn_frame.inverseViewTransform * float4(_surface.normal,0.0)).xyz;\n"
    @"float2 wall = float2(dot(position.xz,float2(-n.z,n.x)),position.y);\n"
    @"float2 uv = abs(n.y)>0.7 ? position.xz : wall;\n"
    @"float streak = concrete.sample(tiled,uv*float2(0.36,0.12)).g;\n"
    @"float damp = concrete.sample(tiled,uv*float2(0.083,0.21)).g;\n"
    @"_surface.diffuse.rgb *= 1.0-0.07*(1.0-smoothstep(0.045,0.088,streak))*(1.0-smoothstep(0.06,0.105,damp));\n";
static NSString *const RoofGeometry =
    @"#pragma varyings\n"
    @"float4 roofFinish;\n"
    @"#pragma body\n"
    @"out.roofFinish = _geometry.color;\n"
    @"if (_geometry.color.a == 0.0) { _geometry.color = float4(1.0); }\n";
static NSString *const RoofShader =
    @"#pragma arguments\n"
    @"texture2d<float> mineral;\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz;\n"
    @"float3 grain = mineral.sample(tiled,p/9.81).rgb;\n"
    @"float2 rotated = float2(0.8*p.x+0.6*p.y,0.8*p.y-0.6*p.x);\n"
    @"float runoff = mineral.sample(tiled,rotated/23.1).g;\n"
    @"float aged = 1.0-smoothstep(0.056,0.099,0.64*runoff+0.36*grain.g);\n"
    @"_surface.diffuse.rgb = mix(_surface.diffuse.rgb,grain,0.32)*(0.96-0.08*aged);\n"
    @"if (in.roofFinish.a < 0.5) {\n"
    @"    float patina = clamp(0.61+3.1*_surface.diffuse.g,0.68,1.22);\n"
    @"    _surface.diffuse.rgb = in.roofFinish.rgb*patina;\n"
    @"    _surface.multiply.rgb = 1.0;\n"
    @"}\n";
static NSString *const WarningShader =
    @"#pragma body\n"
    @"float2 p = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xz*20.0;\n"
    @"float2 dotUV = fract(p)-0.5;\n"
    @"float weight = saturate(1.0-length(fwidth(p)));\n"
    @"_surface.diffuse.rgb *= 1.0+weight*(1.9*dotUV.y-0.24)*(1.0-smoothstep(0.18,0.27,length(dotUV)));\n";
static NSString *const PlasterShader =
    @"#pragma arguments\n"
    @"texture2d<float> weathering;\n"
    @"#pragma body\n"
    @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(4));\n"
    @"float2 uv = _surface.diffuseTexcoord;\n"
    @"float3 grain = weathering.sample(tiled,uv*0.68).rgb;\n"
    @"float3 patches = weathering.sample(tiled,float2(uv.y,-uv.x)*0.43).rgb;\n"
    @"_surface.diffuse.rgb = mix(_surface.diffuse.rgb,grain,0.44)+0.26*(patches-0.42);\n";
static void SetSurface(SCNMaterial *material,NSString *surface) {
    material.shaderModifiers = @{SCNShaderModifierEntryPointSurface:surface};
}


static NSString *const PhotoNightShader =
    @"#pragma arguments\n"
    @"texture2d<float> windowMask;\n"
    @"float3 photoLighting;\n"
    @"#pragma body\n"
    @"float nightWindows=photoLighting.x, windowMaskRepeat=photoLighting.y;\n"
    @"if (nightWindows > 0.001) {\n"
    @"    constexpr sampler nearestWindow(filter::nearest,address::clamp_to_edge);\n"
    @"    float2 uv = _surface.diffuseTexcoord;\n"
    @"    float2 sampleUV=mix(saturate(uv),fract(uv),windowMaskRepeat);\n"
    @"    float3 mark = windowMask.sample(nearestWindow,sampleUV).rgb;\n"
    // RG8 samples have zero blue. The RGBA8 fallback carries explicit coverage.
    @"    float coverage = max(mark.b,step(0.5/255.0,max(mark.r,mark.g)));\n"
    @"    float3 world = (scn_frame.inverseViewTransform * float4(_surface.position,1.0)).xyz;\n"
    @"    float2 dx = dfdx(uv), dy = dfdy(uv);\n"
    @"    float det = dx.x*dy.y-dx.y*dy.x;\n"
    @"    float2 delta = mark.xy-sampleUV;\n"
    @"    // One stable world-space identity per measured window, not per pixel.\n"
    @"    float3 center = world;\n"
    @"    if (abs(det)>1e-10) center += (dfdx(world)*(delta.x*dy.y-delta.y*dy.x)+dfdy(world)*(dx.x*delta.y-dx.y*delta.x))/det;\n"
    @"    float lit=step(0.61,fract(sin(dot(floor(center*2.0+0.5),float3(12.9898,42.331,78.233)))*43758.5453));\n"
    @"    float contrast = sqrt(saturate(dot(_surface.diffuse.rgb,float3(.2126,.7152,.0722))*1.6));\n"
    @"    _surface.emission.rgb += float3(1.05,.64,.27)*contrast*coverage*lit*nightWindows;\n"
    @"}\n";

static void ApplyPhotoNight(LCNightWindowMasks *masks,SCNMaterial *material,LCPhotoRecord *record,NSDictionary *fit) {
    SCNMaterialProperty *mask=[masks propertyForRecord:record fittedGrid:fit];
    if (!mask) return;
    [material setValue:mask forKey:@"windowMask"];
    [material setValue:[NSValue valueWithSCNVector3:SCNVector3Make(0,fit!=nil,0)] forKey:@"photoLighting"];
    SetSurface(material,PhotoNightShader);
}

static SCNMaterial *NightMarqueeMaterial(SCNMaterial *source,NSDictionary *mark) {
    SCNMaterial *material=[source copy];
    NSMutableDictionary *shaders=[material.shaderModifiers mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *declarations=@"float nightMarquee;\nfloat marqueeStrength;\nfloat4 marqueeBounds;";
    NSString *body=@"if (nightMarquee > 0.001) {\n"
        @"    float2 uv=_surface.diffuseTexcoord;\n"
        @"    float2 p=(uv-marqueeBounds.xy)/(marqueeBounds.zw-marqueeBounds.xy);\n"
        @"    float2 edge=smoothstep(float2(.012,.065),float2(.024,.09),min(p,1.-p));\n"
        @"    float3 ink=saturate(_surface.diffuse.rgb);\n"
        @"    float glyph=smoothstep(.22,.64,dot(ink,float3(.2126,.7152,.0722)));\n"
        @"    _surface.emission.rgb += ink*glyph*edge.x*edge.y*marqueeStrength*nightMarquee;\n"
        @"}\n";
    shaders[SCNShaderModifierEntryPointSurface]=LCShaderExtension(shaders[SCNShaderModifierEntryPointSurface],
        @"#pragma arguments",declarations,body);
    material.shaderModifiers=shaders;
    SCNVector4 bounds=SCNVector4Make([mark[@"u0"] floatValue],1-[mark[@"v1"] floatValue],
                                     [mark[@"u1"] floatValue],1-[mark[@"v0"] floatValue]);
    [material setValue:[NSValue valueWithSCNVector4:bounds] forKey:@"marqueeBounds"];
    [material setValue:mark[@"nightEmission"] forKey:@"marqueeStrength"];
    [material setValue:@0.f forKey:@"nightMarquee"];
    return material;
}

static SCNMaterial *CityTint(SCNMaterial *source,uint32_t color) {
    SCNMaterial *material = [source copy];
    material.multiply.contents = LCCityPaint(color,1);
    material.doubleSided = YES;
    return material;
}

static SCNMaterial *Enamel(uint32_t color) {
    SCNMaterial *material = LCCityMaterial(color,NO);
    material.doubleSided = YES;
    return material;
}

static id ArchitectureImage(NSString *file,NSUInteger tile,BOOL optional) {
    NSURL *url = LCBuildingTextureFile(file);
    if (optional && ![NSFileManager.defaultManager fileExistsAtPath:url.path]) return nil;
    if(!tile && LCCompactView(LCCityViewDistance()))tile=256;
    CGImageRef image = LCCityImageAtURL(url,tile);
    if (!image) [NSException raise:NSInternalInconsistencyException format:@"Missing building texture: %@",url.path];
    return CFBridgingRelease(image);
}

static SCNMaterial *ArchitecturePhoto(NSString *name,BOOL tiled,id<MTLTexture> blocks) {
    NSString *path = [name stringByAppendingPathExtension:@"jpg"];
    NSURL *url = LCBuildingTextureFile(path);
    SCNMaterial *material = [SCNMaterial material];
    material.name = url.path;
    material.lightingModelName = SCNLightingModelLambert;
    material.locksAmbientWithDiffuse = YES;
    if (blocks) {
        material.diffuse.contents=blocks;
    } else if (tiled) {
        material.diffuse.contents = ArchitectureImage(path,256,NO);
        LCSurfaceTile(material,(simd_float2){1,1});
    } else {
        // The uncooked fallback retains the original SceneKit URL semantics.
        if (![NSFileManager.defaultManager fileExistsAtPath:url.path])
            [NSException raise:NSInternalInconsistencyException format:@"Missing building texture: %@",url.path];
        material.diffuse.contents = url;
    }
    material.diffuse.mipFilter = SCNFilterModeLinear;
    material.diffuse.maxAnisotropy = 8;
    return material;
}

SCNMaterial *LCArchitecturePhoto(NSString *name,BOOL tiled) {
    return ArchitecturePhoto(name,tiled,nil);
}

static SCNMaterial *Iron(SCNMaterial *steel,BOOL bars) {
    SCNMaterial *material = [steel copy];
    NSString *pattern = bars ? [NSString stringWithFormat:BarsShader,material.diffuse.contentsTransform.m11] : @"";
    SetSurface(material,[NSString stringWithFormat:IronShader,pattern]);
    return material;
}

static SCNMaterial *Lens(uint32_t color,int phase) {
    SCNMaterial *material = LCCityMaterial(color,YES);
    NSString *condition = phase==3 ? @"activeLens!=2" : [NSString stringWithFormat:@"activeLens==%d",phase];
    SetSurface(material,[NSString stringWithFormat:LensShader,condition]);
    return material;
}

static SCNMaterialProperty *LinearProperty(id contents) {
    SCNMaterialProperty *sheet = [SCNMaterialProperty materialPropertyWithContents:contents];
    sheet.mipFilter = SCNFilterModeLinear;
    return sheet;
}

static SCNMaterial *WindowGlass(SCNMaterial *cast) {
    SCNMaterial *material = LCCityMaterial(0xffffff,YES);
    material.blendMode = SCNBlendModeAlpha;
    material.transparencyMode = SCNTransparencyModeAOne;
    material.writesToDepthBuffer = NO;
    NSMutableArray *images = [NSMutableArray arrayWithCapacity:6];
    for (NSString *face in @[@"px",@"nx",@"py",@"ny",@"pz",@"nz"]) {
        [images addObject:ArchitectureImage([face stringByAppendingPathExtension:@"png"],0,NO)];
    }
    [material setValue:LinearProperty(images) forKey:@"streetMap"];
    [material setValue:cast.diffuse forKey:@"paneStains"];
    [material setValue:@1.f forKey:@"skyReflection"];
    material.shaderModifiers = @{SCNShaderModifierEntryPointGeometry:WindowGeometry,SCNShaderModifierEntryPointFragment:GlassShader};
    return material;
}

SCNMaterial *LCRoomMaterial(void) {
    SCNMaterial *material = LCCityMaterial(0xffffff,YES);
    SCNMaterialProperty *sheet = LinearProperty(ArchitectureImage(@"rooms.jpg",0,NO));
    sheet.maxAnisotropy = 4;
    [material setValue:sheet forKey:@"roomSheet"];
    SetSurface(material,RoomShader);
    return material;
}

static SCNMaterial *Lettering(void) {
    CTFontRef font = CTFontCreateWithName(CFSTR("HelveticaNeue-Bold"),34,NULL);
    NSString *symbols = @"←↑→↔↙ÉÈÊËÀÂÇÎÏÔÙÛ";
    CTFontRef arrows = CTFontCreateForString(font,(__bridge CFStringRef)symbols,CFRangeMake(0,5));
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef ink = CGBitmapContextCreate(NULL,768,336,8,0,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    CGContextSetRGBFillColor(ink,1,1,1,1);
    for (NSUInteger i=0;i<95+symbols.length;++i) {
        CTFontRef face = i>=95 && i<100 ? arrows : font;
        UniChar c = i<95 ? (UniChar)(32+i) : [symbols characterAtIndex:i-95];
        CGGlyph glyph;
        if (!CTFontGetGlyphsForCharacters(face,&c,&glyph,1)) continue;
        CGRect bounds = CTFontGetBoundingRectsForGlyphs(face,kCTFontOrientationHorizontal,&glyph,NULL,1);
        CGPoint p = CGPointMake(48*(i%16)+24-CGRectGetMidX(bounds),48*(6-i/16)+12-CGRectGetMidY(bounds));
        CTFontDrawGlyphs(face,&glyph,&p,1,ink);
    }
    CFRelease(arrows);
    CFRelease(font);
    SCNMaterial *material = LCCityMaterial(0xffffff,YES);
    material.name=@"Street lettering atlas";
    material.diffuse.contents = CFBridgingRelease(CGBitmapContextCreateImage(ink));
    CGContextRelease(ink);
    material.diffuse.mipFilter = SCNFilterModeLinear;
    SetSurface(material,LettersShader);
    return material;
}

SCNMaterial *LCParkingLetter(SCNMaterial *lettering) {
    SCNMaterial *letter = [lettering copy];
    SCNMatrix4 transform = SCNMatrix4MakeScale(1.f/16,1.f/7,1);
    transform.m41 = 0;
    transform.m42 = 3.f/7;
    letter.diffuse.contentsTransform = transform;
    return letter;
}

static SCNMaterial *CityStreetArtPage(NSInteger page) {
    NSCAssert(page>=0 && page<LCStreetArtPageCount,@"Invalid graffiti page");
    SCNMaterial *art=LCCityMaterial(0xffffff,NO);
    NSString *file=[NSString stringWithFormat:@"street-art-%ld.png",(long)page];
    art.name=file;
    art.diffuse.contents=ArchitectureImage(file,0,NO);
    NSCAssert(art.diffuse.contents,@"Missing calibrated graffiti page %@",file);
    art.diffuse.wrapS=art.diffuse.wrapT=SCNWrapModeClamp;
    art.diffuse.mipFilter=SCNFilterModeLinear;art.diffuse.maxAnisotropy=4;
    art.transparency=.83;art.writesToDepthBuffer=NO;
    return art;
}

#if TARGET_OS_OSX
// The cooker stores a BC1 or BC7 mip chain for each eligible opaque photograph.
// This file mapping is shared across the palette. Unused payloads stay on disk.
typedef struct {
    char name[64];
    uint16_t width,height;
    uint32_t offset,length,codec;
} LCPhotoBlock;
_Static_assert(sizeof(LCPhotoBlock)==80,"BCP2 directory entry");

@interface LCPhotoBlocks : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device roots:(NSArray<NSURL *> *)roots;
- (id<MTLTexture>)textureNamed:(NSString *)name;
@end

@implementation LCPhotoBlocks {
    id<MTLDevice> _device;
    NSData *_file;
    NSUInteger _stride;
    NSDictionary<NSString *,NSNumber *> *_entries;
    NSMapTable<NSString *,id<MTLTexture>> *_live;
}
- (LCPhotoBlock)entryAtIndex:(NSUInteger)index {
    // BCP1 is the same little-endian prefix without the format field.
    LCPhotoBlock entry={.codec=1};
    memcpy(&entry,(const uint8_t *)_file.bytes+8+index*_stride,_stride);
    return entry;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device roots:(NSArray<NSURL *> *)roots {
    if (!(self=[super init]) || !device.hasUnifiedMemory || !device.supportsBCTextureCompression) return nil;
    _device=device;
    for (NSURL *root in roots) {
        NSURL *url=[root URLByAppendingPathComponent:@"city-photos.bin"];
        _file=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedAlways error:NULL];
        if (_file) break;
    }
    if (_file.length<8) return nil;
    if (!memcmp(_file.bytes,"BCP2",4)) _stride=sizeof(LCPhotoBlock);
    else if (!memcmp(_file.bytes,"BCP1",4)) _stride=offsetof(LCPhotoBlock,codec);
    else return nil;
    uint32_t count;
    memcpy(&count,(const uint8_t *)_file.bytes+4,4);
    if (count>4096 || count>(_file.length-8)/_stride) return nil;
    NSMutableDictionary *entries=[NSMutableDictionary dictionaryWithCapacity:count];
    for (uint32_t i=0;i<count;++i) {
        LCPhotoBlock entry=[self entryAtIndex:i];
        const LCPhotoBlock *r=&entry;
        if (r->name[63] || !r->width || !r->height || r->width>512 || r->height>512 ||
            r->width%4 || r->height%4 || r->offset<8+count*_stride || r->offset>_file.length ||
            r->length>_file.length-r->offset || (r->codec!=1 && r->codec!=7)) return nil;
        NSString *name=[NSString stringWithUTF8String:r->name];
        if (!name.length || entries[name]) return nil;
        entries[name]=@(i);
    }
    _entries=entries.copy;
    _live=[NSMapTable strongToWeakObjectsMapTable];
    return self;
}

- (id<MTLTexture>)texture:(LCPhotoBlock)entry {
    NSUInteger w=entry.width,h=entry.height;
    MTLPixelFormat format=entry.codec==7 ? MTLPixelFormatBC7_RGBAUnorm_sRGB : MTLPixelFormatBC1_RGBA_sRGB;
    NSUInteger blockBytes=entry.codec==7 ? 16 : 8;
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
                                                                                width:w height:h mipmapped:YES];
    desc.storageMode=MTLStorageModeShared;
    desc.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> texture=[_device newTextureWithDescriptor:desc];
    if (!texture) return nil;
    const uint8_t *blocks=(const uint8_t *)_file.bytes+entry.offset;
    NSUInteger left=entry.length;
    for (NSUInteger i=0;i<texture.mipmapLevelCount;++i) {
        NSUInteger row=((w+3)/4)*blockBytes,bytes=row*((h+3)/4);
        if (left<bytes) return nil;
        [texture replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:i withBytes:blocks bytesPerRow:row];
        left-=bytes;
        blocks+=bytes;
        w=MAX(1,w/2);
        h=MAX(1,h/2);
    }
    return left ? nil : texture;
}

- (id<MTLTexture>)textureNamed:(NSString *)name {
    NSNumber *slot=_entries[name];
    if (!slot) return nil;
    @synchronized (_live) {
        id<MTLTexture> texture=[_live objectForKey:name];
        if (!texture) {
            texture=[self texture:[self entryAtIndex:slot.unsignedIntegerValue]];
            if (!texture) return nil;
            texture.label=name;
            [_live setObject:texture forKey:name];
        }
        return texture;
    }
}
@end

#endif

@interface LCCityFinishes : NSObject
#if TARGET_OS_OSX
@property(nonatomic,strong) LCPhotoBlocks *photos;
#endif
- (SCNMaterial *)photoNamed:(NSString *)name;
@property(nonatomic,strong) LCCityMap *city;
@property(nonatomic,strong) LCStreetFinishes *street;
@property(nonatomic,strong) LCNightWindowMasks *masks;
@end

@implementation LCCityFinishes {
    SCNMaterial *_cast,*_deck,*_plaster,*_steel,*_letters;
    SCNMaterialProperty *_panes;
}
- (SCNMaterial *)photoNamed:(NSString *)name {
    // Setting an NSURL on the property can decode a full image immediately.
    // Replacing it later leaves the raster alive until the scene commits.
    id<MTLTexture> blocks=nil;
#if TARGET_OS_OSX
    blocks=[_photos textureNamed:[name stringByAppendingPathExtension:@"jpg"]];
#endif
    return ArchitecturePhoto(name,NO,blocks);
}
- (SCNMaterial *)cast { return _cast ?: (_cast=LCArchitecturePhoto(@"concrete_wall_006",YES)); }
- (SCNMaterial *)deck { return _deck ?: (_deck=LCArchitecturePhoto(@"concrete_floor_02",YES)); }
- (SCNMaterial *)plaster { return _plaster ?: (_plaster=LCArchitecturePhoto(@"plastered_wall_02",YES)); }
- (SCNMaterial *)steel { return _steel ?: (_steel=LCArchitecturePhoto(@"metal_plate_02",YES)); }
- (SCNMaterialProperty *)panes { return _panes ?: (_panes=LinearProperty(ArchitectureImage(@"panes.jpg",0,NO))); }

- (SCNMaterial *)streetFinish:(NSUInteger)slot slots:(NSArray<SCNMaterial *> *)slots {
    // Match the packet's fixed slot numbers. Alias roles share one live
    // object. Tint and shader variants are independent mutable copies.
    static NSString *const names[LCMeshFittedFacadeStart]={
        [0]=@"earth",[1]=@"lanes",[2]=@"sidewalk",[3]=@"curb",[9]=@"paint",[10]=@"lot",
        [37]=@"trail",[46]=@"repair",[47]=@"dust",[LCMeshGroundConcrete]=@"groundConcrete",
        [LCMeshYellowPaint]=@"yellow",[LCMeshPaverWalk]=@"paverWalk",[LCMeshAsphaltWalk]=@"asphaltWalk",
        [LCMeshAsphaltLot]=@"asphaltLot",[LCMeshLawn]=@"lawn",[LCMeshSand]=@"sand",[LCMeshWater]=@"water",
        [LCMeshManholeA]=@"manhole-a",[LCMeshManholeB]=@"manhole-b",[LCMeshStormDrain]=@"storm-drain",
        [LCMeshYardWhitePaint]=@"yardMarking",[LCMeshBikeLane]=@"bikeLane"
    };
    if (names[slot]) {
        SCNMaterial *surface=[_street finish:names[slot] deck:self.deck cast:self.cast];
        return slot==3 ? CityTint(surface,0xede9e5) : surface;
    }
    LCCityMap *city=_city;
    switch (slot) {
        case 4: {
            SCNMaterial *roof=CityTint(self.deck,0xbca791);
            roof.shaderModifiers=@{SCNShaderModifierEntryPointGeometry:RoofGeometry,SCNShaderModifierEntryPointSurface:RoofShader};
            [roof setValue:self.cast.diffuse forKey:@"mineral"];
            return roof;
        }
        case 5: return CityTint(self.steel,0x35424c);
        case 6: return CityTint(slots[7],0xb54b34);
        case 7: {
            SCNMaterial *trim=CityTint(self.plaster,0xfff9e6);
            [trim setValue:self.cast.diffuse forKey:@"concrete"];
            SetSurface(trim,TrimShader);
            return trim;
        }
        case 8: return CityTint(self.cast,0xe2dfd1);
        case 11: return [self.steel copy];
        case LCMeshWindowRecess: return CityTint(self.plaster,0x72655b);
        case LCMeshEntrance: {
            SCNMaterial *door=LCCityMaterial(0xffffff,NO);
            door.name=@"doors.jpg";
            door.diffuse.contents = ArchitectureImage(door.name,0,NO);
            door.diffuse.mipFilter=SCNFilterModeLinear;
            door.diffuse.maxAnisotropy=4;
            return door;
        }
        case 30: return Iron(self.steel,YES);
        case 31: {
            SCNMaterial *windows=LCCityMaterial(0xffffff,NO);
            [windows setValue:self.panes forKey:@"panes"];
            [windows setValue:@0.f forKey:@"nightWindows"];
            windows.shaderModifiers=@{SCNShaderModifierEntryPointGeometry:WindowGeometry,SCNShaderModifierEntryPointSurface:WindowShader};
            return windows;
        }
        case 32: {
            SCNMaterial *shutter=CityTint(self.steel,0x758586);
            SetSurface(shutter,ShutterShader);
            return shutter;
        }
        case LCMeshStone: {
            SCNMaterial *stone=CityTint(self.deck,0xbeb6a7);
            stone.name=@"CityMap:weathered-stone";
            stone.diffuse.wrapT=SCNWrapModeClamp;
            [stone setValue:self.plaster.diffuse forKey:@"plaster"];
            [stone setValue:self.cast.diffuse forKey:@"patina"];
            SetSurface(stone,StoneShader);
            return stone;
        }
        case 34: return CityTint(slots[8],0xc77556);
        case 36: return CityTint(slots[8],0xc5ac84);
        case 38: return Enamel(0xd32223);
        case 39: return Enamel(0xfffced);
        case 40: return Enamel(0x125bb0);
        case 41: return Enamel(0x23252b);
        case 42: return Lens(0xff2519,0);
        case 43: return Lens(0xffc22a,1);
        case 44: return Lens(0x00f399,2);
        case 45: return WindowGlass(self.cast);
        case LCMeshGreenPaintedTrim: return CityTint(slots[7],0x467966);
        case LCMeshOrange: return CityTint(slots[7],0xff7324);
        case LCMeshWarning: {
            SCNMaterial *warning=CityTint(self.plaster,0xf5bd53);
            SetSurface(warning,WarningShader);
            return warning;
        }
        case LCMeshSoil: return CityTint(self.cast,0x624935);
        // The garage keeps a transformed copy. Keep the original in this
        // palette so later street signs reuse the same generated glyph sheet.
        case LCMeshLetters: return _letters ?: (_letters=Lettering());
        case LCMeshHand: return Lens(0xff4522,3);
        case LCMeshWalk: return Lens(0xfff9e5,2);
        case LCMeshBrick: return LCArchitecturePhoto(@"red_brick_03",YES);
        case LCMeshWoodWalk: {
            SCNMaterial *timber=SCNMaterial.material;
            timber.lightingModelName=SCNLightingModelLambert;
            timber.diffuse.contents = LCCityTileSource(city.roots,@"street-props/wood2.jpg");
            LCSurfaceTile(timber,(simd_float2){1,1});
            return timber;
        }
        case LCMeshAggregate: return CityTint(self.cast,0xdbc3a4);
        case LCMeshJoint: return CityTint(self.steel,0x413c39);
        case LCMeshShelterPoster: {
            SCNMaterial *poster=LCCityMaterial(0xffffff,NO);
            poster.diffuse.contents=CFBridgingRelease(LCCityImageAtURL([city.directory URLByAppendingPathComponent:@"shelter-posters.jpg"],0));
            poster.diffuse.intensity=1.65;
            poster.diffuse.mipFilter=SCNFilterModeLinear;
            poster.diffuse.maxAnisotropy=4;
            return poster;
        }
        case LCMeshDeckLight: return LCCityMaterial(0xfff3cf,YES);
        case LCMeshCourtTape: {
            SCNMaterial *courtTape=SCNMaterial.material;
            courtTape.lightingModelName=SCNLightingModelLambert;
            courtTape.diffuse.contents=LCCityTileSource(city.roots,@"street-props/fabric.jpg");
            LCSurfaceTile(courtTape,(simd_float2){1,1});
            return courtTape;
        }
        case LCMeshYardYellowPaint: {
            SCNMaterial *yellow=CityTint(slots[LCMeshYardWhitePaint],0xf6c84a);
            yellow.name=@"StreetBlock:yard-yellow-marking";
            return yellow;
        }
        case LCMeshGuardCap: return Iron(self.steel,NO);
    }
    if (slot>=LCMeshMarqueeStart && slot<LCMeshMarqueeStart+LCMarqueeFinishCount) {
        SCNMaterial *canopy=LCArchitecturePhoto(@"canopy_metal",YES);
        return [LCPalette marqueeFinishesWithSteel:self.steel ribbed:canopy][slot-LCMeshMarqueeStart];
    }
    [NSException raise:NSInternalInconsistencyException format:@"Unmapped street slot %lu",(unsigned long)slot];
    return nil;
}
@end

static SCNMaterial *ArchitectureFinish(NSArray<SCNMaterial *> *slots, NSInteger slot,LCCityFinishes *library) {
    LCNightWindowMasks *masks=library.masks;
    LCPaint *warm = [LCPaint colorWithRed:.94 green:.92 blue:.87 alpha:1];
    if (LCMeshIsFittedFacade(slot)) {
        NSDictionary *fit=LCFittedFacades()[slot-LCMeshFittedFacadeStart];
        SCNMaterial *wall = [library photoNamed:fit[@"name"]];
        wall.multiply.contents = warm;
        wall.diffuse.wrapS = wall.diffuse.wrapT = SCNWrapModeRepeat;
        ApplyPhotoNight(masks,wall,nil,fit);
        return wall;
    }
    if (LCMeshIsFittedWindow(slot)) {
        NSInteger index=slot-LCMeshFittedWindowStart();
        NSDictionary *fit=LCFittedFacades()[index];
        SCNMaterial *wall=slots[LCMeshFittedFacadeStart+index];
        SCNMaterial *pane = LCCityMaterial(0xffffff,NO);
        pane.shaderModifiers = @{SCNShaderModifierEntryPointGeometry:WindowGeometry,SCNShaderModifierEntryPointSurface:GlazingShader};
        float left = [fit[@"left"] floatValue];
        SCNVector4 bounds = SCNVector4Make(left,[fit[@"head"] floatValue],1-left,[fit[@"sill"] floatValue]);
        SCNVector3 grid = SCNVector3Make([fit[@"columns"] floatValue],[fit[@"rows"] floatValue],8);
        [pane setValue:[NSValue valueWithSCNVector4:bounds] forKey:@"openingBounds"];
        [pane setValue:[NSValue valueWithSCNVector3:grid] forKey:@"bayGrid"];
        [pane setValue:library.panes forKey:@"panes"];
        [pane setValue:wall.diffuse forKey:@"facadePhoto"];
        [pane setValue:@0.f forKey:@"nightWindows"];
        return pane;
    }
    if (LCMeshIsStorefront(slot)) {
        NSDictionary *bay=LCArchitectureCatalog()[@"bays"][slot-LCMeshBayStart()];
        SCNMaterial *material = [library photoNamed:bay[@"name"]];
        material.multiply.contents = warm;
        ApplyPhotoNight(masks,material,[[LCPhotoRecord alloc] initWithEntry:bay directory:LCBuildingTextureDirectory().path],nil);
        return material;
    }
    if (slot<LCMeshWeatheredPlaster()) {
        NSDictionary *panel=LCArchitectureCatalog()[@"panels"][slot-LCMeshPanelStart()];
        NSString *name = panel[@"name"];
        SCNMaterial *material = [library photoNamed:name];
        material.multiply.contents = warm;
        material.diffuse.wrapS = material.diffuse.wrapT = SCNWrapModeRepeat;
        float tileMeters = [panel[@"finish"] isEqualToString:@"residential"] ? [panel[@"tileMeters"] floatValue] : 2.f;
        NSCAssert(tileMeters > 0, @"Invalid panel dimensions: %@", name);
        material.diffuse.contentsTransform = SCNMatrix4MakeScale(1.f/tileMeters,1.f/tileMeters,1);
        if (panel[@"roofKind"]) {
            // Keep the genuine photographed roof color rather than warming
            // slate into muddy olive. Separate restrained tangent normals
            // provide actual relief under the existing day/night lighting.
            material.multiply.contents=[LCPaint colorWithRed:.98f green:.98f blue:.98f alpha:1];
            material.normal.contents=ArchitectureImage(panel[@"normalMap"],0,NO);
            material.normal.contentsTransform=material.diffuse.contentsTransform;
            material.normal.wrapS=material.normal.wrapT=SCNWrapModeRepeat;
            material.normal.minificationFilter=material.normal.magnificationFilter=material.normal.mipFilter=SCNFilterModeLinear;
            material.normal.maxAnisotropy=8;
            material.normal.intensity=[panel[@"normalIntensity"] floatValue];
        }
        return material;
    }
    if (slot==LCMeshPlasterTrim()) return CityTint(library.plaster,0xfff9e6);
    if (slot==LCMeshWeatheredPlaster() || slot==LCMeshCleanPlaster()) {
        SCNMaterial *stucco=slots[LCArchitecturePanelNamed(@"photo_stucco")];
        if (slot==LCMeshWeatheredPlaster()) {
            SCNMaterial *weathered=[library.plaster copy];
            [weathered setValue:stucco.diffuse forKey:@"weathering"];
            SetSurface(weathered,PlasterShader);
            return weathered;
        }
        SCNMaterial *domestic=CityTint(library.plaster,0xf5efe1);
        NSString *domesticShader=@"#pragma arguments\ntexture2d<float> weathering;\n#pragma body\n"
            @"constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(4));\n"
            @"float2 uv=_surface.diffuseTexcoord; float3 grain=weathering.sample(tiled,uv*1.12).rgb;\n"
            @"float3 patches=weathering.sample(tiled,float2(uv.y,-uv.x)*.51).rgb;\n"
            @"_surface.diffuse.rgb=mix(_surface.diffuse.rgb,grain,.15)+.09*(patches-.42);\n";
        [domestic setValue:stucco.diffuse forKey:@"weathering"];SetSurface(domestic,domesticShader);
        return domestic;
    }
    if (LCMeshIsElevation(slot)) {
        LCPhotoSource *source=LCPhotoElevationCatalog()[slot-LCMeshElevationStart()];
        // The landmark calibration aliases an existing fitted photograph.
        // Its raw CGImage is owned by the same URL-keyed texture registry.
        SCNMaterial *material=nil;
        if(source.landmarkOnly) {
            NSUInteger fitIndex=[LCFittedFacades() indexOfObjectPassingTest:^BOOL(NSDictionary *fit,NSUInteger i,BOOL *stop){
                return [fit[@"name"] isEqual:source.record.name];
            }];
            NSCAssert(fitIndex!=NSNotFound,@"Landmark must reference an existing fitted source");
            SCNMaterial *shared=slots[LCMeshFittedFacadeStart+fitIndex];
            material=SCNMaterial.material;material.name=shared.name;
            material.lightingModelName=SCNLightingModelLambert;material.locksAmbientWithDiffuse=YES;
            material.diffuse.contents=shared.diffuse.contents;
            material.diffuse.mipFilter=SCNFilterModeLinear;material.diffuse.maxAnisotropy=8;
            material.diffuse.wrapS=material.diffuse.wrapT=SCNWrapModeClamp;material.multiply.contents=warm;
            NSCAssert(material.diffuse.contents==shared.diffuse.contents,@"Landmark photograph was unnecessarily duplicated");
        } else {
            BOOL original=NO;
            material=[source makeElevationMaterialUsingOriginal:&original];
#if TARGET_OS_OSX
            // Only untouched source photos qualify for the cooked mip chain.
            // Repaired backdrops, transformed thumbnails and missing entries
            // retain the same calibrated raster and sampler as before.
            if (original) {
                id<MTLTexture> blocks=[library.photos textureNamed:source.record.path.lastPathComponent];
                if(blocks)material.diffuse.contents=blocks;
            }
#endif
        }
        ApplyPhotoNight(masks,material,source.record,nil);
        return material;
    }
    if (slot<LCMeshPhotoPierStart()) {
        NSInteger index=slot-LCMeshElevationStart()-LCPhotoElevationCatalog().count;
        NSInteger source=LCNightMarqueeSources()[index].integerValue;
        return NightMarqueeMaterial(slots[source],LCNightMarqueeProfile(source));
    }
    if (LCMeshIsPhotoPier(slot)) return LCPhotoElevationCatalog()[slot-LCMeshPhotoPierStart()].masonryMaterial;
    if (slot<LCMeshLandmarkAshlar()) return LCGroundSectionMaterial(slot);
    if (slot==LCMeshLandmarkAshlar()) return LCArchitecturePhoto(@"landmark-ashlar",YES);
    if (slot==LCMeshLandmarkStainedGlass()) return LCArchitecturePhoto(@"landmark-stained-glass",YES);
    if (slot==LCMeshLandmarkClock()) return LCArchitecturePhoto(@"landmark-clock",NO);
    [NSException raise:NSInternalInconsistencyException format:@"Unmapped city slot %ld",(long)slot];
    return nil;
}

LCMaterialSlots *LCCityPalette(LCCityMap *city,id landCover) {
    return LCCityPaletteWithNightWindows(city,landCover,YES);
}

LCMaterialSlots *LCCityPaletteWithNightWindows(LCCityMap *city,id landCover,BOOL includeWindowMasks) {
    LCCityFinishes *library=[LCCityFinishes new];
    library.city=city;
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    library.masks=[[LCNightWindowMasks alloc] initWithDevice:device illuminated:includeWindowMasks];
#if TARGET_OS_OSX
    library.photos=[[LCPhotoBlocks alloc] initWithDevice:device roots:city.roots];
#endif
    library.street=[[LCStreetFinishes alloc] initWithRoots:city.roots low:city.low landCover:landCover];
    LCMaterialSlots *palette=[[LCMaterialSlots alloc] initWithCount:LCMeshMaterialCount() resolve:^SCNMaterial *(NSArray *slots,NSUInteger slot) {
        NSInteger page=LCStreetArtPageForSlot(slot);
        SCNMaterial *material;
        if (page>=0) material=CityStreetArtPage(page);
        else if (slot<LCMeshFittedFacadeStart) material=[library streetFinish:slot slots:slots];
        else material=ArchitectureFinish(slots,slot,library);
        LCUseVertexVisibility(material,NO);
        return material;
    }];
    palette.canonicalSlot=^NSUInteger(NSUInteger slot) {
        switch (slot) {
            case 35: case 70: return LCMeshSidewalk;
            case LCMeshStreetWindow: return 31;
            case 51: return 32;
            case LCMeshSlabWalk: return LCMeshGroundConcrete;
            case LCMeshNaturalWalk: return LCMeshCycleway;
            case 78: case 95: return 7;
            case LCMeshYardRepair: return 46;
            case LCMeshYardDust: return 47;
            case 48: case 65: case 79: case 80: case 88: case 94: case 96:
            case 98: case 99: case 101: case 102: return 8;
        }
        if ((slot>=12 && slot<28) || slot==LCMeshHotelSkyline || slot==LCMeshHistoricBrickSkyline || slot==LCMeshApartmentSkyline) {
            NSInteger skyline=slot>=20 && slot<28 ? slot-8 : slot;
            return LCMeshFittedFacadeStart+LCFacadeChoices(skyline,0).firstObject.unsignedIntegerValue;
        }
        NSInteger page=LCStreetArtPageForSlot(slot);
        if (page>=0 && LCMeshIsStreetArtOverpaint(slot)) return LCMeshStreetArtPageSlot(page,NO);
        return slot;
    };
    return palette;
}
