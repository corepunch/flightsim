#import "Harbor.h"
#import "../../../sources/render/ReviewModels.h"
#import <ImageIO/ImageIO.h>
#import <CoreText/CoreText.h>
#import "../../../plugins/buildings/src/LCBuilding.h"
#import "../../../plugins/mesh/Mesh.h"

static NSString *const AmbientShader =
@"#pragma body\n"
@"_surface.ambient.rgb = _surface.diffuse.rgb * float3(0.824, 0.761, 0.714);\n"
;

// The vehicle files store sky visibility in RGB, not vertex paint.
// Pass the scalar separately and stop SceneKit from tinting direct light.
static NSString *const VehicleVisibilityGeometry =
@"#pragma varyings\n"
@"float vehicleVisibility;\n"
@"#pragma body\n"
@"out.vehicleVisibility = saturate(_geometry.color.r);\n"
@"_geometry.color = float4(1.0);\n"
;

static NSString *const VehicleAmbientShader =
@"#pragma varyings\n"
@"float vehicleVisibility;\n"
@"#pragma body\n"
@"float vehicleShade = 1.0;\n"
@"_surface.ambient.rgb = _surface.diffuse.rgb * float3(0.824, 0.761, 0.714) * in.vehicleVisibility * vehicleShade;\n"
;

static NSString *const ExposureShader =
@"\n"
@"    float up = (scn_frame.inverseViewTransform * float4(_surface.normal,0.0)).y;\n"
@"    float height = (scn_node.inverseModelViewTransform * float4(_surface.position,1.0)).y;\n"
@"    float sky = smoothstep(-0.15,1.0,up);\n"
@"    float clearance = smoothstep(0.19,1.13,height);\n"
@"    float exposure = mix(0.40,0.94,clearance) + 0.30*sky;\n"
@"    _surface.ambient.rgb *= exposure * (0.78+0.65*sky);\n"
;

static NSString *const ChromeShader =
@"#pragma body\n"
@"        _output.color.rgb = _output.color.rgb*0.19 + 0.60*_surface.reflective.rgb;\n"
;

static NSString *const ReflectionClearanceShader =
@"\n"
@"        _surface.reflective.rgb *= mix(0.08,1.0,clearance);\n"
;

static NSString *const CoatShader =
@"#pragma body\n"
@"        float3 eyeDir = normalize(_surface.view);\n"
@"        float3 coatNormal = normalize(_surface.normal);\n"
@"        float3 ray = reflect(-eyeDir,coatNormal);\n"
@"        float elevation = (scn_frame.inverseViewTransform * float4(ray,0.0)).y;\n"
@"        float skyWeight = smoothstep(-0.32,0.12,elevation);\n"
@"        float grazing = 1.0-saturate(dot(eyeDir,coatNormal));\n"
@"        float fresnel = 0.065 + 0.48*pow(grazing,5.0);\n"
@"        float gloss = fresnel*mix(0.13,1.0,skyWeight);\n"
@"        _output.color.rgb = mix(_output.color.rgb,_surface.reflective.rgb,gloss);\n"
;

static NSString *const SignUniformsShader =
@"    texture2d<float> companySign;\n"
;

static NSString *const SignShader =
@"float3 signRect = panelData[0].xyz;\n"
@"if (signRect.z > 0.0) {\n"
@"    float2 signUV = (panelPoint.zy-signRect.xy)*float2(-sign(panelPoint.x),-2.0)/signRect.z + 0.5;\n"
@"    constexpr sampler signSampler(filter::linear,mip_filter::linear,address::clamp_to_zero);\n"
@"    float4 ink = companySign.sample(signSampler,signUV);\n"
@"    if (abs(panelPoint.x)>0.68) {\n"
@"        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,ink.rgb,ink.a*printOpacity);\n"
@"    }\n"
@"}\n"
;

static NSString *const PaintShader =
@"constexpr sampler paintSampler(filter::linear,mip_filter::linear,address::clamp_to_edge);\n"
@"float2 paintUV = _surface.diffuseTexcoord;\n"
@"%@\n"
@"// The lower copy only supplies the right side and right half-decks.\n"
@"float2 detailUV = paintUV;\n"
@"if (panelDetail.get_height() == 512) { detailUV.y *= 0.5; }\n"
@"// Take derivatives before switching halves. A discontinuity would\n"
@"// select the smallest mip and draw a line down the car's center.\n"
@"auto footprint = gradient2d(dfdx(detailUV),dfdy(detailUV));\n"
@"if (panelDetail.get_height() == 512 && paintUV.y < 0.625 && panelPoint.x > 0.0) {\n"
@"    detailUV.y += 0.5;\n"
@"}\n"
@"float4 hardware = panelDetail.sample(paintSampler,detailUV,footprint);\n"
@"_surface.diffuse.rgb = mix(_surface.diffuse.rgb,hardware.rgb,hardware.a);\n"
@"vehicleShade = mix(vehicleShade,1.0,hardware.a);\n"
;

static NSString *const LampUniformsShader =
@"float vehicleNight;\n";

static NSString *const LampShader =
@"float4 lampRows = panelData[1], frontBeams = panelData[2];\n"
@"if (vehicleNight > 0.001 && paintUV.y > 0.625) {\n"
@"    float u=abs(paintUV.x-0.25)*(256.0/62.0);\n"
@"    float front=step(lampRows.x,paintUV.y)*step(paintUV.y,lampRows.y)*step(paintUV.x,0.5);\n"
@"    float lenses=max(step(frontBeams.x,u)*step(u,frontBeams.y),step(frontBeams.z,u)*step(u,frontBeams.w));\n"
@"    float white=front*lenses*smoothstep(.07,.55,dot(hardware.rgb,float3(.2126,.7152,.0722)));\n"
@"    float rear=step(lampRows.z,paintUV.y)*step(paintUV.y,lampRows.w)*step(.5,paintUV.x);\n"
@"    float red=rear*smoothstep(.06,.30,hardware.r-max(hardware.g,hardware.b));\n"
@"    _surface.emission.rgb += (float3(1.16,1.08,.88)*white+float3(.88,.045,.02)*red)*vehicleNight*hardware.a;\n"
@"}\n";

static NSString *const WearUniformsShader =
@"    texture2d<float> roadGrain;\n"
;

static NSString *const WearShader =
@"    float4 roadProfile = panelData[3];\n"
@"    float sillHeight = panelData[0].w;\n"
@"    constexpr sampler roadSampler(filter::linear,mip_filter::linear,address::repeat);\n"
@"    float age = roadProfile.w;\n"
@"    float r = roadProfile.z;\n"
@"    float2 offsets = abs(panelPoint.z-roadProfile.xy);\n"
@"    float nearest = min(offsets.x,offsets.y);\n"
@"    float sill = panelPoint.y-sillHeight;\n"
@"    float lip = length(float2(nearest,max(0.0,panelPoint.y-r)))-1.13235*r;\n"
@"    float side = smoothstep(0.65,0.82,abs(panelPoint.x));\n"
@"    float arch = side*(1.0-smoothstep(0.0,0.11,abs(lip)));\n"
@"    float low = 1.0-smoothstep(0.0,0.55,sill);\n"
@"    float edge = max(arch,1.0-smoothstep(0.0,0.10,sill));\n"
@"    float2 uv = float2(panelPoint.z + 0.63*panelPoint.x,panelPoint.y);\n"
@"    // Cross the grain at different angles so the mineral streaks\n"
@"    // cannot line up into stripes on long, flat doors.\n"
@"    float2 coarseUV = float2(0.8*uv.x-0.6*uv.y,0.6*uv.x+0.8*uv.y);\n"
@"    float2 fineUV = float2(0.6*uv.x+0.8*uv.y,0.6*uv.y-0.8*uv.x);\n"
@"    float broad = roadGrain.sample(roadSampler,coarseUV*1.35).g;\n"
@"    float fine = roadGrain.sample(roadSampler,fineUV*3.1).g;\n"
@"    float grit = saturate(0.5+3.0*(broad-fine)/max(0.08,broad+fine));\n"
@"    float flakes = roadGrain.sample(roadSampler,uv*float2(6.7,5.3)).g;\n"
@"    float pits = saturate(0.5+2.2*(fine-flakes)/max(0.08,fine+flakes));\n"
@"    float chips = smoothstep(0.56,0.80,0.6*pits+0.4*grit);\n"
@"    printOpacity = 1.0-smoothstep(0.15,1.0,age)*(0.28+0.72*chips);\n"
@"    %@\n"
@"    float spray = side*(1.0-smoothstep(0.0,0.34,abs(lip)));\n"
@"    float dirt = 0.30*age*saturate(0.64*low+0.38*spray+0.24*edge)*(0.18+0.78*grit);\n"
@"    float3 dust = mix(float3(0.075,0.052,0.033),float3(0.37,0.29,0.19),grit);\n"
@"    _surface.diffuse.rgb = mix(_surface.diffuse.rgb,dust,dirt);\n"
@"    float corrosion = edge*0.55*smoothstep(0.48,1.0,age)*smoothstep(0.69,0.92,grit*0.40+edge*0.47+pits*0.18);\n"
@"    float3 oxide = mix(float3(0.052,0.016,0.006),float3(0.34,0.078,0.015),pits);\n"
@"    _surface.diffuse.rgb = mix(_surface.diffuse.rgb,oxide,corrosion);\n"
@"    float polish = (1.0-0.32*age)*(1.0-saturate(dirt+corrosion));\n"
@"    _surface.specular.rgb *= polish;\n"
@"    _surface.reflective.rgb *= polish;\n"
;

static NSString *const PaintArgumentsShader =
@"#pragma arguments\n"
@"    %@\n"
@"#pragma body\n"
@"    float vehicleShade = 1.0;\n"
@"    float3 panelPoint = (scn_node.inverseModelViewTransform * float4(_surface.position,1.0)).xyz;\n"
@"    float printOpacity = 1.0;\n"
@"    %@\n"
;

static const uint32_t LiveryPaint[] = {
    0x22658B,0x8AC6CE,0xBE352B,0xF0B61D,0x0B0D11,0xFFCA12,0xCB602B,0x287562,
    0x9E3D59,0x307FA7,0x8D2728,0x52B9B0,0x254E3E,0x653E76,0x42495B,0xC0C6C5
};
uint32_t HVehicleLiveryPaint(NSInteger livery) { return LiveryPaint[livery]; }

static const uint32_t Molding[] = {0x070709,0x303134,0x545557,0x737475};

static NSInteger AllowedWear(NSInteger wear, NSInteger livery) {
    return livery == 3 || livery == 4 || livery == 5 || livery == 12 ? 0 : wear;
}

HVehicleFinish HVehicleFinishForCar(HCar *car) {
    if (car.cityServiceRole && [car.model.identifier isEqualToString:@"regent"]) return (HVehicleFinish){LiveryPaint[4],6,4,0};
    if (car.bus) return (HVehicleFinish){car.style == 1 ? 0x008C94 : 0xD54D2C,6,-1,0};
    // Stable version-one finish seed: identity and style persist in a story
    // checkpoint; process entropy would repaint the same car on cold launch.
    uint64_t seed = UINT64_C(14695981039346656037) ^ (uint64_t)car.style;
    const unsigned char *bytes = (const unsigned char *)car.identifier.UTF8String;
    for (; *bytes; bytes++) seed = (seed ^ *bytes)*UINT64_C(1099511628211);
    seed = (seed ^ (seed >> 30))*UINT64_C(0xbf58476d1ce4e5b9);
    seed = (seed ^ (seed >> 27))*UINT64_C(0x94d049bb133111eb);
    seed ^= seed >> 31;
    static const uint32_t traffic[] = {
        0x407786,0x733E45,0x898273,0x445C6E,0x667454,0xBF4B39,0xD6CAAC,0x267B78,
        0xD58B32,0x35415B,0x343338,0xA7B4B8,0x22658B,0xBE352B,0xFFCA12,0x254E3E
    };
    NSInteger livery = -1, wear = car.style == 0 ? 1 : 2;
    if (car.style >= 2) {
        static const int conditions[] = {3,2,1,0,1,2,3,0};
        NSInteger slot = (car.style-2)%8;
        wear = conditions[slot];
        if (slot == 1 || slot >= 6) {
            NSDictionary *jobs = @{
                @"regent":@[@5,@4,@13,@15], @"marlin":@[@13,@2,@15], @"sirocco":@[@13,@2,@15],
                @"pico":@[@8,@2,@7], @"coral":@[@8,@2,@7], @"estero":@[@15,@7,@8,@0],
                @"muelle":@[@0,@1,@6,@9,@11], @"bahia":@[@3,@12,@0,@7],
                @"cayo":@[@14,@10,@6], @"sierra":@[@14,@10,@6]
            };
            NSArray *services = jobs[car.model.identifier];
            NSMutableArray<NSNumber *> *choices = [NSMutableArray array];
            for (NSInteger i = 0; i < 16; i++) {
                if ((!services || [services containsObject:@(i)]) && AllowedWear(wear,i) == wear) [choices addObject:@(i)];
            }
            livery = choices[(seed>>16)%choices.count].integerValue;
        }
    }
    return (HVehicleFinish){livery < 0 ? traffic[seed%16] : LiveryPaint[livery], (NSInteger)((seed/16)%10),livery,wear};
}

CGColorRef HVehicleCreatePaintColor(uint32_t rgb) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGFloat components[] = {((rgb>>16)&255)/255.,((rgb>>8)&255)/255.,(rgb&255)/255.,1};
    CGColorRef color = CGColorCreate(space,components);
    CGColorSpaceRelease(space);
    return color;
}
static id Paint(uint32_t rgb) { return CFBridgingRelease(HVehicleCreatePaintColor(rgb)); }
static id Gray(CGFloat gray) { return CFBridgingRelease(CGColorCreateGenericGray(gray,1)); }
static SCNVector3 S(simd_float3 v) { return SCNVector3Make(v.x,v.y,v.z); }
static simd_float3 V(SCNVector3 v) { return (simd_float3){v.x,v.y,v.z}; }
static simd_float3 Vector(NSArray<NSNumber *> *a, NSUInteger i) {
    return (simd_float3){a[i].floatValue,a[i+1].floatValue,a[i+2].floatValue};
}
static id Image(NSURL *url, size_t width, size_t height) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
    if (!source) return nil;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source,0,NULL);
    CFRelease(source);
    if (!image) return nil;
    id result = CFBridgingRelease(image);
    return CGImageGetWidth(image)==width && CGImageGetHeight(image)==height ? result : nil;
}
static id Crop(id image, CGRect rect) {
    return CFBridgingRelease(CGImageCreateWithImageInRect((__bridge CGImageRef)image,rect));
}
static SCNMaterialProperty *Map(id image) {
    SCNMaterialProperty *map = [SCNMaterialProperty materialPropertyWithContents:image];
    map.mipFilter = SCNFilterModeLinear;
    return map;
}
// A small factory-style upholstery catalog. These are multipliers on the
// existing stitched CC0 leather photograph, not flat seat colors or new
// textures. The same material instance serves near/far and moving doors.
// Keep the original trim for the stock sedan, buses and unknown models.
static uint32_t CabinTint(NSString *model) {
    NSDictionary<NSString *,NSNumber *> *tones=@{
        @"regent":@0xF2E0CD,                 // warm executive tan
        @"marlin":@0x9CC2DF,@"sirocco":@0x9CC2DF, // charcoal touring trim
        @"pico":@0xB6CFDC,@"coral":@0xB6CFDC,   // neutral compact trim
        @"estero":@0xD7E9ED,                 // warm family trim
        @"muelle":@0x9DB6D1,@"bahia":@0x9DB6D1,  // durable grey utility trim
        @"cayo":@0x9BD1BD,@"sierra":@0x9BD1BD    // muted olive trail trim
    };
    return tones[model] ? tones[model].unsignedIntValue : 0xFFFFFF;
}
static SCNMaterial *BaseMaterial(void) {
    SCNMaterial *m = [SCNMaterial material];
    m.lightingModelName = SCNLightingModelBlinn;
    m.locksAmbientWithDiffuse = NO;
    m.ambient.contents = Gray(1);
    m.shaderModifiers = @{SCNShaderModifierEntryPointSurface:AmbientShader};
    return m;
}
typedef HVehicleMetalSurface HSurface;
enum {
    Body=HVehicleMetalBody, Ivory=HVehicleMetalIvory, Window=HVehicleMetalWindow,
    Rubber=HVehicleMetalRubber, MoldingSurface=HVehicleMetalMolding, Chrome=HVehicleMetalChrome,
    Interior=HVehicleMetalInterior, Engine=HVehicleMetalEngine, Underbody=HVehicleMetalUnderbody,
    Fascia=HVehicleMetalFascia, Tail=HVehicleMetalTail, Spare=HVehicleMetalSpare, Amber=HVehicleMetalAmber
};

