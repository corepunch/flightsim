#import "World.h"
#import <math.h>

// MARK: - Reflected strip lights

// One view-dependent response for the existing vertex-lit pipe triangles.
// The BSP flattens static models by material, so use the authored rack frames
// to leave other equipment sharing the same paint completely untouched.
// Recover the smooth radial direction of the 8/10-sided pipes across facets.
// The baked illumination, transient shot and subsequent fog stay in place.
static NSString *const PipeSurface =
    @"#pragma arguments\n"
    "float4 pipeFrame0;\n"
    "float4 pipeFrame1;\n"
    "float4 pipeFrame2;\n"
    "float4 pipeFrame3;\n"
    "float4 pipeFinish;\n"
    "float4 pipeLayout;\n"
    "float4 effectPosition;\n"
    "float4 effectColor;\n"
    "#pragma body\n"
    "float3 pipeFlash = float3(0);\n"
    "if (effectPosition.w > 0.0) {\n"
    "    float3 d = effectPosition.xyz - _surface.position;\n"
    "    float r2 = dot(d,d);\n"
    "    float a = saturate(1.0 - r2 / (effectPosition.w * effectPosition.w));\n"
    "    pipeFlash = min(float3(1.65), effectColor.rgb * (a*a*saturate(dot(_surface.normal,d)*rsqrt(max(r2,.01)))));\n"
    "}\n"
    "_surface.diffuse.rgb *= pipeFinish.rgb * (_surface.multiply.rgb + pipeFlash);\n"
    "_surface.multiply = float4(1);\n"
    "float3 pipeWorld = (scn_frame.inverseViewTransform * float4(_surface.position,1)).xyz;\n"
    "float4 frames[4] = {pipeFrame0,pipeFrame1,pipeFrame2,pipeFrame3};\n"
    "for (int k = 0; k < int(pipeLayout.x); ++k) {\n"
    "    float3 rel = pipeWorld - frames[k].xyz;\n"
    "    if (dot(rel.xz,rel.xz) > 2.56 || rel.y < 0.0 || rel.y > pipeLayout.y) continue;\n"
    "    float2 front = float2(sin(frames[k].w),cos(frames[k].w));\n"
    "    float3 p = float3(dot(rel.xz,float2(front.y,-front.x)),rel.y,dot(rel.xz,front));\n"
    "    if (abs(p.x)>1.502 || p.z<0.0 || p.z>.49) continue;\n"
    "    float3 cold = float3(.38,.73,1.0);\n"
    "    if (p.y>.91 && p.y<2.70) {\n"
    "        float2 uv = abs(p.xy-float2(-.59,1.85));\n"
    "        float falloff = saturate(1.0-dot(uv*float2(1.55,1.14),uv*float2(1.55,1.14)));\n"
    "        if (pipeFinish.w < 0.0) _surface.emission.rgb += cold*(.48+1.6*falloff);\n"
    "        else _surface.emission.rgb += cold*(.065*falloff*falloff);\n"
    "        break;\n"
    "    }\n"
    // The shallow rack has a milled slotted light on its top rail. The
    // tall rack uses its actual recessed lamp and twelve opaque louvres.
    "    if (pipeLayout.y<1.0 && p.y>.843 && p.z<.179 && abs(p.x)<1.07) {\n"
    "        float slot = 1.0-smoothstep(.22,.38,abs(fract(p.x*8.0)-.5));\n"
    "        float aperture = 1.0-smoothstep(.040,.059,abs(p.z-.093));\n"
    "        _surface.emission.rgb += cold*(.075 + 1.8*aperture*slot);\n"
    "        break;\n"
    "    }\n"
    "    bool upper = p.y > 2.70;\n"
    "    float4 levels = upper ? float4(2.86,3.07,3.28,3.49) : float4(.183,.394,.597,.773);\n"
    "    float4 depths = upper ? float4(.165,.187,.209,.231) : float4(.324,.260,.196,.134);\n"
    "    float4 radii = upper ? float4(.094) : float4(.104,.098,.090,.069);\n"
    "    float4 offset = abs(p.y-levels);\n"
    "    int line = (offset.x<offset.y) ? 0 : 1;\n"
    "    if (offset.z<offset[line]) line=2;\n"
    "    if (offset.w<offset[line]) line=3;\n"
    "    float2 radial = p.yz-float2(levels[line],depths[line]);\n"
    "    float radius = length(radial);\n"
    "    float flange = step(1.14,abs(p.x)) * (1.0-step(1.37,abs(p.x)));\n"
    "    if (abs(radius-radii[line]) > .012+flange*.028) break;\n"
    "    float3 eye = normalize(scn_frame.inverseViewTransform[3].xyz-pipeWorld);\n"
    "    float2 view = float2(eye.y,dot(eye.xz,front));\n"
    "    float2 n = radial/radius;\n"
    "    float2 ray = reflect(-view*rsqrt(max(dot(view,view),.001)),n);\n"
    "    float chrome = step(.95,pipeFinish.w);\n"
    "    float strip = saturate(dot(ray,float2(.80,.60)));\n"
    "    float warm = saturate(dot(ray,float2(-.96,.28)));\n"
    "    float edge = pow(1.0-saturate(dot(n,view)),3.0);\n"
    "    float spill = saturate(1.0-abs(p.x+.59)*.48);\n"
    "    float3 gloss = float3(.74,.90,1.0)*(pow(strip,96.0)*1.6 + pow(strip,10.0)*.20);\n"
    "    gloss += float3(1.0,.62,.34)*pow(warm,65.0)*.48;\n"
    "    gloss += cold*(.12*spill + .16*edge)*saturate(.6+.65*n.y);\n"
    "    gloss += chrome*(float3(.28,.34,.39)*(edge+.38) + cold*pow(saturate(ray.y),20.0));\n"
    "    _surface.emission.rgb += gloss*pipeFinish.w*(.55+.45*spill);\n"
    "    break;\n"
    "}\n";

