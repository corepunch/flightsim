#import "World.h"
#import <math.h>

// MARK: - Service rack sprites

// The BSP owns all pipe lighting. The short rack has a flat strip of
// inspection slots on its head rail. The tall rack already has a baked lamp.
static SCNPlane *PipePlane(BOOL steam) {
    const unsigned width=steam?64:128, height=steam?64:8;
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,width,height,8,width*4,space,
                                           kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (steam) {
        uint8_t *pixel=CGBitmapContextGetData(ctx);
        for(unsigned j=0;j<height;j++) for(unsigned i=0;i<width;i++,pixel+=4) {
            float x=(i+.5f)*2/width-1,y=(j+.5f)*2/height-1;
            float falloff=fmaxf(0,1-x*x-y*y);
            float curl=sinf(7*y+3*sinf(4*x-2*y));
            float cloud=cosf(9*x+curl*2+3*y)+.55f*sinf(17*y+3*cosf(13*x+y))+.27f*cosf(31*x+7*curl);
            float a=falloff*falloff*fminf(1,fmaxf(0,.60f+.23f*cloud));
            pixel[3]=(uint8_t)lrintf(255*a);
            pixel[0]=pixel[3]*.77f;
            pixel[1]=pixel[3]*.88f;
            pixel[2]=pixel[3];
        }
    } else {
        CGContextClearRect(ctx,CGRectMake(0,0,width,height));
        CGContextSetRGBFillColor(ctx,.34,.64,.79,1);
        for(unsigned i=0;i<width;i+=8)
            CGContextFillRect(ctx,CGRectMake(i+1,1,6,6));
    }
    CGImageRef image=CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    SCNPlane *plane=[SCNPlane planeWithWidth:(steam?1:2) height:(steam?1:.12)];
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
    float _nozzleSide[WorldPipeMountLimit];
    NSUInteger _count;
    SCNNode *_steam[WorldPipeMountLimit*Puffs];
}

- (instancetype)initWithMounts:(const WorldPipeMount *)mounts count:(NSUInteger)count louvres:(BOOL)louvres {
    if(!mounts || !count || count>WorldPipeMountLimit || !(self=[super init]))return nil;
    _count=count;
    _node=[SCNNode node];_node.name=@"Service rack lighting";
    SCNPlane *mist=PipePlane(YES),*slots=louvres?nil:PipePlane(NO);
    SCNBillboardConstraint *billboard=[SCNBillboardConstraint billboardConstraint];
    simd_float3 centre=0;
    for (NSUInteger i=0;i<count;i++) centre+=mounts[i].origin;
    centre/=(float)count;
    for(NSUInteger i=0;i<count;i++) {
        WorldPipeMount rack=mounts[i];
        SCNNode *group=[SCNNode node];
        group.simdPosition=rack.origin;
        group.simdOrientation=simd_quaternion(rack.yaw,(simd_float3){0,1,0});
        // Paired louvred racks exhaust from the unions facing the aisle.
        simd_float3 axis=simd_act(group.simdOrientation,(simd_float3){1,0,0});
        _nozzleSide[i]=(louvres && simd_dot(centre-rack.origin,axis)>0)?1:-1;
        [_node addChildNode:group];
        if (slots) {
            SCNNode *strip=[SCNNode nodeWithGeometry:slots];
            // Keep the decal just above the 0.90 m high, 0.176 m deep rail.
            strip.simdPosition=(simd_float3){0,.902f,.088f};
            strip.simdEulerAngles=(simd_float3){-M_PI_2,0,0};
            strip.castsShadow=NO;strip.renderingOrder=4;
            [group addChildNode:strip];
        }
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

- (void)updateAtTime:(double)time {
    // Each smoke sprite travels at constant velocity, expands and fades.
    float cycle=(float)fmod(time/1.8,1.);
    for(NSUInteger i=0;i<_count;i++) {
        float side=_nozzleSide[i];
        simd_float3 origin={side*1.135f,.425f,.375f};
        for(unsigned j=0;j<Puffs;j++) {
            float t=cycle+i*.37f+j/(float)Puffs;
            t-=floorf(t);
            simd_float3 travel={-side*(.23f+.06f*j),.61f,.54f};
            float size=.13f+.76f*t;
            SCNNode *p=_steam[i*Puffs+j];
            p.simdPosition=origin+travel*t;
            p.simdScale=(simd_float3){size,size,1};
            p.opacity=.32f*fminf(t/.12f,(1-t)/.88f);
        }
    }
}
@end