@interface HVehicleMetalPart ()
@property(nonatomic, readwrite) HVehicleMetalSurface surface;
@property(nonatomic, readwrite) NSData *vertices, *indices;
@property(nonatomic) NSData *metalSections;
@property(nonatomic, readwrite) NSUInteger cabinStart;
@end
@implementation HVehicleMetalPart
@end

_Static_assert(sizeof(HVMetalVertex)==24,"Vehicle vertex stride");

static int8_t MetalNormal(float component) {
    return (int8_t)lrintf(fmaxf(-1,fminf(1,component))*127);
}
static HVMetalVertex MetalVertex(SCNVector3 p, SCNVector3 n, CGPoint uv, float visibility) {
    uint8_t ao = (uint8_t)lrintf(visibility*255);
    return (HVMetalVertex){{p.x,p.y,p.z},{MetalNormal(n.x),MetalNormal(n.y),MetalNormal(n.z),0},
        {uv.x,uv.y},{ao,ao,ao,255}};
}
static NSArray<NSString *> *SurfaceNames(void) {
    static NSArray<NSString *> *names;
    static dispatch_once_t once;
    dispatch_once(&once,^{names = @[@"body",@"ivory",@"window",@"rubber",@"molding",@"chrome",@"interior",
        @"engine",@"underbody",@"fascia",@"tail",@"spare",@"amber"];});
    return names;
}
static const float VehicleSpecular[] = {.26,.26,.59,.11,.012,.53,.08,.11,.11,.32,.32,.11,.11,.10,0,.65,.65};
static const float VehicleGloss[] = {.60,.60,.89,.37,.25,.82,.23,.37,.37,.67,.67,.37,.37,.35,0,.65,.65};

static BOOL VehicleTwoSided(HSurface surface) {
    return surface == Body || surface == Ivory || surface == Window || surface == Rubber || surface == Underbody;
}

static uint32_t VehicleSurfaceColor(HSurface surface) {
    switch (surface) {
        case Amber: return 0xFFAB32;
        case Ivory: return 0xE8E3D4;
        case Body: return 0x407786;
        case Rubber: return 0x31373B;
        case MoldingSurface: return Molding[0];
        case Chrome: return 0xA4ADB2;
        case HVehicleMetalBeaconBase: return 0x24262A;
        case HVehicleMetalBeaconCap: return 0xD50916;
        default: return 0xFFFFFF;
    }
}

static SCNMaterial *SurfaceMaterial(HSurface surface, NSDictionary *textures, NSArray *environment, id tint, BOOL smoked) {
    SCNMaterial *m = BaseMaterial();
    NSMutableDictionary *shaders = [m.shaderModifiers mutableCopy];
    NSString *sky = VehicleAmbientShader;
    shaders[SCNShaderModifierEntryPointGeometry] = VehicleVisibilityGeometry;
    BOOL painted = surface == Body || surface == Ivory;
    BOOL trim = textures[@"rubber"] != nil;
    m.doubleSided = VehicleTwoSided(surface);
    if (painted || surface == Fascia || surface == Tail) sky = [sky stringByAppendingString:ExposureShader];
    SCNMaterialProperty *diffuse = m.diffuse;
    switch (surface) {
        case Amber: diffuse.contents = Paint(VehicleSurfaceColor(surface)); m.emission.contents = Paint(0xFF951B); break;
        case Ivory: case Body: case MoldingSurface: case Chrome:
            diffuse.contents = Paint(VehicleSurfaceColor(surface)); break;
        case Window: diffuse.contents = tint; break;
        case Rubber:
            diffuse.contents = textures[@"rubber"] ?: Paint(VehicleSurfaceColor(surface));
            if (trim) diffuse.mipFilter = SCNFilterModeLinear;
            break;
        default:
            diffuse.contents = textures[SurfaceNames()[surface]];
            diffuse.mipFilter = diffuse.minificationFilter = diffuse.magnificationFilter = SCNFilterModeLinear;
            diffuse.maxAnisotropy = 4;
            break;
    }
    m.specular.contents = Gray(VehicleSpecular[surface]);
    m.shininess = VehicleGloss[surface];
    if (surface == Window) {
        m.blendMode = SCNBlendModeAlpha;
        m.transparencyMode = SCNTransparencyModeAOne;
        m.transparency = smoked ? .43 : (trim ? .32 : .19);
        m.writesToDepthBuffer = NO;
        m.readsFromDepthBuffer = YES;
    }
    if (painted || surface == Window || surface == Chrome) {
        m.reflective.contents = environment;
        m.reflective.mipFilter = SCNFilterModeLinear;
        if (surface == Window) {
            m.reflective.intensity = smoked ? .24 : .075;
            m.fresnelExponent = 2.8;
        } else if (surface == Chrome) {
            shaders[SCNShaderModifierEntryPointFragment] = ChromeShader;
        } else {
            sky = [sky stringByAppendingString:ReflectionClearanceShader];
            shaders[SCNShaderModifierEntryPointFragment] = CoatShader;
        }
    }
    if (surface==Fascia || surface==Tail) {
        NSString *mask=surface==Fascia ?
          @"float u=_surface.diffuseTexcoord.x*248.; float lens=max(step(97.,u)*step(u,141.),step(143.,u)*step(u,193.)); _surface.emission.rgb+=float3(1.16,1.08,.88)*lens*smoothstep(.07,.55,dot(_surface.diffuse.rgb,float3(.2126,.7152,.0722)))*vehicleNight;" :
          @"_surface.emission.rgb+=float3(.88,.045,.02)*smoothstep(.06,.30,_surface.diffuse.r-max(_surface.diffuse.g,_surface.diffuse.b))*vehicleNight;";
        sky=LCShaderExtension(sky,@"#pragma arguments",@"float vehicleNight;",mask);
        [m setValue:@0.f forKey:@"vehicleNight"];
    }
    shaders[SCNShaderModifierEntryPointSurface] = sky;
    m.shaderModifiers = shaders;
    return m;
}

static void Triangle(NSMutableData *indices, uint16_t a, uint16_t b, uint16_t c) {
    uint16_t t[] = {a,b,c};
    [indices appendBytes:t length:sizeof(t)];
}

typedef struct {
    NSUInteger count;
    SCNVector3 vertices[256], normals[256];
    CGPoint uv[256];
} HWheelVertices;

static uint16_t WheelVertex(HWheelVertices *vertices, simd_float3 p, simd_float3 n, CGPoint uv) {
    uint16_t i = vertices->count++;
    vertices->vertices[i] = S(p);
    vertices->normals[i] = S(n);
    vertices->uv[i] = CGPointMake(uv.x/128,uv.y/128);
    return i;
}
static void WheelRing(HWheelVertices *v, uint16_t *ring, simd_float3 *directions, int count,
                      float radius, float x, float scale, float axial, BOOL inward, float uvRadius) {
    for (int i = 0; i < count; i++) {
        simd_float3 radial = directions[i];
        simd_float3 normal = (simd_float3){axial,0,0}+radial*(inward ? -1 : 1)*sqrtf(1-axial*axial);
        CGPoint uv = CGPointMake(64+radial.z*uvRadius*62,64-radial.y*uvRadius*62);
        ring[i] = WheelVertex(v,MeshWheelRingPoint(x,radius*scale,radial),normal,uv);
    }
}
static void BuildWheel(float radius, float width, int count, BOOL detail,
                       HWheelVertices *output, NSMutableData *indices) {
    HWheelVertices vertices = {0};
    simd_float3 directions[24];
    float h = width/2, shoulder = detail ? h*.74f : h;
    for (int i = 0; i < count; i++) {
        float a = 2*M_PI*(i+.5f)/count;
        simd_float3 direction = MeshWheelRingDirection(a);
        directions[i] = (simd_float3){0,-direction.y,-direction.z};
    }
    for (int i = 0; i < count; i++) {
        uint16_t corners[4];
        for (int j = 0; j < 4; j++) {
            BOOL outside = j >= 2;
            simd_float3 radial = directions[(i+j%2)%count];
            float axial = outside ? .30f : -.23f;
            corners[j] = WheelVertex(&vertices,MeshWheelRingPoint(outside ? shoulder : -h,radius,radial),
                                     (simd_float3){axial,0,0}+radial*sqrtf(1-axial*axial),
                                     CGPointMake(outside ? 17 : 2,j%2 ? 18 : 2));
        }
        Triangle(indices,corners[0],corners[1],corners[2]);
        Triangle(indices,corners[1],corners[3],corners[2]);
    }
    float cover = .62f, recess = h*.68f;
    if (detail) {
        float bead = .73f;
        simd_float2 slope = simd_normalize((simd_float2){(bead-cover)*radius,h-recess});
        simd_float2 roll = simd_normalize(slope+(simd_float2){1,0});
        uint16_t rings[4][24];
        WheelRing(&vertices,rings[0],directions,count,radius,shoulder,1,.3,NO,1);
        WheelRing(&vertices,rings[1],directions,count,radius,h,.90,.91,NO,.90);
        WheelRing(&vertices,rings[2],directions,count,radius,h,bead,roll.x,YES,bead);
        WheelRing(&vertices,rings[3],directions,count,radius,recess,cover,slope.x,YES,.67);
        for (int r = 1; r < 4; r++) {
            const uint16_t *low = rings[r-1], *high = rings[r];
            MeshRingStrip(count, ^(NSUInteger i, NSUInteger j) {
                Triangle(indices,low[i],low[j],high[i]);
                Triangle(indices,low[j],high[j],high[i]);
            });
        }
    }
    for (int side = -1; side <= 1; side += 2) {
        BOOL dish = detail && side > 0;
        float x = dish ? recess : h*side, size = dish ? cover : 1;
        uint16_t center = WheelVertex(&vertices,(simd_float3){x,0,0},(simd_float3){side,0,0},CGPointMake(64,64));
        uint16_t rim[24];
        WheelRing(&vertices,rim,directions,count,radius,x,size,side,NO,size);
        for (int i = 0; i < count; i++) {
            int j = (i+1)%count;
            Triangle(indices,center,rim[side > 0 ? i : j],rim[side > 0 ? j : i]);
        }
    }
    *output = vertices;
}
static NSArray<SCNGeometry *> *Wheels(float radius, float width, int count, BOOL detail, NSArray *materials, NSHashTable<NSData *> *pool) {
    HWheelVertices vertices;
    NSMutableData *indices = [NSMutableData data];
    BuildWheel(radius,width,count,detail,&vertices,indices);
    NSArray *sources = @[[SCNGeometrySource geometrySourceWithVertices:vertices.vertices count:vertices.count],
                         [SCNGeometrySource geometrySourceWithNormals:vertices.normals count:vertices.count],
                         [SCNGeometrySource geometrySourceWithTextureCoordinates:vertices.uv count:vertices.count]];
    sources = MeshInterleaveFloatSources(sources);
    NSArray *elements = @[MeshPooledTriangleElement16(pool,indices)];
    NSMutableArray *result = [NSMutableArray array];
    for (SCNMaterial *material in materials) {
        SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:elements];
        geometry.firstMaterial = material;
        geometry.name = @"Vehicle:wheel";
        [result addObject:geometry];
    }
    return result;
}

static HVehicleMetalPart *MetalWheel(float radius, float width, int count, BOOL detail) {
    HWheelVertices source;
    NSMutableData *indices = [NSMutableData data];
    BuildWheel(radius,width,count,detail,&source,indices);
    HVehicleMetalPart *part = [HVehicleMetalPart new];
    part.surface = HVehicleMetalWheel;
    NSMutableData *vertices = [NSMutableData dataWithLength:source.count*sizeof(HVMetalVertex)];
    HVMetalVertex *out = vertices.mutableBytes;
    for (NSUInteger i = 0; i < source.count; ++i)
        out[i] = MetalVertex(source.vertices[i],source.normals[i],source.uv[i],1);
    part.vertices = vertices;
    part.indices = indices;
    return part;
}

typedef NS_ENUM(NSInteger, HVehicleArtError) { MalformedMesh = 1, MissingAtlas };
static void ArtError(NSError **error, HVehicleArtError code, NSURL *url) {
    if (error) *error = [NSError errorWithDomain:@"HarborVehicleArt" code:code userInfo:@{
        NSLocalizedDescriptionKey:[NSString stringWithFormat:@"%@: %@",code == MissingAtlas ? @"Invalid vehicle texture" : @"Malformed vehicle mesh",url.path]}];
}

static NSInteger PanelIndex(NSString *name) {
    NSUInteger i = [@[@"hood",@"frontLeft",@"frontRight",@"rearLeft",@"rearRight"] indexOfObject:name ?: @""];
    return i == NSNotFound ? -1 : (NSInteger)i;
}
static id OptionalValue(id value) {
    return value == NSNull.null ? nil : value;
}
static BOOL IsBoolean(id value) {
    return value && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}
static BOOL IsNumber(id value) {
    return [value isKindOfClass:NSNumber.class] && !IsBoolean(value) && isfinite([value doubleValue]);
}
static BOOL IsInteger(id value) {
    return IsNumber(value) && [value doubleValue] == [value integerValue];
}
static BOOL Scalars(id list, NSUInteger count, float low, float high, BOOL strict) {
    if (![list isKindOfClass:NSArray.class] || [list count] != count) return NO;
    for (id value in list) {
        if (!IsNumber(value)) return NO;
        float x = [value floatValue];
        if (!isfinite(x) || (strict ? (x <= low || x >= high) : (x < low || x > high))) return NO;
    }
    return YES;
}
static BOOL LocalFilename(id name) {
    return [name isKindOfClass:NSString.class] && [name length] && [name isEqual:[name lastPathComponent]];
}
static NSInteger Group(NSInteger panel, BOOL cabin) { return 2*(panel+1)+cabin; }
static void AppendRange(NSMutableDictionary *groups, NSData *indices, NSInteger start, NSInteger end, NSInteger split, NSInteger panel) {
    const uint16_t *data = indices.bytes;
    for (int cabin = 0; cabin < 2; cabin++) {
        NSInteger from = cabin ? MAX(start,split) : start, to = cabin ? end : MIN(end,split);
        if (from >= to) continue;
        NSNumber *key = @(Group(panel,cabin));
        NSMutableData *group = groups[key];
        if (!group) groups[key] = group = [NSMutableData data];
        [group appendBytes:data+from length:(to-from)*sizeof(*data)];
    }
}

typedef struct {
    uint32_t first, count;
    int8_t panel;
    uint8_t cabin;
} HVehicleSection;

static void AppendMetalRange(NSMutableData *sections, NSInteger start, NSInteger end, NSInteger split, NSInteger panel) {
    for (NSInteger cabin = 0; cabin < 2; ++cabin) {
        NSInteger first = cabin ? MAX(start,split) : start;
        NSInteger last = cabin ? end : MIN(end,split);
        if (first >= last) continue;
        HVehicleSection section = {(uint32_t)first,(uint32_t)(last-first),(int8_t)panel,(uint8_t)cabin};
        [sections appendBytes:&section length:sizeof(section)];
    }
}

@interface HArtPart : HVehicleMetalPart
@property SCNGeometry *geometry;
@property NSDictionary<NSNumber *,NSData *> *sections;
@property simd_float3 lowBounds, highBounds, centerCrown;
@property NSArray<SCNGeometryElement *> *twoTone;
@end
@implementation HArtPart
@end