// MARK: - Condensation

// Procedural opacity for one soft pool of light and a turbulent plume.
// All nozzles in this scene share two tiny, premultiplied RGBA masks.
static SCNPlane *PipeSprite(BOOL steam) {
    const unsigned size=64;
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,size,size,8,size*4,space,
                                           kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    uint8_t *pixel=CGBitmapContextGetData(ctx);
    for(unsigned j=0;j<size;j++) for(unsigned i=0;i<size;i++,pixel+=4) {
        float x=(i+.5f)*2/size-1,y=(j+.5f)*2/size-1;
        float falloff=fmaxf(0,1-x*x-y*y);
        float a=falloff*falloff;
        if(steam) {
            float curl=sinf(7*y+3*sinf(4*x-2*y));
            float cloud=cosf(9*x+curl*2+3*y)+.55f*sinf(17*y+3*cosf(13*x+y))+.27f*cosf(31*x+7*curl);
            a*=fminf(1,fmaxf(0,.60f+.23f*cloud));
        } else a*=falloff;
        pixel[3]=(uint8_t)lrintf(255*a);
        pixel[0]=pixel[3]*(steam?.77f:.34f);
        pixel[1]=pixel[3]*(steam?.88f:.76f);
        pixel[2]=pixel[3];
    }
    CGImageRef image=CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    SCNPlane *plane=[SCNPlane planeWithWidth:1 height:1];
    SCNMaterial *m=plane.firstMaterial;
    m.lightingModelName=SCNLightingModelConstant;
    m.diffuse.contents=CFBridgingRelease(image);
    m.blendMode=steam?SCNBlendModeAlpha:SCNBlendModeAdd;
    m.writesToDepthBuffer=NO;
    m.readsFromDepthBuffer=YES;
    return plane;
}

enum { Puffs=5 };

@implementation WorldPipeEffects {
    simd_float4 _frames[WorldPipeMountLimit];
    float _nozzleSide[WorldPipeMountLimit];
    NSUInteger _count;
    BOOL _tall;
    SCNNode *_steam[WorldPipeMountLimit*Puffs];
}