@interface HVehicleMounted ()
@property(nonatomic) SCNNode *near, *far;
@property(nonatomic) BOOL nearDeferred;
@property(nonatomic, strong) NSArray<NSArray<SCNGeometry *> *> *surfaces;
@property(nonatomic) SCNNode *transitSigns;
@property(nonatomic,copy) NSString *transitFrontText,*transitSideText;
@property(nonatomic) NSArray<SCNNode *> *wheels;
@property(nonatomic, readwrite) HVehicleFinish finish;
@property uint32_t damage;
@property BOOL lampsPowered;
@property HVehicleDent *dent;
@property NSMutableDictionary<NSNumber *,NSMutableArray<SCNNode *> *> *panels;
@property NSMutableDictionary<NSNumber *,NSNumber *> *opening;
@end
@implementation HVehicleMounted
@end

@interface HVehicleArtLibrary ()
@property NSMutableDictionary<NSString *,HVehicleArt *> *models, *metalModels;
@property NSMutableDictionary<NSArray *,NSArray<HVehicleMetalPart *> *> *metalWheelSets;
@property NSMutableDictionary<NSURL *,NSArray *> *metalDiscSets;
@property NSMutableDictionary<NSURL *,id> *images;
@property NSMutableDictionary<NSURL *,NSArray *> *reflections;
@property NSHashTable<NSData *> *indices16;
@property NSMutableDictionary<NSURL *,NSArray<SCNMaterial *> *> *wheelMaterials;
@property NSMutableDictionary<NSArray *,NSArray<SCNGeometry *> *> *wheelSets;
@property VehicleImpactStamps *stamps;
@property NSArray<SCNMaterialProperty *> *signs;
@property NSArray *signImages;
@property id roadImage;
@property SCNMaterialProperty *road;
@property float currentNight;
- (id)image:(NSURL *)url width:(size_t)width height:(size_t)height;
@end

@interface HVehicleArt ()
- (instancetype)initWithURL:(NSURL *)url directory:(NSURL *)directory library:(HVehicleArtLibrary *)library metal:(BOOL)metal error:(NSError **)error;
- (BOOL)matches:(HCarModel *)model;
- (void)applyNightLighting:(float)amount;
@end

@implementation HVehicleArtLibrary {
    dispatch_group_t _import;
    NSString *_incomingID;
    HVehicleArt *_incoming;
}
- (instancetype)init {
    if ((self = [super init])) {
        _models = [NSMutableDictionary dictionary];
        _metalModels = [NSMutableDictionary dictionary];
        _metalWheelSets = [NSMutableDictionary dictionary];
        _metalDiscSets = [NSMutableDictionary dictionary];
        _images = [NSMutableDictionary dictionary];
        _reflections = [NSMutableDictionary dictionary];
        _indices16 = MeshCreateIndexPool16();
        _wheelMaterials = [NSMutableDictionary dictionary];
        _wheelSets = [NSMutableDictionary dictionary];
    }
    return self;
}
- (void)applyNightLighting:(float)amount {
    if (fabsf(amount-_currentNight)<.001f) return;
    _currentNight=amount;
    for (HVehicleArt *art in _models.allValues) [art applyNightLighting:amount];
}
- (id)image:(NSURL *)url width:(size_t)width height:(size_t)height {
    id image = _images[url];
    if (!image) {
        image = Image(url,width,height);
        if (image) _images[url] = image;
    }
    return image;
}
// SceneKit keys a cube map by the face objects. Re-cropping the same strip
// for each vehicle creates distinct textures even when the pixels match.
- (NSArray *)reflectionFaces:(NSURL *)url {
    NSArray *faces = _reflections[url];
    if (faces) return faces;
    id strip = Image(url,384,64);
    if (!strip) return nil;
    NSMutableArray *parts = [NSMutableArray arrayWithCapacity:6];
    for (int i = 0; i < 6; ++i) {
        id face = Crop(strip,CGRectMake(64*i,0,64,64));
        if (!face) return nil;
        [parts addObject:face];
    }
    faces = [parts copy];
    _reflections[url] = faces;
    return faces;
}
// Dimensions and tessellation determine both immutable wheel meshes. The
// texture directory distinguishes custom packs even if their dimensions match.
// Each mount still owns its four hubs and the transforms that articulate them.
- (NSArray<SCNGeometry *> *)wheelsAt:(NSURL *)shared radius:(float)radius width:(float)width
                        nearSegments:(NSInteger)nearCount farSegments:(NSInteger)farCount error:(NSError **)error {
    NSArray *key = @[shared,@(radius),@(width),@(nearCount),@(farCount)];
    NSArray *cached = _wheelSets[key];
    if (cached) return cached;
    NSArray *materials = _wheelMaterials[shared];
    if (!materials) {
        NSMutableArray *discs = [NSMutableArray arrayWithCapacity:10];
        for (int i = 0; i < 10; i++) {
            NSURL *url = [shared URLByAppendingPathComponent:[NSString stringWithFormat:@"wheels/%d.png",i]];
            id image = [self image:url width:128 height:128];
            if (!image) { ArtError(error,MissingAtlas,url); return nil; }
            SCNMaterial *material = BaseMaterial();
            material.diffuse.contents = image;
            material.diffuse.mipFilter = SCNFilterModeLinear;
            material.diffuse.wrapS = material.diffuse.wrapT = SCNWrapModeClamp;
            material.specular.contents = Gray(.10);
            material.shininess = .35;
            [discs addObject:material];
        }
        _wheelMaterials[shared] = materials = discs.copy;
    }
    NSArray<SCNGeometry *> *near = Wheels(radius,width,(int)nearCount,YES,materials,_indices16);
    NSArray *far = Wheels(radius,width,(int)farCount,NO,materials,_indices16);
    for (NSUInteger i = 0; i < near.count; i++)
        near[i].levelsOfDetail = @[[SCNLevelOfDetail levelOfDetailWithGeometry:far[i] worldSpaceDistance:28]];
    _wheelSets[key] = near;
    return near;
}
- (NSArray *)metalDiscsAt:(NSURL *)shared error:(NSError **)error {
    NSArray *cached = _metalDiscSets[shared];
    if (cached) return cached;
    NSMutableArray *images = [NSMutableArray arrayWithCapacity:10];
    for (int i = 0; i < 10; ++i) {
        NSURL *url = [shared URLByAppendingPathComponent:[NSString stringWithFormat:@"wheels/%d.png",i]];
        id image = [self image:url width:128 height:128];
        if (!image) { ArtError(error,MissingAtlas,url); return nil; }
        [images addObject:image];
    }
    return _metalDiscSets[shared] = [images copy];
}
- (NSArray<HVehicleMetalPart *> *)metalWheelsWithRadius:(float)radius width:(float)width
                                           nearSegments:(NSInteger)near farSegments:(NSInteger)far {
    NSArray *key = @[@(radius),@(width),@(near),@(far)];
    NSArray *cached = _metalWheelSets[key];
    if (cached) return cached;
    return _metalWheelSets[key] = @[MetalWheel(radius,width,(int)near,YES),MetalWheel(radius,width,(int)far,NO)];
}
- (HVehicleArt *)loadDirectory:(NSURL *)directory profile:(HCarModel *)model error:(NSError **)error {
    if (_import) dispatch_group_wait(_import,DISPATCH_TIME_FOREVER);
    return [self loadDirectory:directory profile:model metal:NO error:error];
}
- (HVehicleArt *)loadDirectory:(NSURL *)directory profile:(HCarModel *)model metal:(BOOL)metal error:(NSError **)error {
    NSURL *folder = [model.identifier isEqual:HCarModel.sedan.identifier] ? directory : [directory URLByAppendingPathComponent:@"lineup"];
    NSURL *url = [folder URLByAppendingPathComponent:[model.identifier stringByAppendingPathExtension:@"json"]];
    HVehicleArt *art = [[HVehicleArt alloc] initWithURL:url directory:directory library:self metal:metal error:error];
    if (art && ![art matches:model]) {
        ArtError(error,MalformedMesh,url);
        return nil;
    }
    return art;
}
- (HVehicleArt *)required:(HCarModel *)model {
    return [self required:model metal:NO];
}
- (HVehicleArt *)requiredMetal:(HCarModel *)model {
    return [self required:model metal:YES];
}
- (void)prefetchMetal:(HCarModel *)model {
    // Keep at most one speculative import. Only the presentation thread
    // publishes a model into the resident table, on actual demand.
    if (!_import && !model) return;
    if (_import && dispatch_group_wait(_import,DISPATCH_TIME_NOW)) return;
    if (_incomingID && [_incomingID isEqual:model.identifier]) return;
    _incoming=nil;
    _incomingID=nil;
    _import=nil;
    if (!model || _metalModels[model.identifier]) return;
    NSURL *directory=[HDataDirectory() URLByAppendingPathComponent:@"vehicles"];
    _incomingID=model.identifier;
    _import=dispatch_group_create();
    dispatch_group_async(_import,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool {
            self->_incoming=[self loadDirectory:directory profile:model metal:YES error:NULL];
        }
    });
}
- (HVehicleArt *)required:(HCarModel *)model metal:(BOOL)metal {
    NSMutableDictionary *models = metal ? _metalModels : _models;
    HVehicleArt *art = models[model.identifier];
    if (!art && _import) {
        // Imports share image and wheel pools. A cold demand must finish
        // the one outstanding writer before reading or extending those pools.
        dispatch_group_wait(_import,DISPATCH_TIME_FOREVER);
        if (metal && [_incomingID isEqual:model.identifier] && _incoming) {
            art=models[model.identifier]=_incoming;
            _import=nil;
            _incoming=nil;
            _incomingID=nil;
        }
    }
    if (!art) @autoreleasepool {
        // Parse and cook one model at a time; the library retains its actual
        // geometry and materials, not all prior models' JSON import scratch.
        NSError *error;
        art = [self loadDirectory:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] profile:model metal:metal error:&error];
        if (!art) [NSException raise:NSInternalInconsistencyException format:@"Invalid vehicle %@: %@",model.identifier,error];
        if (!metal) [art applyNightLighting:_currentNight];
        models[model.identifier] = art;
    }
    return art;
}
@end

// MARK: - Shared vehicle silhouette

// A small convex shell follows the cabin and the ends of the vehicle. Sample
// the far body while importing the model, before interleaving its attributes.
// Selecting the outermost points at several elevations also fits long coaches.
enum { ShadowBands=8, ShadowDirections=16, ShadowSamples=ShadowBands*ShadowDirections };
typedef struct {
    simd_float2 directions[ShadowDirections];
    simd_float3 points[ShadowSamples];
    float scores[ShadowSamples];
} HShadowSupport;

static void VehicleSupportInit(HShadowSupport *support) {
    for (unsigned i=0;i<ShadowDirections;i++) {
        float a=i*(2.f*(float)M_PI/ShadowDirections);
        support->directions[i]=(simd_float2){cosf(a),sinf(a)};
    }
    for (unsigned i=0;i<ShadowSamples;i++) support->scores[i]=-INFINITY;
}

static void VehicleSupportAdd(HShadowSupport *support,simd_float3 p) {
    static const float slopes[ShadowBands]={-4,-1,-.25f,0,.25f,.75f,1.5f,5};
    for (unsigned i=0;i<ShadowDirections;i++) {
        float d=simd_dot(p.xz,support->directions[i]);
        for (unsigned j=0;j<ShadowBands;j++) {
            float score=d+p.y*slopes[j];
            unsigned k=i*ShadowBands+j;
            if (score>support->scores[k]) {
                support->scores[k]=score;
                support->points[k]=p;
            }
        }
    }
}

typedef struct { uint16_t a,b,c; } HShadowFace;
typedef struct { uint16_t a,b; } HShadowEdge;
static int ShadowEdgeOrder(const void *x,const void *y) {
    HShadowEdge a=*(const HShadowEdge *)x,b=*(const HShadowEdge *)y;
    int first=(int)MIN(a.a,a.b)-MIN(b.a,b.b);
    return first ?: (int)MAX(a.a,a.b)-MAX(b.a,b.b);
}
static double ShadowSide(const simd_double3 *points,HShadowFace f,simd_double3 p) {
    simd_double3 a=points[f.a];
    return simd_dot(simd_cross(points[f.b]-a,points[f.c]-a),p-a);
}

static BOOL VehicleShadowHull(const HShadowSupport *support,NSData **positions,NSData **triangles) {
    // The source is bounded to +/-12 m. On a 1/4096 m grid the triple
    // products fit the exact integer range of a double, including coplanar
    // panels. This prevents a crack at the rim of a nearly flat roof.
    simd_double3 points[ShadowSamples];
    uint16_t count=0;
    for (unsigned i=0;i<ShadowSamples;i++) {
        if (!isfinite(support->scores[i])) continue;
        simd_float3 q=support->points[i]*4096;
        simd_double3 p={roundf(q.x),roundf(q.y),roundf(q.z)};
        unsigned n=0;
        while (n<count && simd_any(p!=points[n])) n++;
        if (n==count) points[count++]=p;
    }
    if (count<4) return NO;
    // Incremental hull. Start with a tetrahedron, retain non-visible
    // triangles and stitch each exposed horizon edge to the new point.
    uint16_t c=2,d=0;
    while (c<count && !simd_any(simd_cross(points[1]-points[0],points[c]-points[0])!=0)) c++;
    if (c==count) return NO;
    HShadowFace base={0,1,c};
    while (d<count && ShadowSide(points,base,points[d])==0) d++;
    if (d==count) return NO;
    simd_double3 inside=(points[0]+points[1]+points[c]+points[d])*.25;
    enum { Capacity=2*ShadowSamples-4 };
    HShadowFace faces[Capacity]={base,{0,d,1},{1,d,c},{c,d,0}};
    HShadowEdge edges[Capacity*3];
    unsigned used=4;
    for (unsigned i=0;i<used;i++) {
        HShadowFace t=faces[i];
        if (ShadowSide(points,t,inside)>0) faces[i]=(HShadowFace){t.a,t.c,t.b};
    }
    for (uint16_t p=2;p<count;p++) {
        if (p==c || p==d) continue;
        unsigned active=0,edgeCount=0;
        for (unsigned i=0;i<used;i++) {
            HShadowFace t=faces[i];
            if (ShadowSide(points,t,points[p])<=0) {
                faces[active++]=t;
                continue;
            }
            edges[edgeCount++]=(HShadowEdge){t.a,t.b};
            edges[edgeCount++]=(HShadowEdge){t.b,t.c};
            edges[edgeCount++]=(HShadowEdge){t.c,t.a};
        }
        if (!edgeCount) continue;
        qsort(edges,edgeCount,sizeof(*edges),ShadowEdgeOrder);
        for (unsigned j=0;j<edgeCount;) {
            HShadowEdge edge=edges[j++];
            if (j<edgeCount && !ShadowEdgeOrder(&edge,edges+j)) { j++; continue; }
            if (active==Capacity) return NO;
            faces[active++]=(HShadowFace){edge.a,edge.b,p};
        }
        used=active;
    }

    // Some original support points lie inside the final hull.
    uint16_t ids[ShadowSamples]={0},vertices=0;
    simd_float3 compact[ShadowSamples];
    for (unsigned i=0;i<used;i++) {
        HShadowFace f=faces[i];
        uint16_t indices[3]={f.a,f.b,f.c};
        for (unsigned k=0;k<3;k++) {
            uint16_t v=indices[k];
            if (!ids[v]) {
                compact[vertices]=__builtin_convertvector(points[v],simd_float3)/4096;
                ids[v]=++vertices;
            }
            indices[k]=ids[v]-1;
        }
        faces[i]=(HShadowFace){indices[0],indices[1],indices[2]};
    }
    if (used!=2*vertices-4) return NO;
    *positions=[NSData dataWithBytes:compact length:vertices*sizeof(*compact)];
    *triangles=[NSData dataWithBytes:faces length:used*sizeof(*faces)];
    return YES;
}

static HArtPart *BuildPart(NSDictionary *part, HShadowSupport *support, BOOL bus, NSMutableSet *moving, NSSet *hinges,
                           NSDictionary *textures, NSArray *environment, id tint, BOOL smoked,
                           NSMutableDictionary *palette, NSHashTable<NSData *> *pool, BOOL metal) {
    if (![part isKindOfClass:NSDictionary.class]) return nil;
    NSString *name = part[@"material"];
    NSUInteger surface = [SurfaceNames() indexOfObject:name ?: @""];
    if (surface == NSNotFound) return nil;
    NSArray *pos = part[@"positions"], *norms = part[@"normals"];
    NSArray *uvs = OptionalValue(part[@"uvs"]), *ao = OptionalValue(part[@"ambientOcclusion"]);
    NSNumber *trimCount = OptionalValue(part[@"trimIndexCount"]), *cabinStart = OptionalValue(part[@"cabinStart"]);
    if ((trimCount && !IsInteger(trimCount)) || (cabinStart && !IsInteger(cabinStart))) return nil;
    NSArray *indices = part[@"indices"];
    if (![pos isKindOfClass:NSArray.class] || ![indices isKindOfClass:NSArray.class]) return nil;
    NSUInteger count = pos.count/3;
    BOOL textured = (surface >= Interior && surface <= Spare) || (!bus && (surface == Rubber || surface == Body));
    if (!count || count > 65536 || !Scalars(pos,3*count,-12,12,YES) || !Scalars(norms,3*count,-1.01,1.01,NO)
        || (textured ? !Scalars(uvs,2*count,0,1,NO) : uvs != nil)
        || (surface == Body && !ao) || (ao && !Scalars(ao,count,.88,1,NO))
        || !indices.count || indices.count % 3 || indices.count > 196608) return nil;
    NSMutableData *indexData = [NSMutableData dataWithLength:indices.count*sizeof(uint16_t)];
    uint16_t *index = indexData.mutableBytes;
    for (NSUInteger i = 0; i < indices.count; i++) {
        NSNumber *value = indices[i];
        if (!IsInteger(value) || value.integerValue < 0 || value.integerValue >= (NSInteger)count) return nil;
        index[i] = value.unsignedShortValue;
    }

    HArtPart *result = [HArtPart new];
    result.surface = (HVehicleMetalSurface)surface;
    NSArray *ranges = OptionalValue(part[@"panels"]);
    if (ranges) {
        if (![ranges isKindOfClass:NSArray.class]) return nil;
        NSInteger split = cabinStart ? cabinStart.integerValue : (NSInteger)indices.count;
        if (surface == Body && (split <= 0 || split >= (NSInteger)indices.count || split % 3)) return nil;
        split = MAX(0,MIN(split,(NSInteger)indices.count));
        if (surface == Body) result.cabinStart = split;
        if (!metal && surface == Body) {
            result.twoTone = @[MeshPooledTriangleElement16(pool,[indexData subdataWithRange:NSMakeRange(0,split*sizeof(*index))]),
                               MeshPooledTriangleElement16(pool,[indexData subdataWithRange:NSMakeRange(split*sizeof(*index),(indices.count-split)*sizeof(*index))])];
        }
        NSMutableDictionary *groups = metal ? nil : [NSMutableDictionary dictionary];
        NSMutableData *sections = metal ? [NSMutableData data] : nil;
        NSInteger cursor = 0;
        for (NSDictionary *range in ranges) {
            if (![range isKindOfClass:NSDictionary.class] || !IsInteger(range[@"start"]) || !IsInteger(range[@"end"])) return nil;
            NSInteger panel = PanelIndex(range[@"name"]);
            NSInteger start = [range[@"start"] integerValue], end = [range[@"end"] integerValue];
            if (panel < 0 || ![hinges containsObject:@(panel)] || start < cursor || end <= start || end > (NSInteger)indices.count || start%3 || end%3) return nil;
            [moving addObject:@(panel)];
            if (metal) {
                AppendMetalRange(sections,cursor,start,split,-1);
                AppendMetalRange(sections,start,end,split,panel);
            } else {
                AppendRange(groups,indexData,cursor,start,split,-1);
                AppendRange(groups,indexData,start,end,split,panel);
            }
            cursor = end;
        }
        if (metal) {
            AppendMetalRange(sections,cursor,indices.count,split,-1);
            result.metalSections = sections;
        } else {
            AppendRange(groups,indexData,cursor,indices.count,split,-1);
            result.sections = groups;
        }
    }

    NSMutableData *vertices = [NSMutableData dataWithLength:count*sizeof(SCNVector3)];
    NSMutableData *normals = [NSMutableData dataWithLength:vertices.length];
    SCNVector3 *p = vertices.mutableBytes, *n = normals.mutableBytes;
    simd_float3 low = {INFINITY,INFINITY,INFINITY}, high = -low;
    simd_float3 crown = {0,-INFINITY,0};
    BOOL caster=support && (surface==Body || surface==Ivory || surface==Window || surface==Fascia || surface==Tail);
    for (NSUInteger i = 0; i < count; i++) {
        simd_float3 point = Vector(pos,3*i);
        if (caster) VehicleSupportAdd(support,point);
        p[i] = S(point);
        n[i] = S(Vector(norms,3*i));
        low = simd_min(low,point);
        high = simd_max(high,point);
        if (point.x == 0 && point.y > crown.y) crown = point;
    }
    result.lowBounds = low;
    result.highBounds = high;
    result.centerCrown = crown;
    NSMutableData *coordinates = nil;
    if (surface == Window || uvs || (bus && surface == Body)) {
        coordinates = [NSMutableData dataWithLength:count*sizeof(CGPoint)];
        CGPoint *uv = coordinates.mutableBytes;
        if (surface == Window) {
            for (int rear = 0; rear < 2; rear++) {
                simd_float3 min = {INFINITY,INFINITY,INFINITY}, max = -min;
                for (NSUInteger i = 0; i < count; i++) {
                    if (fabs(n[i].x) >= .6 || (n[i].z > 0) != rear) continue;
                    min = simd_min(min,V(p[i]));
                    max = simd_max(max,V(p[i]));
                }
                simd_float3 size = simd_max(max-min,(simd_float3){.001,.001,.001});
                for (NSUInteger i = 0; i < count; i++) {
                    if (fabs(n[i].x) >= .6 || (n[i].z > 0) != rear) continue;
                    simd_float3 t = (V(p[i])-min)/size;
                    uv[i] = CGPointMake(t.x,(1-t.y+rear)*.5);
                }
            }
        } else {
            simd_float3 size = simd_max(high-low,(simd_float3){.001,.001,.001});
            for (NSUInteger i = 0; i < count; i++) {
                if (uvs) {
                    uv[i] = CGPointMake([uvs[2*i] doubleValue],[uvs[2*i+1] doubleValue]);
                } else {
                    simd_float3 t = (V(p[i])-low)/size;
                    CGFloat v = 2+92*(1-t.y);
                    uv[i] = fabs(n[i].z) > .7
                        ? CGPointMake((n[i].z > 0 ? 130+124*t.x : 2+124*(1-t.x))/256,(160+v)/256)
                        : CGPointMake((2+252*t.z)/256,v/256);
                }
            }
        }
    }
    const CGPoint *uv = coordinates.bytes;
    if (metal) {
        NSMutableData *packed = [NSMutableData dataWithLength:count*sizeof(HVMetalVertex)];
        HVMetalVertex *out = packed.mutableBytes;
        for (NSUInteger i = 0; i < count; ++i)
            out[i] = MetalVertex(p[i],n[i],uv ? uv[i] : CGPointZero,ao ? [ao[i] floatValue] : 1.f);
        result.vertices = packed;
        result.indices = indexData;
        return result;
    }
    NSMutableArray *sources = [NSMutableArray arrayWithArray:@[[SCNGeometrySource geometrySourceWithVertices:p count:count],
                                                               [SCNGeometrySource geometrySourceWithNormals:n count:count]]];
    if (uv) [sources addObject:[SCNGeometrySource geometrySourceWithTextureCoordinates:uv count:count]];
    // Every imported surface has a defined visibility varying, including
    // unoccluded windows/trim. Wheel geometry uses the separate BaseMaterial.
    {
        NSMutableData *data = [NSMutableData dataWithLength:count*sizeof(simd_float4)];
        simd_float4 *color = data.mutableBytes;
        for (NSUInteger i = 0; i < count; i++) {
            float value = ao ? [ao[i] floatValue] : 1.0f;
            color[i] = (simd_float4){value,value,value,1};
        }
        [sources addObject:[SCNGeometrySource geometrySourceWithData:data semantic:SCNGeometrySourceSemanticColor
            vectorCount:count floatComponents:YES componentsPerVector:4 bytesPerComponent:4 dataOffset:0 dataStride:sizeof(*color)]];
    }
    result.geometry = [SCNGeometry geometryWithSources:MeshInterleaveFloatSources(sources) elements:@[MeshPooledTriangleElement16(pool,indexData)]];
    SCNMaterial *material = palette[name];
    if (!material) palette[name] = material = SurfaceMaterial(surface,textures,environment,tint,smoked);
    result.geometry.firstMaterial = material;
    result.geometry.name = [@"Vehicle:" stringByAppendingString:name];
    return result;
}

static id RoadGrain(NSURL *directory) {
    if (HReviewSkip(HReviewTextures)) return HReviewWhitePixel();
    NSString *name = @"concrete_wall_006.jpg";
    NSURL *data = directory.URLByDeletingLastPathComponent;
    // A vehicle pack may override the shared material.
    NSArray *candidates = @[[data URLByAppendingPathComponent:name],
                            [data URLByAppendingPathComponent:[@"textures" stringByAppendingPathComponent:name]],
                            LCBuildingTextureFile(name)];
    for (NSURL *url in candidates) {
        if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) continue;
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
        if (!source) continue;
        NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                                   (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@256};
        CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
        CFRelease(source);
        if (image) return CFBridgingRelease(image);
    }
    return nil;
}

static HVehicleMetalPart *MetalTransitPart(NSDictionary *face);
static NSArray<HVehicleMetalPart *> *MetalBeaconParts(void);

@implementation HVehicleArt {
    NSInteger _wheelSegmentsNear, _wheelSegmentsFar;
    NSArray<HArtPart *> *_body, *_distant;
    NSArray<NSDictionary *> *_transitFaces;
    NSArray<SCNGeometry *> *_wheelStyles;
    NSDictionary<NSNumber *,NSDictionary *> *_hinges;
    NSDictionary *_occupant;
    VehicleImpactStamps *_impact;
    NSArray<SCNMaterialProperty *> *_signs;
    SCNMaterialProperty *_shade, *_detail, *_road;
    id _glassTint;
    float _sill;
    simd_float3 _roof, _side, _centers[4];
    BOOL _hasSide;
    simd_float2 _axles;
    NSMapTable<NSString *,NSArray<NSArray<SCNGeometry *> *> *> *_finishes;
    // Worn molding is independent of paint/livery and electrical state.
    // Bounded by three wear levels and this model's actual factory parts:
    // keep the same immutable geometry/material owners across finish eviction.
    NSMapTable<SCNGeometry *,SCNGeometry *> *_wornTrimGeometry[3];
    NSMapTable<SCNMaterial *,SCNMaterial *> *_wornTrimMaterial[3];
    SCNNode *_beacon;
    simd_float4 _lampRows,_frontBeams;
    float _night;
    NSHashTable<SCNMaterial *> *_lampMaterials; // powered copies, including actual opened/damaged panels
    NSHashTable<SCNMaterial *> *_darkLampMaterials;
    // The cheap SCNGeometry wrappers share underlying sources and elements;
    // only lamp-bearing materials differ. Weak variants follow live mounts.
    NSMapTable<SCNGeometry *,SCNGeometry *> *_lampOnVariants,*_lampOffVariants;
    NSMapTable<SCNMaterial *,SCNMaterial *> *_oppositeLampMaterials;
    NSData *_shadowPositions, *_shadowFaces;
    id _metalTextures[HVehicleMetalAmber+1];
    uint8_t _metalTransitSides;
    uint32_t _cabinTint, _glassColor;
    BOOL _smoked;

}