- (instancetype)initWithMounts:(const WorldPipeMount *)mounts count:(NSUInteger)count louvres:(BOOL)louvres {
    if(!mounts || !count || count>WorldPipeMountLimit || !(self=[super init]))return nil;
    _count=count;_tall=louvres;
    _node=[SCNNode node];_node.name=@"Service rack lighting";
    SCNPlane *mist=PipeSprite(YES),*halo=PipeSprite(NO);
    SCNBillboardConstraint *billboard=[SCNBillboardConstraint billboardConstraint];
    simd_float3 centre=0;
    for (NSUInteger i=0;i<count;i++) centre+=mounts[i].origin;
    centre/=(float)count;
    for(NSUInteger i=0;i<count;i++) {
        WorldPipeMount rack=mounts[i];
        _frames[i]=simd_make_float4(rack.origin,rack.yaw);
        SCNNode *group=[SCNNode node];
        group.simdPosition=rack.origin;
        group.simdOrientation=simd_quaternion(rack.yaw,(simd_float3){0,1,0});
        // Paired louvred racks exhaust from the unions facing the aisle.
        simd_float3 axis=simd_act(group.simdOrientation,(simd_float3){1,0,0});
        _nozzleSide[i]=(louvres && simd_dot(centre-rack.origin,axis)>0)?1:-1;
        [_node addChildNode:group];
        SCNNode *glow=[SCNNode nodeWithGeometry:halo];
        glow.simdPosition=louvres?(simd_float3){-.59f,1.85f,.329f}:(simd_float3){0,.922f,.137f};
        glow.simdScale=louvres?(simd_float3){1.85f,2.4f,1}:(simd_float3){2.88f,.86f,1};
        if(!louvres)glow.simdEulerAngles=(simd_float3){-1.08f,0,0};
        glow.opacity=louvres?.32:.27;
        glow.castsShadow=NO;glow.renderingOrder=4;
        [group addChildNode:glow];
        for(unsigned j=0;j<Puffs;j++) {
            SCNNode *p=[SCNNode nodeWithGeometry:mist];
            p.constraints=@[billboard];p.castsShadow=NO;p.renderingOrder=5;
            _steam[i*Puffs+j]=p;
            [group addChildNode:p];
        }
    }
    [self updateAtTime:0];
    return self;
}

- (void)bindMaterial:(SCNMaterial *)m finish:(WorldPipeFinish)finish tint:(simd_float3)tint {
    static const float reflection[]={
        [WorldPipeIron]=.30f,[WorldPipeSteel]=.54f,[WorldPipeChrome]=1.f,
        [WorldPipePaint]=.18f,[WorldPipeLamp]=-1.f
    };
    m.shaderModifiers=@{SCNShaderModifierEntryPointSurface:PipeSurface};
    NSArray *keys=@[@"pipeFrame0",@"pipeFrame1",@"pipeFrame2",@"pipeFrame3"];
    for(unsigned i=0;i<WorldPipeMountLimit;i++)
        [m setValue:[NSValue valueWithSCNVector4:SCNVector4FromFloat4(_frames[i])] forKey:keys[i]];
    [m setValue:[NSValue valueWithSCNVector4:SCNVector4Make(_count,_tall?3.62:.91,0,0)] forKey:@"pipeLayout"];
    [m setValue:[NSValue valueWithSCNVector4:SCNVector4FromFloat4(simd_make_float4(tint,reflection[finish]))] forKey:@"pipeFinish"];
    NSValue *off=[NSValue valueWithSCNVector4:SCNVector4Make(0,0,0,0)];
    [m setValue:off forKey:@"effectPosition"];
    [m setValue:off forKey:@"effectColor"];
}

- (void)updateAtTime:(double)time {
    // A small outward jet loses momentum, rises and curls as it cools.
    float cycle=(float)fmod(time/1.8,4.);
    for(NSUInteger i=0;i<_count;i++) {
        float phase=cycle+i*.37f;
        for(unsigned j=0;j<Puffs;j++) {
            float t=phase+j/(float)Puffs;
            t-=floorf(t);
            float roll=t*5.2f+phase*(float)M_PI_2;
            float size=.13f+.76f*t;
            SCNNode *p=_steam[i*Puffs+j];
            p.simdPosition=(simd_float3){_nozzleSide[i]*(1.135f-.35f*t-.12f*t*sinf(roll)),
                .425f+.61f*t*t+.06f*t*cosf(roll),.375f+.54f*(1-expf(-3*t))};
            p.simdScale=(simd_float3){size*1.17f,size,1};
            p.opacity=(.28f+.10f*sinf(phase*(float)M_PI))*sinf(t*(float)M_PI);
        }
    }
}
@end