- (instancetype)initWithModelURL:(NSURL *)model materials:(NSURL *)materials error:(NSError **)error {
    return [self initWithURL:model directory:materials library:[HVehicleArtLibrary new] metal:NO error:error];
}
- (instancetype)initWithURL:(NSURL *)url directory:(NSURL *)directory library:(HVehicleArtLibrary *)library metal:(BOOL)metal error:(NSError **)error {
    if (!(self = [super init])) return nil;
    if (!metal) {
        _lampMaterials=[NSHashTable weakObjectsHashTable];
        _darkLampMaterials=[NSHashTable weakObjectsHashTable];
        _lampOnVariants=[NSMapTable weakToWeakObjectsMapTable];
        _lampOffVariants=[NSMapTable weakToWeakObjectsMapTable];
    }
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    if (!data) return nil;
    NSDictionary *mesh = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (!mesh) return nil;
    if (![mesh isKindOfClass:NSDictionary.class] || !IsInteger(mesh[@"version"]) || [mesh[@"version"] integerValue] != 4
        || !IsBoolean(mesh[@"solidPanelFinish"])
        || ![mesh[@"solidPanelFinish"] boolValue] || !LocalFilename(mesh[@"atlas"])
        || !LocalFilename(mesh[@"reflectionMap"]) || ![mesh[@"wheelSegments"] isKindOfClass:NSDictionary.class]
        || ![mesh[@"hinges"] isKindOfClass:NSArray.class]) {
        ArtError(error,MalformedMesh,url);
        return nil;
    }
    if([mesh[@"occupant"] isKindOfClass:NSDictionary.class])_occupant=mesh[@"occupant"];
    NSDictionary *segments = mesh[@"wheelSegments"];
    if (!IsInteger(segments[@"near"]) || !IsInteger(segments[@"far"])
        || !IsNumber(mesh[@"wheelRadius"]) || !IsNumber(mesh[@"wheelWidth"])
        || (OptionalValue(mesh[@"smokedGlass"]) && !IsBoolean(mesh[@"smokedGlass"]))) {
        ArtError(error,MalformedMesh,url);
        return nil;
    }
    _wheelSegmentsNear = [segments[@"near"] integerValue];
    _wheelSegmentsFar = [segments[@"far"] integerValue];
    _radius = [mesh[@"wheelRadius"] floatValue];
    _wheelWidth = [mesh[@"wheelWidth"] floatValue];
    NSArray *centers = mesh[@"wheelCenters"], *hinges = mesh[@"hinges"];
    if (_wheelSegmentsNear < 10 || _wheelSegmentsNear > 24 || _wheelSegmentsFar < 8
        || _wheelSegmentsFar > _wheelSegmentsNear || _wheelSegmentsNear%2 || _wheelSegmentsFar%2
        || !(_radius >= .18f && _radius <= .6f && _wheelWidth >= .1f && _wheelWidth <= .44f)
        || ![centers isKindOfClass:NSArray.class] || centers.count != 4) {
        ArtError(error,MalformedMesh,url);
        return nil;
    }

    _axles = (simd_float2){INFINITY,-INFINITY};
    NSUInteger front = 0;
    for (NSUInteger i = 0; i < 4; i++) {
        if (!Scalars(centers[i],3,-4,4,YES)) {
            ArtError(error,MalformedMesh,url);
            return nil;
        }
        simd_float3 center = Vector(centers[i],0);
        _centers[i] = center;
        front += center.z < 0;
        _axles.x = fminf(_axles.x,center.z);
        _axles.y = fmaxf(_axles.y,center.z);
    }
    _wheelbase = _axles.y-_axles.x;
    NSMutableDictionary *hingeMap = [NSMutableDictionary dictionary];
    BOOL bus = hinges.count == 1;
    id transitFaces=mesh[@"transitSigns"];
    if(transitFaces){
        if(!bus||![transitFaces isKindOfClass:NSArray.class]||[transitFaces count]!=4){ArtError(error,MalformedMesh,url);return nil;}
        NSMutableSet *roles=[NSMutableSet set];
        NSDictionary *normals=@{@"front":@[@0,@0,@-1],@"rear":@[@0,@0,@1],@"left":@[@-1,@0,@0],@"right":@[@1,@0,@0]};
        for(id face in transitFaces){
            if(![face isKindOfClass:NSDictionary.class]||![face[@"face"] isKindOfClass:NSString.class]||[roles containsObject:face[@"face"]]||
               ![face[@"normal"] isEqual:normals[face[@"face"]]]||!Scalars(face[@"center"],3,-5,5,YES)||!Scalars(face[@"size"],2,.08,4,YES)){
                ArtError(error,MalformedMesh,url);return nil;}
            [roles addObject:face[@"face"]];
        }
        _transitFaces=[transitFaces copy];
    }

    for (NSDictionary *hinge in hinges) {
        if (![hinge isKindOfClass:NSDictionary.class]) {
            ArtError(error,MalformedMesh,url);
            return nil;
        }
        NSInteger panel = PanelIndex(hinge[@"name"]);
        if (panel < 0 || hingeMap[@(panel)] || !Scalars(hinge[@"pivot"],3,-4.5,4.5,YES)
            || !Scalars(hinge[@"axis"],3,-1.001,1.001,YES)
            || !IsNumber(hinge[@"radians"]) || !(fabs([hinge[@"radians"] doubleValue]) < M_PI)
            || simd_length(Vector(hinge[@"pivot"],0)) >= (bus ? 4.5 : 3)
            || fabsf(simd_length(Vector(hinge[@"axis"],0))-1) >= .001f) {
            ArtError(error,MalformedMesh,url);
            return nil;
        }
        hingeMap[@(panel)] = hinge;
    }
    NSMutableSet *doors = [NSMutableSet setWithArray:hingeMap.allKeys];
    [doors removeObject:@(HVehiclePanelHood)];
    BOOL validDoors = bus ? [doors isEqualToSet:[NSSet setWithObject:@2]] :
        ([doors isEqualToSet:[NSSet setWithArray:@[@1,@2]]] || [doors isEqualToSet:[NSSet setWithArray:@[@1,@2,@3,@4]]]);
    NSDictionary *finish = OptionalValue(mesh[@"finish"]);
    if (!validDoors || front != 2 || bus == (finish != nil)) {
        ArtError(error,MalformedMesh,url);
        return nil;
    }
    _hinges = hingeMap;
    if (OptionalValue(mesh[@"sideGraphic"])) {
        if (!Scalars(mesh[@"sideGraphic"],3,-3,3,NO)) {
            ArtError(error,MalformedMesh,url);
            return nil;
        }
        _side = Vector(mesh[@"sideGraphic"],0);
        _hasSide = YES;
        if (fabsf(_side.x) >= 3 || _side.y < 0 || _side.y > 2 || _side.z < .25) {
            ArtError(error,MalformedMesh,url);
            return nil;
        }
    }

    NSURL *atlasURL = [directory URLByAppendingPathComponent:mesh[@"atlas"]];
    NSURL *probeURL = [directory URLByAppendingPathComponent:mesh[@"reflectionMap"]];
    id atlas = [library image:atlasURL width:256 height:128];
    NSArray *environment = [library reflectionFaces:probeURL];
    if (!atlas || !environment) {
        ArtError(error,MissingAtlas,atlas ? probeURL : atlasURL);
        return nil;
    }
    if (finish) {
        if (![finish isKindOfClass:NSDictionary.class] || !LocalFilename(finish[@"shade"]) || !LocalFilename(finish[@"detail"])
            || !IsNumber(finish[@"floor"]) || !([finish[@"floor"] floatValue] >= .1f && [finish[@"floor"] floatValue] <= .6f)) {
            ArtError(error,MalformedMesh,url);
            return nil;
        }
        NSURL *folder = url.URLByDeletingLastPathComponent;
        id shade = [library image:[folder URLByAppendingPathComponent:finish[@"shade"]] width:256 height:256];
        id detail = [library image:[folder URLByAppendingPathComponent:finish[@"detail"]] width:256 height:256];
        if (!shade || !detail) {
            ArtError(error,MissingAtlas,url);
            return nil;
        }
        if (metal) { _metalShade = shade; _metalDetail = detail; }
        else { _shade = Map(shade); _detail = Map(detail); }
        _sill = [finish[@"floor"] floatValue];
        NSArray *rows=finish[@"lampRows"],*beams=finish[@"frontBeams"],*anchor=finish[@"headLamp"];
        if (rows || beams || anchor) {
            if (!Scalars(rows,4,.625f,1,YES) || !Scalars(beams,4,0,1,YES) || !Scalars(anchor,3,-4.5f,4.5f,YES)) {
                ArtError(error,MalformedMesh,url);return nil;
            }
            _lampRows=(simd_float4){[rows[0] floatValue],[rows[1] floatValue],[rows[2] floatValue],[rows[3] floatValue]};
            _frontBeams=(simd_float4){[beams[0] floatValue],[beams[1] floatValue],[beams[2] floatValue],[beams[3] floatValue]};
            _headLamp=Vector(anchor,0);
            if (!(_lampRows.x<_lampRows.y && _lampRows.z<_lampRows.w && _frontBeams.x<_frontBeams.y && _frontBeams.z<_frontBeams.w &&
                  _headLamp.x>0 && _headLamp.y>0 && _headLamp.z<0)) { ArtError(error,MalformedMesh,url);return nil; }
        }
    } else {
        CGContextRef blank = VehicleDamageCanvas(1,1);
        id image = CFBridgingRelease(CGBitmapContextCreateImage(blank));
        if (metal) _metalDetail = image;
        else _detail = Map(image);
        CGContextRelease(blank);
    }

    NSURL *shared = [directory URLByAppendingPathComponent:@"shared"];
    id (^sharedMap)(NSString *,size_t,size_t) = ^id(NSString *file, size_t width, size_t height) {
        return [library image:[shared URLByAppendingPathComponent:file] width:width height:height];
    };
    if (!library.stamps) {
        id mask = sharedMap(@"impact.png",256,128);
        if (!mask) { ArtError(error,MissingAtlas,shared); return nil; }
        library.stamps = [[VehicleImpactStamps alloc] initWithMask:(__bridge CGImageRef)mask];
    }
    _impact = library.stamps;
    if (!library.signImages) {
        id first = sharedMap(@"Logos-0.png",512,512), second = sharedMap(@"Logos-1.png",512,512);
        if (!first || !second) { ArtError(error,MissingAtlas,shared); return nil; }
        NSArray *pages = @[first,second];
        NSMutableArray *signs = [NSMutableArray arrayWithCapacity:16];
        for (int i = 0; i < 16; i++) {
            // Each page owns four rows in the original stable livery index.
            // Keep the 256x128 crop and its alpha-safe mip behaviour.
            id sign = Crop(pages[i/8],CGRectMake(i%2*256,(i%8)/2*128,256,128));
            if (!sign) { ArtError(error,MissingAtlas,shared); return nil; }
            [signs addObject:sign];
        }
        library.signImages = signs.copy;
    }
    if (!library.roadImage) library.roadImage = RoadGrain(directory);
    if (metal) {
        _metalSigns = library.signImages;
        _metalRoad = library.roadImage;
        _metalReflectionFaces = environment;
    } else {
        if (!library.signs) {
            NSMutableArray *maps = [NSMutableArray arrayWithCapacity:library.signImages.count];
            for (id image in library.signImages) [maps addObject:Map(image)];
            library.signs = maps.copy;
        }
        _signs = library.signs;
        if (!library.road && library.roadImage) {
            CGImageRef image = (__bridge CGImageRef)library.roadImage;
            SCNMaterialProperty *map = Map(library.roadImage);
            map.wrapS = map.wrapT = SCNWrapModeRepeat;
            if (!HReviewSkip(HReviewTextures))
                map.contentsTransform = SCNMatrix4MakeScale(128.f/CGImageGetWidth(image),128.f/CGImageGetHeight(image),1);
            map.maxAnisotropy = 8;
            library.road = map;
        }
        _road = library.road;
    }
    NSMutableDictionary *textures = [NSMutableDictionary dictionary];
    textures[@"interior"] = sharedMap(@"upholstery.jpg",128,128);
    textures[@"underbody"] = sharedMap(@"underbody.jpg",128,256);
    if (bus) {
        textures[@"fascia"] = Crop(atlas,CGRectMake(4,4,248,40));
        textures[@"tail"] = Crop(atlas,CGRectMake(4,52,248,40));
    } else {
        textures[@"rubber"] = sharedMap(@"window-trim.png",32,4);
    }
    if (_hinges[@0]) textures[@"engine"] = sharedMap(@"engine-bay.jpg",256,256);
    textures[@"spare"] = sharedMap(@"wheels/0.png",128,128);
    if (!textures[@"interior"] || !textures[@"underbody"] || (!bus && !textures[@"rubber"])
        || (_hinges[@0] && !textures[@"engine"])) {
        ArtError(error,MissingAtlas,shared);
        return nil;
    }
    _smoked = [OptionalValue(mesh[@"smokedGlass"]) boolValue];
    _glassColor = _smoked ? 0x304352 : (bus ? 0xA7BEC7 : 0x637F91);
    _glassTint = Paint(_glassColor);
    if (metal) {
        NSArray<NSString *> *names = SurfaceNames();
        for (NSUInteger i = 0; i < names.count; ++i) _metalTextures[i] = textures[names[i]];
    }

    NSMutableDictionary *palette = [NSMutableDictionary dictionary];
    NSSet *panelNames = [NSSet setWithArray:_hinges.allKeys];
    HShadowSupport support;
    VehicleSupportInit(&support);
    for (int lod = 0; lod < 2; lod++) {
        NSArray *parts = mesh[lod ? @"farParts" : @"parts"];
        if (![parts isKindOfClass:NSArray.class] || parts.count > 16) {
            ArtError(error,MalformedMesh,url);
            return nil;
        }
        NSMutableArray *geometries = [NSMutableArray array];
        NSMutableSet *moving = [NSMutableSet set];
        NSMutableSet *materials = [NSMutableSet set];
        NSInteger trims = 0;
        for (NSDictionary *part in parts) {
            HArtPart *built = BuildPart(part,lod ? &support : NULL,bus,moving,panelNames,textures,environment,_glassTint,_smoked,palette,library.indices16,metal);
            if (!built) { ArtError(error,MalformedMesh,url); return nil; }
            [geometries addObject:built];
            [materials addObject:part[@"material"]];
            trims += [OptionalValue(part[@"trimIndexCount"]) integerValue]/3;
        }
        NSMutableSet *required = [NSMutableSet setWithArray:@[@"body",@"window",@"interior",@"underbody"]];
        [required addObjectsFromArray:bus ? @[@"fascia",@"tail"] : @[@"molding",@"rubber"]];
        if (![moving isEqualToSet:panelNames] || ![required isSubsetOfSet:materials] ||
            [materials containsObject:@"engine"] != (_hinges[@0] != nil)) {
            ArtError(error,MalformedMesh,url);
            return nil;
        }
        if (lod) { _distant = geometries; _farTrim = trims; }
        else { _body = geometries; _nearTrim = trims; }
    }

    NSData *vertices=nil,*faces=nil;
    if (!VehicleShadowHull(&support,&vertices,&faces)) {
        ArtError(error,MalformedMesh,url);
        return nil;
    }
    _shadowPositions=vertices;
    _shadowFaces=faces;
    _cabinTint = CabinTint(url.lastPathComponent.stringByDeletingPathExtension);
    if (!metal && _cabinTint != 0xFFFFFF)
        ((SCNMaterial *)palette[@"interior"]).multiply.contents = Paint(_cabinTint);

    HArtPart *roof, *painted;
    for (HArtPart *part in _body) {
        if (part.surface == Ivory && !roof) roof = part;
        if (part.surface == Body && !painted) painted = part;
        if (part.surface == Underbody) {
            simd_float3 low = part.lowBounds, high = part.highBounds;
            _floorPan.center = (simd_float3){(low.x+high.x)*.5,low.y,(low.z+high.z)*.5};
            _floorPan.extent = (simd_float2){(high.x-low.x)*.5,(high.z-low.z)*.5};
        }
    }
    if (!finish) _sill = _floorPan.center.y;
    roof = roof ?: painted;
    if (!roof) { ArtError(error,MalformedMesh,url); return nil; }
    _roof = roof.centerCrown;
    if (!isfinite(_roof.y)) { ArtError(error,MalformedMesh,url); return nil; }

    if (metal) {
        _metalWheelImages = [library metalDiscsAt:shared error:error];
        if (!_metalWheelImages) return nil;
        NSArray<HVehicleMetalPart *> *wheels = [library metalWheelsWithRadius:_radius width:_wheelWidth
            nearSegments:_wheelSegmentsNear farSegments:_wheelSegmentsFar];
        _metalNearWheel = wheels[0];
        _metalFarWheel = wheels[1];
        NSMutableArray *signs = [NSMutableArray arrayWithCapacity:_transitFaces.count];
        for (NSDictionary *face in _transitFaces) {
            if ([face[@"normal"][0] intValue] != 0) _metalTransitSides |= 1u << signs.count;
            [signs addObject:MetalTransitPart(face)];
        }
        _metalTransitParts = signs.copy;
    } else {
        _wheelStyles = [library wheelsAt:shared radius:_radius width:_wheelWidth
                             nearSegments:_wheelSegmentsNear farSegments:_wheelSegmentsFar error:error];
        if (!_wheelStyles) return nil;
        // A paint can disappear and return while other cars still use it.
        // Index live recipes without retaining past repaints or flushing live ones.
        _finishes = [NSMapTable strongToWeakObjectsMapTable];
        for (SCNMaterial *material in palette.allValues) [self trackNightMaterial:material];
    }
    if (bus) for (HArtPart *part in _body) if (part.surface == Fascia) {
        // The coach has a dedicated mirrored headlamp strip; find its actual face.
        simd_float3 lo=part.lowBounds, hi=part.highBounds;
        _headLamp=(simd_float3){hi.x*.69f,(lo.y+hi.y)*.5f,lo.z-.025f};
        break;
    }
    return self;
}
- (BOOL)matches:(HCarModel *)model {
    if (_radius != model.radius || ([model.identifier isEqual:HCarModel.sedan.identifier] && _hinges.count != 5)) return NO;
    for (int i = 0; i < 4; i++) {
        if (!simd_equal(_centers[i],[model center:i])) return NO;
    }
    NSDictionary *hinge = _hinges[model.hinge.x > 0 ? @2 : @1];
    if (!hinge) return NO;
    simd_float3 pivot = Vector(hinge[@"pivot"],0);
    if(![model.identifier hasPrefix:@"bus"]) {
        // The cooked visual handholds must describe this exact moving
        // shell, not stale fleet metadata from another model.
        if(!_occupant||!IsNumber(_occupant[@"cushion"])||!IsNumber(_occupant[@"angle"])||
           !Scalars(_occupant[@"outer"],3,-4.5,4.5,YES)||
           !Scalars(_occupant[@"seatXZ"],2,-4.5,4.5,YES))return NO;
        simd_float3 outer=Vector(_occupant[@"outer"],0);
        NSArray *seat=_occupant[@"seatXZ"];
        if(fabsf([_occupant[@"cushion"] floatValue]-model.seatCushion)>.0001f||
           fabsf([_occupant[@"angle"] floatValue]-model.doorAngle)>.0001f||
           simd_distance((simd_float2){outer.x,outer.z},model.doorHandle)>.0001f||
           simd_distance((simd_float2){[seat[0] floatValue],[seat[1] floatValue]},(simd_float2){model.seat.x,model.seat.z})>.0001f||
           ![_occupant[@"seatProfile"] isEqual:model.seatProfile]||![_occupant[@"entryProfile"] isEqual:model.entryProfile])return NO;
    }
    for(NSDictionary *face in _transitFaces){
        simd_float3 p=Vector(face[@"center"],0),n=Vector(face[@"normal"],0);
        float width=[face[@"size"][0] floatValue],height=[face[@"size"][1] floatValue];
        float end=model.halfSize.y-.07f;
        BOOL side=fabsf(n.x)>.5f;
        if(p.y<2||p.y+height*.5f>model.height-.02f||height>.30f||
           (side?(fabsf(p.x-n.x*(model.halfSize.x+.006f))>.015f||fabsf(p.z)+width*.5f>end):
                 (fabsf(p.z-n.z*(end+.006f))>.015f||fabsf(p.x)+width*.5f>model.halfSize.x)))return NO;
    }
    return simd_distance((simd_float2){pivot.x,pivot.z},model.hinge) < .001f;
}

- (NSData *)shadowHullPositions { return _shadowPositions; }
- (NSData *)shadowHullFaces { return _shadowFaces; }
- (NSArray<HVehicleMetalPart *> *)metalParts { return (NSArray<HVehicleMetalPart *> *)_body; }
- (NSArray<HVehicleMetalPart *> *)metalDistantParts { return (NSArray<HVehicleMetalPart *> *)_distant; }
- (NSArray<HVehicleMetalPart *> *)metalBeaconParts { return MetalBeaconParts(); }
- (simd_float3)metalRoof { return _roof; }
- (simd_float3)metalWheelCenter:(NSUInteger)wheel { return _centers[wheel]; }
- (BOOL)metalTransitSide:(NSUInteger)face { return (_metalTransitSides & (1u << face)) != 0; }
- (id)metalTexture:(HVehicleMetalSurface)surface {
    return surface <= HVehicleMetalAmber ? _metalTextures[surface] : nil;
}
- (HVehicleMetalHinge)metalHinge:(HVehiclePanel)panel {
    NSDictionary *hinge = _hinges[@(panel)];
    if (!hinge) return (HVehicleMetalHinge){0};
    return (HVehicleMetalHinge){Vector(hinge[@"pivot"],0),Vector(hinge[@"axis"],0),[hinge[@"radians"] floatValue]};
}
- (HVehicleDent *)metalDent:(uint32_t)damage model:(HCarModel *)model {
    return damage ? [[HVehicleDent alloc] initWithDamage:damage model:model crown:_roof.y stamps:_impact
        tint:(__bridge CGColorRef)_glassTint] : nil;
}
- (simd_float4x4)panelData:(HVehicleFinish)finish trimOnly:(BOOL)trimOnly {
    simd_float3 rect = _hasSide && !trimOnly && finish.livery >= 0 ? _side : (simd_float3){0};
    if (finish.livery == 4) rect.z = fminf(rect.z,.42);
    float age = trimOnly ? 0.f : AllowedWear(finish.wear,finish.livery)/3.f;
    return (simd_float4x4){.columns={{rect.x,rect.y,rect.z,_sill},_lampRows,_frontBeams,
                                         {_axles.x,_axles.y,_radius,age}}};
}
- (HVehicleMetalMaterial)metalMaterial:(HVehicleMetalSurface)surface finish:(HVehicleFinish)finish trimOnly:(BOOL)trimOnly {
    HVehicleMetalMaterial material = {.color=VehicleSurfaceColor(surface),.specular=VehicleSpecular[surface],
        .gloss=VehicleGloss[surface],.alpha=1,.doubleSided=VehicleTwoSided(surface)};
    switch (surface) {
        case HVehicleMetalBody:
            material.color = finish.livery == 4 && !trimOnly ? 0xF5F6F5 :
                (finish.livery < 0 ? finish.paint & 0xFFFFFF : LiveryPaint[finish.livery]);
            material.panelData = [self panelData:finish trimOnly:trimOnly];
            material.reflection = 1;
            break;
        case HVehicleMetalIvory: case HVehicleMetalChrome: material.reflection = 1; break;
        case HVehicleMetalWindow:
            material.color = _glassColor;
            material.alpha = _smoked ? .43 : (_metalTextures[HVehicleMetalRubber] ? .32 : .19);
            material.reflection = _smoked ? .24 : .075;
            break;
        case HVehicleMetalRubber: if (_metalTextures[HVehicleMetalRubber]) material.color = 0xFFFFFF; break;
        case HVehicleMetalMolding: material.color = Molding[AllowedWear(finish.wear,finish.livery)]; break;
        case HVehicleMetalInterior: material.color = _cabinTint; break;
        case HVehicleMetalAmber: material.emission = 0xFF951B; break;
        default: break;
    }
    return material;
}

- (BOOL)isLampMaterial:(SCNMaterial *)material {
    return [material.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"vehicleNight"];
}
- (void)trackNightMaterial:(SCNMaterial *)material powered:(BOOL)powered {
    if(![self isLampMaterial:material])return;
    if(powered){[_darkLampMaterials removeObject:material];[_lampMaterials addObject:material];}
    else{[_lampMaterials removeObject:material];[_darkLampMaterials addObject:material];}
    [material setValue:@(powered?_night:0) forKey:@"vehicleNight"];
}
- (void)trackNightMaterial:(SCNMaterial *)material {
    [self trackNightMaterial:material powered:YES];
}
// A parked and an occupied copy can share paint, topology, textures and
// vertex/index buffers, but never share the electrical lamp uniform.
// A geometry wrapper exists only if a lamp material actually needs another
// state; no per-frame material creation or remount of doors/wheels.
- (SCNGeometry *)geometry:(SCNGeometry *)source powered:(BOOL)powered {
    BOOL differs=NO,allOpposite=YES;
    for(SCNMaterial *m in source.materials)if([self isLampMaterial:m]){
        BOOL active=![_darkLampMaterials containsObject:m];
        if(active!=powered)differs=YES;else allOpposite=NO;
    }
    if(!differs)return source;
    NSMapTable *cache=powered?_lampOnVariants:_lampOffVariants;
    SCNGeometry *copy=[cache objectForKey:source];if(copy)return copy;
    copy=[SCNGeometry geometryWithSources:source.geometrySources elements:source.geometryElements];
    copy.name=source.name;
    NSMutableArray *materials=[source.materials mutableCopy];
    for(NSUInteger i=0;i<materials.count;++i){
        SCNMaterial *base=materials[i];if(![self isLampMaterial:base])continue;
        BOOL active=![_darkLampMaterials containsObject:base];if(active==powered)continue;
        // Near and far meshes can reference the same finish. Share its other
        // power state by identity without keeping either material resident.
        SCNMaterial *m=[_oppositeLampMaterials objectForKey:base];
        if(!m){
            if(!_oppositeLampMaterials)
                _oppositeLampMaterials=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality
                                                            valueOptions:NSPointerFunctionsWeakMemory];
            m=[base copy];[self trackNightMaterial:m powered:powered];
            [_oppositeLampMaterials setObject:m forKey:base];
            [_oppositeLampMaterials setObject:base forKey:m];
        }
        materials[i]=m;
    }
    copy.materials=materials;[cache setObject:copy forKey:source];
    if(allOpposite)[(powered?_lampOffVariants:_lampOnVariants) setObject:source forKey:copy];
    return copy;
}
- (void)setLampPower:(BOOL)powered on:(HVehicleMounted *)mounted {
    if(mounted.lampsPowered==powered)return;
    mounted.lampsPowered=powered;
    for(SCNNode *root in @[mounted.near,mounted.far])
        for(SCNNode *node in root.childNodes)if(node.geometry)
            node.geometry=[self geometry:node.geometry powered:powered];
}

- (void)applyNightLighting:(float)amount {
    _night=amount;
    for (SCNMaterial *material in _lampMaterials) [material setValue:@(amount) forKey:@"vehicleNight"];
}

- (void)applyFinish:(HVehicleFinish)finish material:(SCNMaterial *)material trimOnly:(BOOL)trimOnly {
    NSMutableString *uniforms = [NSMutableString string], *graphics = [NSMutableString string];
    simd_float4x4 data = [self panelData:finish trimOnly:trimOnly];
    if (_hasSide) {
        BOOL signedPanel = !trimOnly && finish.livery >= 0;
        [material setValue:(signedPanel ? _signs[finish.livery] : _detail) forKey:@"companySign"];
        [uniforms appendString:SignUniformsShader];
        [graphics appendString:SignShader];
    }
    if (_shade) {
        [material setValue:_shade forKey:@"panelShade"];
        [uniforms appendString:@"texture2d<float> panelShade;\n"];
    }
    [material setValue:_detail forKey:@"panelDetail"];
    [uniforms appendString:@"texture2d<float> panelDetail;\n"];
    // The existing panelShade atlas combines near-shell/wheel/ground AO
    // with artist-baked shoulder, sill and emboss lighting. It is an
    // indirect relief layer, not body color. Hardware and wear remain
    // albedo and specular work; no baked shadow can multiply direct sun.
    [graphics appendFormat:PaintShader,_shade ? @"vehicleShade = panelShade.sample(paintSampler,paintUV).r*1.35;" : @""];
    if (_lampRows.y>_lampRows.x) {
        [uniforms appendString:LampUniformsShader];
        [graphics appendString:LampShader];
    }
    // SceneKit binds each numeric modifier argument in its own Metal
    // buffer. Pack the immutable finish in columns, leaving the live
    // electrical state independent for parked and occupied copies.
    float age = data.columns[3].w;
    if (_hasSide || _lampRows.y>_lampRows.x || age) {
        [uniforms appendString:@"float4x4 panelData;\n"];
        [material setValue:[NSValue valueWithSCNMatrix4:SCNMatrix4FromMat4(data)] forKey:@"panelData"];
    }
    NSString *layers = graphics;
    if (age) {
        if (!_road) [NSException raise:NSInternalInconsistencyException format:@"Missing vehicle weathering texture concrete_wall_006.jpg"];
        [material setValue:_road forKey:@"roadGrain"];
        [uniforms appendString:WearUniformsShader];
        layers = [NSString stringWithFormat:WearShader,graphics];
    }
    NSMutableDictionary *shaders = [material.shaderModifiers mutableCopy];
    shaders[SCNShaderModifierEntryPointSurface] = [shaders[SCNShaderModifierEntryPointSurface]
        stringByReplacingOccurrencesOfString:@"#pragma body\nfloat vehicleShade = 1.0;\n" withString:[NSString stringWithFormat:PaintArgumentsShader,uniforms,layers]];
    material.shaderModifiers = shaders;
    [self trackNightMaterial:material];
}
- (SCNGeometry *)wornTrim:(SCNGeometry *)source wear:(NSInteger)wear {
    NSParameterAssert(wear>0&&wear<=3&&[source.name isEqual:@"Vehicle:molding"]&&source.materials.count==1);
    NSUInteger slot=(NSUInteger)(wear-1);
    if(!_wornTrimGeometry[slot]){
        _wornTrimGeometry[slot]=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
        _wornTrimMaterial[slot]=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
    }
    SCNGeometry *geometry=[_wornTrimGeometry[slot] objectForKey:source];
    if(geometry)return geometry;
    SCNMaterial *factory=source.firstMaterial;
    SCNMaterial *material=[_wornTrimMaterial[slot] objectForKey:factory];
    if(!material){
        material=[factory copy];material.diffuse.contents=Paint(Molding[wear]);
        [_wornTrimMaterial[slot] setObject:material forKey:factory];
    }
    // Same exact source and index elements as the old per-finish wrapper.
    // Dents build another geometry. Opened/departing panels copy materials
    // before setting doubleSided; no intact shared trim is mutated.
    geometry=[SCNGeometry geometryWithSources:source.geometrySources elements:source.geometryElements];
    geometry.name=source.name;geometry.firstMaterial=material;
    [_wornTrimGeometry[slot] setObject:geometry forKey:source];
    return geometry;
}
- (NSArray<NSArray<SCNGeometry *> *> *)surfaces:(HVehicleFinish)finish {
    uint32_t color = finish.livery < 0 ? (finish.paint&0xFFFFFF) : LiveryPaint[finish.livery];
    NSString *key = [NSString stringWithFormat:@"%u/%ld/%ld",color,(long)finish.livery,(long)finish.wear];
    NSArray *cached = [_finishes objectForKey:key];
    if (cached) return cached;
    NSMutableArray *pair = [NSMutableArray array];
    // Build the finish's material sets once, keyed by their actual factory
    // material. The imported near/far parts already share that factory
    // palette and paint shaders take the same model-local parameters. A
    // patrol split has a distinct two-material set; damage, electrical state
    // and opened/departing panels still produce their own instance copies.
    NSMapTable<SCNMaterial *,NSArray<SCNMaterial *> *> *ordinary = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
    NSMapTable<SCNMaterial *,NSArray<SCNMaterial *> *> *twoTone = nil;
    for (NSArray<HArtPart *> *parts in @[_body,_distant]) {
        NSMutableArray *geometries = [NSMutableArray array];
        for (HArtPart *part in parts) {
            SCNGeometry *source = part.geometry;
            if (finish.wear && [source.name isEqual:@"Vehicle:molding"]) {
                [geometries addObject:[self wornTrim:source wear:finish.wear]];
                continue;
            }
            if (![source.name isEqual:@"Vehicle:body"]) {
                [geometries addObject:source];
                continue;
            }
            NSArray *patrol = finish.livery == 4 ? part.twoTone : nil;
            SCNGeometry *geometry = [SCNGeometry geometryWithSources:source.geometrySources elements:patrol ?: source.geometryElements];
            geometry.name = source.name;
            if (patrol && !twoTone) twoTone = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
            NSMapTable *sets = patrol ? twoTone : ordinary;
            SCNMaterial *factory = source.firstMaterial;
            NSArray<SCNMaterial *> *materials = [sets objectForKey:factory];
            if (!materials) {
                SCNMaterial *base = [factory copy];
                base.diffuse.contents = Paint(color);
                [self applyFinish:finish material:base trimOnly:patrol != nil];
                materials = @[base];
                if (patrol) {
                    SCNMaterial *cabin = [factory copy];
                    cabin.diffuse.contents = Paint(0xF5F6F5);
                    [self applyFinish:finish material:cabin trimOnly:NO];
                    materials = @[base,cabin];
                }
                [sets setObject:materials forKey:factory];
            }
            geometry.materials = materials;
            [geometries addObject:geometry];
        }
        [pair addObject:geometries.copy];
    }
    NSArray *result = pair.copy;
    [_finishes setObject:result forKey:key];
    return result;
}
static void BuildBeacon(SCNVector3 points[19], SCNVector3 normals[19], NSMutableData *base, NSMutableData *cap) {
    struct { float radius, y, slope; } profile[] = {{.131,-.009,0},{.131,.038,0},{.119,.132,.52}};
    for (int row = 0; row < 3; row++) {
        for (int i = 0; i < 6; i++) {
            float angle = i*2*M_PI/6;
            simd_float3 radial = {cosf(angle),0,sinf(angle)};
            float slope = profile[row].slope;
            points[row*6+i] = S(radial*profile[row].radius+(simd_float3){0,profile[row].y,0});
            normals[row*6+i] = S(radial*sqrtf(1-slope*slope)+(simd_float3){0,slope,0});
            if (row > 0) {
                uint16_t a = (row-1)*6+i, b = (row-1)*6+(i+1)%6;
                NSMutableData *band = row == 1 ? base : cap;
                Triangle(band,a,a+6,b);
                Triangle(band,b,a+6,b+6);
            }
        }
    }
    points[18] = SCNVector3Make(0,.176,0);
    normals[18] = SCNVector3Make(0,1,0);
    for (int i = 0; i < 6; i++) Triangle(cap,18,12+(i+1)%6,12+i);
}

static NSArray<HVehicleMetalPart *> *MetalBeaconParts(void) {
    static NSArray<HVehicleMetalPart *> *parts;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        SCNVector3 points[19], normals[19];
        NSMutableData *base = [NSMutableData data], *cap = [NSMutableData data];
        BuildBeacon(points,normals,base,cap);
        HVMetalVertex vertices[19];
        for (NSUInteger i = 0; i < 19; ++i) vertices[i] = MetalVertex(points[i],normals[i],CGPointZero,1);
        NSData *buffer = [NSData dataWithBytes:vertices length:sizeof(vertices)];
        HVehicleMetalPart *pedestal = [HVehicleMetalPart new], *light = [HVehicleMetalPart new];
        pedestal.vertices = light.vertices = buffer;
        pedestal.indices = base;
        light.indices = cap;
        pedestal.surface = HVehicleMetalBeaconBase;
        light.surface = HVehicleMetalBeaconCap;
        parts = @[pedestal,light];
    });
    return parts;
}

- (SCNNode *)beacon {
    if (_beacon) return _beacon;
    SCNVector3 points[19], normals[19];
    NSMutableData *base = [NSMutableData data], *cap = [NSMutableData data];
    BuildBeacon(points,normals,base,cap);
    SCNGeometry *geo = [SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:points count:19],
                                                         [SCNGeometrySource geometrySourceWithNormals:normals count:19]]
                                             elements:@[MeshTriangleElement16(base),MeshTriangleElement16(cap)]];
    NSMutableArray *materials = [NSMutableArray array];
    for (NSNumber *color in @[@0x24262A,@0xD50916]) {
        SCNMaterial *m = BaseMaterial();
        m.diffuse.contents = Paint(color.unsignedIntValue);
        m.specular.contents = Gray(.65);
        m.shininess = .65;
        [materials addObject:m];
    }
    geo.materials = materials;
    _beacon = [SCNNode nodeWithGeometry:geo];
    _beacon.name = @"Vehicle:beacon";
    _beacon.simdPosition = _roof;
    return _beacon;
}
// Small native sign textures, shared by actual label and panel format.
// This is an illuminated vehicle surface: dark housing + amber raster text,
// no billboard, no overlay UI and no per-frame texture generation.
id HVehicleTransitSignImage(NSString *text, BOOL side) {
    static NSCache<NSString *,id> *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{cache=[NSCache new];cache.totalCostLimit=1024*1024;cache.countLimit=48;});
    text=text?:@"";
    NSString *key=[NSString stringWithFormat:@"%d/%@",side,text];
    id existing=[cache objectForKey:key];
    if (existing) return existing;
    size_t width=side?320:192,height=side?20:32;
    CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
    CGContextRef ink=CGBitmapContextCreate(NULL,width,height,8,width*4,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);CGColorSpaceRelease(rgb);
    if(!ink)return nil;
    CGContextSetRGBFillColor(ink,.045,.052,.054,1);CGContextFillRect(ink,CGRectMake(0,0,width,height));
    CGContextSetRGBFillColor(ink,.013,.018,.020,1);CGContextFillRect(ink,CGRectMake(2,2,width-4,height-4));
    // Existing native condensed face, rendered to the small sign raster.
    // Linear downsampling/mips keep the tiny text from sparkling; nearest
    // magnification retains the period low-resolution display character.
    if(text.length){
        CTFontRef font=CTFontCreateWithName(CFSTR("HelveticaNeue-CondensedBlack"),side?15:23,NULL);
        NSDictionary *attrs=@{(__bridge NSString *)kCTFontAttributeName:(__bridge id)font,
            (__bridge NSString *)kCTForegroundColorAttributeName:Paint(0xFFD188)};
        NSAttributedString *label=[[NSAttributedString alloc]initWithString:text attributes:attrs];
        CTLineRef line=CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)label);
        CGRect bounds=CTLineGetBoundsWithOptions(line,kCTLineBoundsUseGlyphPathBounds);
        CGFloat scale=fmin(1,fmin((width-8)/fmax(1,CGRectGetWidth(bounds)),(height-6)/fmax(1,CGRectGetHeight(bounds))));
        CGContextSetShouldAntialias(ink,true);CGContextSetTextMatrix(ink,CGAffineTransformIdentity);
        CGContextTranslateCTM(ink,width*.5,height*.5);CGContextScaleCTM(ink,scale,scale);
        CGContextSetTextPosition(ink,-CGRectGetMidX(bounds),-CGRectGetMidY(bounds));CTLineDraw(line,ink);
        CFRelease(line);CFRelease(font);
    }
    id image = CFBridgingRelease(CGBitmapContextCreateImage(ink));
    CGContextRelease(ink);
    if (image) [cache setObject:image forKey:key cost:width*height*4];
    return image;
}

static SCNMaterial *TransitSignMaterial(NSString *text,BOOL side) {
    static NSCache<NSString *,SCNMaterial *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{cache=[NSCache new];cache.countLimit=48;});
    text = text ?: @"";
    NSString *key = [NSString stringWithFormat:@"%d/%@",side,text];
    SCNMaterial *existing = [cache objectForKey:key];
    if (existing) return existing;
    SCNMaterial *material=[SCNMaterial material];material.name=[@"Transit display: " stringByAppendingString:text];
    material.lightingModelName=SCNLightingModelConstant;material.diffuse.contents=HVehicleTransitSignImage(text,side);
    material.diffuse.magnificationFilter=SCNFilterModeNearest;material.diffuse.minificationFilter=SCNFilterModeLinear;material.diffuse.mipFilter=SCNFilterModeLinear;
    material.diffuse.wrapS=material.diffuse.wrapT=SCNWrapModeClamp;material.doubleSided=NO;
    [cache setObject:material forKey:key];return material;
}
static const CGPoint TransitUV[] = {{0,1},{1,1},{1,0},{0,0}};
static const uint16_t TransitTriangles[] = {0,1,2,0,2,3};

static simd_float3 TransitPoints(NSDictionary *face, simd_float3 pts[4]) {
    simd_float3 center=Vector(face[@"center"],0),normal=Vector(face[@"normal"],0),up={0,1,0},right=simd_cross(up,normal);
    float w=[face[@"size"][0] floatValue]*.5f,h=[face[@"size"][1] floatValue]*.5f;
    pts[0] = center-right*w-up*h;
    pts[1] = center+right*w-up*h;
    pts[2] = center+right*w+up*h;
    pts[3] = center-right*w+up*h;
    return normal;
}

static HVehicleMetalPart *MetalTransitPart(NSDictionary *face) {
    simd_float3 points[4];
    simd_float3 normal = TransitPoints(face,points);
    HVMetalVertex vertices[4];
    for (NSUInteger i = 0; i < 4; ++i) vertices[i] = MetalVertex(S(points[i]),S(normal),TransitUV[i],1);
    HVehicleMetalPart *part = [HVehicleMetalPart new];
    part.surface = HVehicleMetalTransit;
    part.vertices = [NSData dataWithBytes:vertices length:sizeof(vertices)];
    part.indices = [NSData dataWithBytes:TransitTriangles length:sizeof(TransitTriangles)];
    return part;
}

static SCNGeometry *TransitSignGeometry(NSDictionary *face,HVehicleDent *dent) {
    simd_float3 pts[4];
    simd_float3 normal = TransitPoints(face,pts);
    if(dent)for(int i=0;i<4;i++)pts[i]=[dent point:pts[i]];
    simd_float3 n=simd_cross(pts[1]-pts[0],pts[2]-pts[0]);if(simd_length_squared(n)>.000001f)normal=simd_normalize(n);
    SCNVector3 vertices[4],normals[4];for(int i=0;i<4;i++){vertices[i]=S(pts[i]);normals[i]=S(normal);}
    SCNGeometry *geometry=[SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:vertices count:4],
        [SCNGeometrySource geometrySourceWithNormals:normals count:4],[SCNGeometrySource geometrySourceWithTextureCoordinates:TransitUV count:4]]
        elements:@[MeshTriangleElement16([NSData dataWithBytes:TransitTriangles length:sizeof(TransitTriangles)])]];
    geometry.name=@"Vehicle:transitDisplay";return geometry;
}
- (void)prepareTransitSigns:(HVehicleMounted *)mounted root:(SCNNode *)root {
    if(!_transitFaces.count)return;
    // Sibling of near/far: LOD and door panel separation share these same
    // eight triangles. HVehicleView applies the same sprung body transform.
    SCNNode *group=[SCNNode node];group.name=@"Vehicle:transitSigns";group.castsShadow=NO;
    for(NSDictionary *face in _transitFaces){
        SCNGeometry *geometry=TransitSignGeometry(face,nil);BOOL side=[@[@"left",@"right"] containsObject:face[@"face"]];
        geometry.firstMaterial=TransitSignMaterial(@"",side);
        SCNNode *node=[SCNNode nodeWithGeometry:geometry];node.name=[@"Vehicle:transit-" stringByAppendingString:face[@"face"]];node.castsShadow=NO;[group addChildNode:node];
    }
    [root addChildNode:group];mounted.transitSigns=group;
}
- (void)setTransitDisplay:(HBusRun *)run on:(HVehicleMounted *)mounted {
    if(!mounted.transitSigns)return;
    NSString *front=run.frontSignText?:@"",*side=run.sideSignText?:@"";
    if([mounted.transitFrontText isEqual:front]&&[mounted.transitSideText isEqual:side])return;
    mounted.transitFrontText=front;mounted.transitSideText=side;
    for(NSUInteger i=0;i<_transitFaces.count;i++){
        BOOL lateral=[@[@"left",@"right"] containsObject:_transitFaces[i][@"face"]];
        SCNNode *node=mounted.transitSigns.childNodes[i];node.geometry.firstMaterial=TransitSignMaterial(lateral?side:front,lateral);
    }
}
static void InstallParts(SCNNode *group, NSArray<SCNGeometry *> *geometries) {
    for (SCNGeometry *geometry in geometries) {
        SCNNode *node = [SCNNode nodeWithGeometry:geometry];
        node.hidden = [geometry.name isEqual:@"Vehicle:engine"];
        if ([geometry.name isEqual:@"Vehicle:window"]) {
            node.renderingOrder = 8;
            node.castsShadow = NO;
        }
        [group addChildNode:node];
    }
}
static SCNNode *Install(SCNNode *root, NSArray<SCNGeometry *> *geometries, NSString *name) {
    SCNNode *group = [SCNNode node];
    group.name = name;
    InstallParts(group,geometries);
    [root addChildNode:group];
    return group;
}
- (HVehicleMounted *)mountOn:(SCNNode *)root paint:(uint32_t)paint disc:(NSInteger)disc livery:(NSInteger)livery wear:(NSInteger)wear {
    return [self mountOn:root finish:(HVehicleFinish){paint,disc,livery,wear}];
}
- (HVehicleMounted *)mountOn:(SCNNode *)root finish:(HVehicleFinish)finish {
    return [self mountOn:root finish:finish lazyNear:NO];
}
- (HVehicleMounted *)mountOn:(SCNNode *)root finish:(HVehicleFinish)finish lazyNear:(BOOL)lazyNear {
    HVehicleMounted *m = [HVehicleMounted new];
    finish.wear = AllowedWear(finish.wear,finish.livery);
    m.finish = finish;
    m.lampsPowered=YES; // art-review callers retain their normal lighting; game sets actual power
    m.panels = [NSMutableDictionary dictionary];
    m.opening = [NSMutableDictionary dictionary];
    NSArray *surfaces = m.surfaces = [self surfaces:finish];
    // Keep the transform node for suspension and occupants. Part nodes are
    // mutable per car, but both sets of mesh recipes stay shared by finish.
    m.nearDeferred = lazyNear;
    m.near = Install(root,lazyNear ? @[] : surfaces[0],@"Vehicle:near");
    m.far = Install(root,surfaces[1],@"Vehicle:far");
    m.far.hidden = YES;
    [self prepareTransitSigns:m root:root];
    if (finish.livery == 4) [root addChildNode:[[self beacon] clone]];
    SCNGeometry *wheel = _wheelStyles[finish.disc];
    NSMutableArray *wheels = [NSMutableArray array];
    for (int i = 0; i < 4; i++) {
        SCNNode *pivot = [SCNNode node];
        pivot.simdPosition = _centers[i];
        SCNNode *tire = [SCNNode nodeWithGeometry:wheel];
        if (_centers[i].x < 0) tire.simdEulerAngles = (simd_float3){0,M_PI,0};
        [pivot addChildNode:tire];
        [root addChildNode:pivot];
        [wheels addObject:pivot];
    }
    m.wheels = wheels;
    return m;
}
- (void)ensureNear:(HVehicleMounted *)mounted {
    if (!mounted.nearDeferred) return;
    InstallParts(mounted.near,mounted.surfaces[0]);
    if (!mounted.lampsPowered) for (SCNNode *node in mounted.near.childNodes)
        node.geometry = [self geometry:node.geometry powered:NO];
    mounted.nearDeferred = NO;
}
- (void)pose:(HVehicleMounted *)mounted {
    for (NSNumber *key in mounted.panels) {
        HVehiclePanel panel = key.integerValue;
        NSDictionary *hinge = _hinges[key];
        if (!hinge) continue;
        float loose = MAX(0,HVehiclePanelLevel(panel,mounted.damage)-3)*(panel == HVehiclePanelHood ? .055f : .13f);
        float value = fmaxf(loose,mounted.opening[key].floatValue);
        simd_quatf orientation = simd_quaternion([hinge[@"radians"] floatValue]*value,Vector(hinge[@"axis"],0));
        for (SCNNode *node in mounted.panels[key]) node.simdOrientation = orientation;
    }
}
static void SetPivot(SCNNode *piece, simd_float3 anchor) {
    simd_float4x4 pivot = matrix_identity_float4x4;
    pivot.columns[3] = (simd_float4){anchor.x,anchor.y,anchor.z,1};
    piece.simdPivot = pivot;
    piece.simdPosition = anchor;
}
- (void)separate:(HVehicleMounted *)mounted departing:(NSDictionary<NSNumber *,SCNNode *> *)departing {
    NSMutableSet *split = [NSMutableSet set];
    for (NSNumber *key in _hinges) {
        if (mounted.opening[key] || HVehiclePanelLevel(key.integerValue,mounted.damage) >= 4) [split addObject:key];
    }
    [mounted.panels removeAllObjects];
    for (int lod = 0; lod < 2; lod++) {
        SCNNode *root = lod ? mounted.far : mounted.near;
        NSArray<HArtPart *> *parts = lod ? _distant : _body;
        NSArray<SCNNode *> *nodes = root.childNodes;
        for (NSUInteger i = parts.count; i < nodes.count; i++) [nodes[i] removeFromParentNode];
        for (NSUInteger i = 0; i < parts.count; i++) {
            SCNNode *node = nodes[i];
            SCNGeometry *source = node.geometry;
            node.hidden = [source.name isEqual:@"Vehicle:engine"] && ![split containsObject:@0];
            NSDictionary<NSNumber *,NSData *> *sections = parts[i].sections;
            BOOL hasSplit = NO;
            for (NSNumber *key in sections) {
                if ([split containsObject:@(key.integerValue/2-1)]) { hasSplit = YES; break; }
            }
            if (!hasSplit) continue;
            node.hidden = YES;
            NSMutableDictionary<NSNumber *,NSMutableData *> *batches = [NSMutableDictionary dictionary];
            for (NSNumber *key in sections) {
                NSInteger panel = key.integerValue/2-1;
                if (![split containsObject:@(panel)]) panel = -1;
                NSNumber *batch = @(Group(panel,source.materials.count == 2 && key.integerValue%2));
                NSMutableData *indices = batches[batch];
                if (!indices) batches[batch] = indices = [NSMutableData data];
                [indices appendData:sections[key]];
            }
            for (NSNumber *key in batches) {
                NSInteger panel = key.integerValue/2-1;
                SCNNode *debris = departing[@(panel)];
                if (panel >= 0 && HVehiclePanelLevel(panel,mounted.damage) == 7 && (lod || !debris)) continue;
                SCNGeometry *geometry = [SCNGeometry geometryWithSources:source.geometrySources elements:@[MeshTriangleElement16(batches[key])]];
                geometry.name = source.name;
                SCNMaterial *material = [(key.integerValue%2 ? source.materials.lastObject : source.firstMaterial) copy];
                material.doubleSided = YES;
                [self trackNightMaterial:material powered:mounted.lampsPowered&&!debris];
                geometry.firstMaterial = material;
                SCNNode *piece = [SCNNode nodeWithGeometry:geometry];
                piece.renderingOrder = node.renderingOrder;
                piece.castsShadow = node.castsShadow;
                if (debris) {
                    [debris addChildNode:piece];
                    continue;
                }
                NSDictionary *hinge = _hinges[@(panel)];
                if (hinge) {
                    simd_float3 pivot = Vector(hinge[@"pivot"],0);
                    SetPivot(piece,mounted.dent ? [mounted.dent point:pivot] : pivot);
                    NSMutableArray *pieces = mounted.panels[@(panel)];
                    if (!pieces) mounted.panels[@(panel)] = pieces = [NSMutableArray array];
                    [pieces addObject:piece];
                }
                [root addChildNode:piece];
            }
        }
    }
    [self pose:mounted];
}
- (void)setDamage:(uint32_t)damage model:(HCarModel *)model on:(HVehicleMounted *)mounted departing:(void (^)(HVehiclePanel, SCNNode *))departing {
    uint32_t old = mounted.damage;
    if (old == damage) return;
    [self ensureNear:mounted];
    mounted.damage = damage;
    HVehicleDent *dent = damage ? [[HVehicleDent alloc] initWithDamage:damage model:model crown:_roof.y stamps:_impact
                                                                  tint:(__bridge CGColorRef)_glassTint] : nil;
    mounted.dent = dent;
    // Same physical little faces follow body damage; preserve label and UV.
    for(NSUInteger i=0;mounted.transitSigns&&i<_transitFaces.count;i++){
        SCNNode *node=mounted.transitSigns.childNodes[i];SCNMaterial *material=node.geometry.firstMaterial;
        node.geometry=TransitSignGeometry(_transitFaces[i],dent);node.geometry.firstMaterial=material;
    }
    if (mounted.finish.livery == 4) {
        SCNNode *beacon = [mounted.near.parentNode childNodeWithName:@"Vehicle:beacon" recursively:NO];
        beacon.simdPosition = dent ? [dent point:_roof] : _roof;
    }
    NSArray *pair = mounted.surfaces;
    for (int lod = 0; lod < 2; lod++) {
        NSArray<HArtPart *> *parts = lod ? _distant : _body;
        NSArray<SCNNode *> *nodes = (lod ? mounted.far : mounted.near).childNodes;
        NSArray *geometries = pair[lod];
        for (NSUInteger i = 0; i < parts.count; i++) {
            SCNGeometry *base = [self geometry:geometries[i] powered:mounted.lampsPowered];
            if (dent) {
                SCNGeometry *bent = [dent bend:base];
                bent.materials = [dent materialsFor:base];
                for (SCNMaterial *m in bent.materials) [self trackNightMaterial:m powered:mounted.lampsPowered];
                nodes[i].geometry = bent;
            } else {
                nodes[i].geometry = base;
            }
        }
    }
    NSMutableDictionary<NSNumber *,SCNNode *> *released = [NSMutableDictionary dictionary];
    if (departing && dent) {
        for (NSNumber *key in _hinges) {
            HVehiclePanel panel = key.integerValue;
            if (HVehiclePanelLevel(panel,old) == 7 || HVehiclePanelLevel(panel,damage) != 7) continue;
            SCNNode *piece = [SCNNode node];
            simd_float3 hinge = Vector(_hinges[key][@"pivot"],0);
            SetPivot(piece,[dent point:hinge+(simd_float3){0,0,panel == HVehiclePanelHood ? -.65f : .52f}]);
            released[key] = piece;
        }
    }
    [self separate:mounted departing:released];
    for (NSNumber *key in released) departing(key.integerValue,released[key]);
}
- (void)setOpening:(float)fraction forPanel:(HVehiclePanel)panel on:(HVehicleMounted *)mounted {
    if (!_hinges[@(panel)] || !isfinite(fraction)) return;
    float amount = fminf(1,fmaxf(0,fraction));
    float previous = mounted.opening[@(panel)].floatValue;
    if (previous == amount) return;
    [self ensureNear:mounted];
    mounted.opening[@(panel)] = amount > 0 ? @(amount) : nil;
    if (previous == 0 || amount == 0) [self separate:mounted departing:nil];
    else [self pose:mounted];
}
- (void)repaint:(HVehicleMounted *)mounted to:(uint32_t)paint {
    HVehicleFinish finish = mounted.finish;
    if (finish.livery >= 0) return;
    [self ensureNear:mounted];
    finish.paint = paint;
    mounted.finish = finish;
    NSArray *pair = mounted.surfaces = [self surfaces:finish];
    for (int lod = 0; lod < 2; lod++) {
        NSArray<SCNNode *> *nodes = (lod ? mounted.far : mounted.near).childNodes;
        NSArray<SCNGeometry *> *geometries = pair[lod];
        for (NSUInteger i = 0; i < geometries.count; i++) {
            SCNGeometry *geometry = [self geometry:geometries[i] powered:mounted.lampsPowered];
            if (![geometry.name isEqual:@"Vehicle:body"]) continue;
            if (mounted.dent) {
                nodes[i].geometry.materials = [mounted.dent materialsFor:geometry];
                for (SCNMaterial *m in nodes[i].geometry.materials) [self trackNightMaterial:m powered:mounted.lampsPowered];
            } else nodes[i].geometry = geometry;
        }
    }
    [self separate:mounted departing:nil];
}
@end

// MARK: - Metal vehicle state

static simd_float4x4 MetalVehicleTranslation(simd_float3 p) {
    simd_float4x4 transform = matrix_identity_float4x4;
    transform.columns[3].xyz = p;
    return transform;
}

static NSData *MetalBend(HVehicleMetalPart *part, HVehicleDent *dent) {
    NSMutableData *data = [part.vertices mutableCopy];
    HVMetalVertex *vertices = data.mutableBytes;
    NSUInteger count = data.length/sizeof(*vertices);
    for (NSUInteger i = 0; i < count; ++i) {
        HVMetalVertex *v = vertices+i;
        simd_float3 p = {v->p[0],v->p[1],v->p[2]};
        simd_float3 q = [dent point:p];
        for (int c = 0; c < 3; ++c) v->p[c] = q[c];
        if (part.surface == HVehicleMetalTransit) continue;
        simd_float3 x = [dent point:p+(simd_float3){.005,0,0}]-q;
        simd_float3 y = [dent point:p+(simd_float3){0,.005,0}]-q;
        simd_float3 z = [dent point:p+(simd_float3){0,0,.005}]-q;
        simd_float3 n = simd_cross(y,z)*v->n[0]+simd_cross(z,x)*v->n[1]+simd_cross(x,y)*v->n[2];
        if (simd_length_squared(n) > 1e-16f*127*127) {
            n = simd_normalize(n);
            for (int c = 0; c < 3; ++c) v->n[c] = MetalNormal(n[c]);
        }
    }
    if (part.surface == HVehicleMetalTransit) {
        simd_float3 p[3];
        for (int i = 0; i < 3; ++i) p[i] = (simd_float3){vertices[i].p[0],vertices[i].p[1],vertices[i].p[2]};
        simd_float3 n = simd_cross(p[1]-p[0],p[2]-p[0]);
        if (simd_length_squared(n) > .000001f) {
            n = simd_normalize(n);
            for (NSUInteger i = 0; i < count; ++i)
                for (int c = 0; c < 3; ++c) vertices[i].n[c] = MetalNormal(n[c]);
        }
    }
    return data;
}

@implementation HVehicleMetalState {
    HCarModel *_model;
    HVehicleDent *_dent;
    HVehicleMetalHinge _hinges[5];
    uint8_t _levels[5];
    NSMapTable<HVehicleMetalPart *,NSData *> *_bent;
    NSString *_frontText, *_sideText;
    id _frontSign, _sideSign;
}

- (instancetype)initWithArt:(HVehicleArt *)art car:(HCar *)car {
    if ((self = [super init])) {
        _art = art;
        _model = car.model;
        _finish = HVehicleFinishForCar(car);
        for (NSInteger i = 0; i < 5; ++i) _hinges[i] = [art metalHinge:i];
        [self setDamage:car.damage];
    }
    return self;
}

- (void)setDamage:(uint32_t)damage {
    if (_damage == damage) return;
    _damage = damage;
    _dent = [_art metalDent:damage model:_model];
    _bent = _dent ? [NSMapTable strongToStrongObjectsMapTable] : nil;
    for (NSInteger i = 0; i < 5; ++i) _levels[i] = (uint8_t)HVehiclePanelLevel(i,damage);
}

- (HVehicleMetalState *)snapshotForDebris {
    HVehicleMetalState *snapshot = [HVehicleMetalState new];
    snapshot->_art = _art;
    snapshot->_finish = _finish;
    snapshot->_damage = _damage;
    snapshot->_dent = _dent;
    snapshot->_bent = _bent;
    memcpy(snapshot->_hinges,_hinges,sizeof(_hinges));
    memcpy(snapshot->_levels,_levels,sizeof(_levels));
    return snapshot;
}

- (NSData *)verticesFor:(HVehicleMetalPart *)part {
    if (!_dent) return part.vertices;
    NSData *vertices = [_bent objectForKey:part];
    if (!vertices) {
        vertices = MetalBend(part,_dent);
        [_bent setObject:vertices forKey:part];
    }
    return vertices;
}

- (simd_float3)detachedPivot:(HVehiclePanel)panel {
    simd_float3 pivot = _hinges[panel].pivot+(simd_float3){0,0,panel == HVehiclePanelHood ? -.65f : .52f};
    return _dent ? [_dent point:pivot] : pivot;
}

- (void)drawPart:(HVehicleMetalPart *)part indices:(NSData *)indices range:(NSRange)range
       transform:(simd_float4x4)transform patrolTrim:(BOOL)trim moving:(BOOL)moving
         powered:(BOOL)powered block:(HVehicleMetalDraw)draw {
    HVehicleMetalSurface surface = part.surface;
    HVehicleMetalMaterial material = [_art metalMaterial:surface finish:_finish trimOnly:trim];
    material.doubleSided |= moving;
    id texture = [_art metalTexture:surface], detail = nil, sign = nil;
    if (surface == HVehicleMetalBody) {
        detail = [_dent metalDamageImageForSurface:surface baseDetail:_art.metalDetail] ?: _art.metalDetail;
        if (material.panelData.columns[0].z > 0) sign = _art.metalSigns[_finish.livery];
    } else {
        id replacement = [_dent metalDamageImageForSurface:surface baseDetail:texture];
        if (replacement) {
            texture = replacement;
            material.color = 0xFFFFFF;
        }
    }
    draw(part,[self verticesFor:part],indices,range,transform,material,texture,detail,sign,powered);
}

- (void)drawDetachedPanel:(HVehiclePanel)panel block:(HVehicleMetalDraw)draw {
    if (!simd_length_squared(_hinges[panel].axis) || _levels[panel] != 7) return;
    simd_float4x4 transform = MetalVehicleTranslation(-[self detachedPivot:panel]);
    for (HVehicleMetalPart *part in _art.metalParts) {
        BOOL patrol = _finish.livery == 4 && part.cabinStart;
        const HVehicleSection *sections = part.metalSections.bytes;
        NSUInteger count = part.metalSections.length/sizeof(*sections);
        for (NSUInteger i = 0; i < count; ++i) {
            HVehicleSection section = sections[i];
            if (section.panel != panel) continue;
            [self drawPart:part indices:part.indices range:NSMakeRange(section.first,section.count)
                 transform:transform patrolTrim:patrol && !section.cabin moving:YES powered:NO block:draw];
        }
    }
}

- (void)drawsNear:(BOOL)near opening:(float)opening panel:(HVehiclePanel)panel powered:(BOOL)powered
             bus:(HBusRun *)bus block:(HVehicleMetalDraw)draw {
    uint8_t split = 0;
    simd_float4x4 transforms[5];
    for (NSInteger i = 0; i < 5; ++i) {
        HVehicleMetalHinge hinge = _hinges[i];
        if (!simd_length_squared(hinge.axis)) continue;
        float requested = i == panel && isfinite(opening) ? fminf(1,fmaxf(0,opening)) : 0;
        if (bus && i == HVehiclePanelFrontRight) requested = fmaxf(requested,bus.opening);
        if (!requested && _levels[i] < 4) continue;
        split |= 1u << i;
        float loose = MAX(0,_levels[i]-3)*(i == HVehiclePanelHood ? .055f : .13f);
        simd_float3 pivot = _dent ? [_dent point:hinge.pivot] : hinge.pivot;
        simd_float4x4 rotation = simd_matrix4x4(simd_quaternion(hinge.radians*fmaxf(loose,requested),hinge.axis));
        rotation.columns[3].xyz = pivot-simd_mul(rotation,(simd_float4){pivot.x,pivot.y,pivot.z,1}).xyz;
        transforms[i] = rotation;
    }
    simd_float4x4 identity = matrix_identity_float4x4;
    for (HVehicleMetalPart *part in near ? _art.metalParts : _art.metalDistantParts) {
        if (part.surface == HVehicleMetalEngine && !(split & (1u << HVehiclePanelHood))) continue;
        BOOL patrol = _finish.livery == 4 && part.cabinStart;
        BOOL separate = NO;
        const HVehicleSection *sections = part.metalSections.bytes;
        NSUInteger sectionCount = part.metalSections.length/sizeof(*sections);
        if (split) for (NSUInteger i = 0; i < sectionCount; ++i) {
            int index = sections[i].panel;
            if (index >= 0 && (split & (1u << index))) { separate = YES; break; }
        }
        if (!separate) {
            NSUInteger count = part.indices.length/sizeof(uint16_t);
            NSUInteger first = patrol ? part.cabinStart : count;
            [self drawPart:part indices:part.indices range:NSMakeRange(0,first)
                 transform:identity patrolTrim:patrol moving:NO powered:powered block:draw];
            if (patrol)
                [self drawPart:part indices:part.indices range:NSMakeRange(first,count-first)
                     transform:identity patrolTrim:NO moving:NO powered:powered block:draw];
            continue;
        }
        for (NSUInteger i = 0; i < sectionCount; ++i) {
            HVehicleSection section = sections[i];
            int index = section.panel;
            BOOL moving = index >= 0 && (split & (1u << index));
            if (moving && _levels[index] == 7) continue;
            NSRange range = NSMakeRange(section.first,section.count);
            BOOL trim = patrol && !section.cabin;
            // Keep adjacent spans in one draw when their panel and finish agree.
            while (i+1 < sectionCount) {
                HVehicleSection next = sections[i+1];
                int nextIndex = next.panel;
                BOOL nextMoving = nextIndex >= 0 && (split & (1u << nextIndex));
                if (moving != nextMoving || (moving && nextIndex != index) || trim != (patrol && !next.cabin)) break;
                range.length += next.count;
                ++i;
            }
            [self drawPart:part indices:part.indices range:range transform:moving ? transforms[index] : identity
                 patrolTrim:trim moving:YES powered:powered block:draw];
        }
    }
    if (_art.metalTransitParts.count) {
        NSString *front = bus.frontSignText ?: @"", *side = bus.sideSignText ?: @"";
        if (![_frontText isEqualToString:front]) { _frontText = [front copy]; _frontSign = HVehicleTransitSignImage(front,NO); }
        if (![_sideText isEqualToString:side]) { _sideText = [side copy]; _sideSign = HVehicleTransitSignImage(side,YES); }
        HVehicleMetalMaterial material = [_art metalMaterial:HVehicleMetalTransit finish:_finish trimOnly:NO];
        [_art.metalTransitParts enumerateObjectsUsingBlock:^(HVehicleMetalPart *part, NSUInteger i, BOOL *stop) {
            draw(part,[self verticesFor:part],part.indices,NSMakeRange(0,6),identity,material,
                 [self.art metalTransitSide:i] ? self->_sideSign : self->_frontSign,nil,nil,powered);
        }];
    }
    if (_finish.livery == 4) {
        simd_float3 roof = _art.metalRoof;
        simd_float4x4 transform = MetalVehicleTranslation(_dent ? [_dent point:roof] : roof);
        for (HVehicleMetalPart *part in _art.metalBeaconParts) {
            HVehicleMetalMaterial material = [_art metalMaterial:part.surface finish:_finish trimOnly:NO];
            draw(part,part.vertices,part.indices,NSMakeRange(0,part.indices.length/sizeof(uint16_t)),
                 transform,material,nil,nil,nil,powered);
        }
    }
}
@end
