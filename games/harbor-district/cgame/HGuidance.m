#import "Harbor.h"
#import "../../../sources/render/ReviewModels.h"
#import "../../../plugins/city/metal/CityMetal.h"
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#define HarborPaint NSColor
#else
#import <UIKit/UIKit.h>
#define HarborPaint UIColor
#endif

static SCNNode *HarborMarker(SCNGeometry *geometry, unsigned rgb) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = [HarborPaint colorWithRed:(rgb >> 16) / 255.0 green:((rgb >> 8) & 255) / 255.0
                                                   blue:(rgb & 255) / 255.0 alpha:1];
    material.specular.contents = HarborPaint.blackColor;
    geometry.firstMaterial = material;
    return [SCNNode nodeWithGeometry:geometry];
}

enum {
    RingSegments=32, PipeSegments=5, EnvelopeCorners=4, CornerSamples=4, EnvelopeRings=4,
    PyramidVertices=5, PyramidIndices=18,
    TorusVertices=RingSegments*PipeSegments, TorusIndices=TorusVertices*6,
    EnvelopeOutline=EnvelopeCorners*CornerSamples, EnvelopeVertices=EnvelopeRings*EnvelopeOutline,
    EnvelopeIndices=(EnvelopeRings-1)*EnvelopeOutline*6+2*(EnvelopeOutline-2)*3,
};

static HVMetalVertex MarkerVertex(simd_float3 p, simd_float3 normal) {
    return (HVMetalVertex){{p.x,p.y,p.z},
        {(int8_t)lrintf(127*normal.x),(int8_t)lrintf(127*normal.y),(int8_t)lrintf(127*normal.z),0},
        {0,0},{255,255,255,255}};
}

static void MarkerPyramid(HVMetalVertex *vertices, uint16_t *indices) {
    const simd_float3 positions[PyramidVertices]={
        {-.17f,0,-.17f},{.17f,0,-.17f},{.17f,0,.17f},{-.17f,0,.17f},{0,.37f,0},
    };
    const uint16_t faces[PyramidIndices]={0,1,2, 0,2,3, 0,4,1, 1,4,2, 2,4,3, 3,4,0};
    for (NSUInteger i=0;i<PyramidVertices;i++) vertices[i]=MarkerVertex(positions[i],(simd_float3){0,1,0});
    memcpy(indices,faces,sizeof faces);
}

static void MarkerTorus(HVMetalVertex *vertices, uint16_t *indices, uint16_t base) {
    const float ringRadius=2.15f,pipeRadius=.055f;
    for (unsigned ring=0;ring<RingSegments;ring++) {
        float u=2*(float)M_PI*ring/RingSegments;
        simd_float3 radial={cosf(u),0,sinf(u)};
        for (unsigned pipe=0;pipe<PipeSegments;pipe++) {
            float v=2*(float)M_PI*pipe/PipeSegments;
            simd_float3 normal=radial*cosf(v)+(simd_float3){0,sinf(v),0};
            unsigned i=ring*PipeSegments+pipe, j=ring*PipeSegments+(pipe+1)%PipeSegments;
            unsigned next=((ring+1)%RingSegments)*PipeSegments;
            unsigned k=next+(pipe+1)%PipeSegments, l=next+pipe;
            vertices[i]=MarkerVertex(radial*ringRadius+normal*pipeRadius,normal);
            uint16_t face[]={base+i,base+j,base+k,base+i,base+k,base+l};
            memcpy(indices+6*i,face,sizeof face);
        }
    }
}

static void MarkerEnvelope(HVMetalVertex *vertices, uint16_t *indices, uint16_t base) {
    const float halfWidth=.135f,halfHeight=.075f,halfDepth=.012f,chamfer=.008f;
    const float frontRadius=.002f;
    const float depths[]={-halfDepth,-halfDepth+chamfer,halfDepth-chamfer,halfDepth};
    const float radii[]={frontRadius,chamfer,chamfer,frontRadius};
    const simd_float2 corners[EnvelopeCorners]={{1,1},{-1,1},{-1,-1},{1,-1}};
    for (unsigned ring=0;ring<EnvelopeRings;ring++) {
        for (unsigned corner=0;corner<EnvelopeCorners;corner++) {
            simd_float2 center=corners[corner]*(simd_float2){halfWidth-chamfer,halfHeight-chamfer};
            for (unsigned sample=0;sample<CornerSamples;sample++) {
                float fraction=(float)sample/(CornerSamples-1);
                float angle=(float)M_PI_2*(corner+fraction);
                simd_float2 outward={cosf(angle),sinf(angle)};
                simd_float2 xy=center+outward*radii[ring];
                simd_float3 normal=ring==0 ? (simd_float3){0,0,-1} : ring==EnvelopeRings-1 ?
                    (simd_float3){0,0,1} : simd_make_float3(outward,0);
                unsigned vertex=ring*EnvelopeOutline+corner*CornerSamples+sample;
                vertices[vertex]=MarkerVertex(simd_make_float3(xy,depths[ring]),normal);
            }
        }
    }
    for (unsigned ring=0;ring<EnvelopeRings-1;ring++) {
        unsigned back=base+ring*EnvelopeOutline, front=back+EnvelopeOutline;
        for (unsigned i=0;i<EnvelopeOutline;i++) {
            unsigned j=(i+1)%EnvelopeOutline;
            uint16_t face[]={back+i,back+j,front+j,back+i,front+j,front+i};
            memcpy(indices,face,sizeof face);
            indices+=6;
        }
    }
    unsigned front=base+(EnvelopeRings-1)*EnvelopeOutline;
    for (unsigned i=1;i<EnvelopeOutline-1;i++) {
        uint16_t caps[]={base,base+i+1,base+i,front,front+i,front+i+1};
        memcpy(indices,caps,sizeof caps);
        indices+=6;
    }
}

static float MarkerLinear(float channel) {
    return channel<=.04045f ? channel/12.92f : powf((channel+.055f)/1.055f,2.4f);
}

static LCActorSurface MarkerSurface(simd_float3 rgb, uint32_t flags) {
    return (LCActorSurface){.tint={MarkerLinear(rgb.x),MarkerLinear(rgb.y),MarkerLinear(rgb.z),1},
        .params={0,1,0,0},.flags=flags};
}

@implementation HGuidance {
    SCNNode *_camera, *_objective, *_zone;
    NSData *_markerVertices, *_markerIndices;
    LCActorSurface _objectiveSurface, _zoneSurface, _envelopeSurface;
    simd_float4x4 _pose, _objectivePose, _zonePose;
    float _verticalFOV;
    BOOL _hasActor, _hasZone;
    float _time;
}

- (instancetype)initWithCamera:(SCNNode *)camera parent:(SCNNode *)parent {
    if (!(self = [super init])) return nil;
    _pose=matrix_identity_float4x4;
    _verticalFOV=57;
    _camera = camera;
    SCNCamera *lens = [SCNCamera camera];
    lens.zNear = .1;
    lens.zFar = 900;
    lens.wantsHDR = NO;
    lens.wantsExposureAdaptation = NO;
    lens.bloomIntensity = 0;
    lens.projectionDirection = SCNCameraProjectionDirectionVertical;
    lens.fieldOfView = 57;
    camera.camera = lens;

    if (HReviewSkip(HReviewActors)) {
        _objective=[SCNNode node];_zone=[SCNNode node];
        [parent addChildNode:_objective];[parent addChildNode:_zone];
        return self;
    }
    _objective = HarborMarker([SCNPyramid pyramidWithWidth:.34 height:.37 length:.34], 0xFFE082);
    [parent addChildNode:_objective];
    SCNTorus *ring = [SCNTorus torusWithRingRadius:2.15 pipeRadius:.055];
    ring.ringSegmentCount = 32;
    ring.pipeSegmentCount = 5;
    _zone = HarborMarker(ring, 0x5DFAE3);
    [parent addChildNode:_zone];
    return self;
}

- (instancetype)initWithMetal {
    if (!(self=[super init])) return nil;
    _pose=matrix_identity_float4x4;
    _verticalFOV=57;
    if (HReviewSkip(HReviewActors)) return self;
    NSMutableData *vertices=[NSMutableData dataWithLength:(PyramidVertices+TorusVertices+EnvelopeVertices)*sizeof(HVMetalVertex)];
    NSMutableData *indices=[NSMutableData dataWithLength:(PyramidIndices+TorusIndices+EnvelopeIndices)*sizeof(uint16_t)];
    HVMetalVertex *v=vertices.mutableBytes;
    uint16_t *i=indices.mutableBytes;
    MarkerPyramid(v,i);
    MarkerTorus(v+PyramidVertices,i+PyramidIndices,PyramidVertices);
    MarkerEnvelope(v+PyramidVertices+TorusVertices,i+PyramidIndices+TorusIndices,PyramidVertices+TorusVertices);
    _markerVertices=vertices;
    _markerIndices=indices;
    _objectiveSurface=MarkerSurface((simd_float3){1,224.f/255,130.f/255},LCActorUnlit);
    _zoneSurface=MarkerSurface((simd_float3){93.f/255,250.f/255,227.f/255},LCActorUnlit);
    _envelopeSurface=MarkerSurface((simd_float3){1,.78f,.36f},0);
    return self;
}

- (simd_float4x4)pose { return _camera ? _camera.simdWorldTransform : _pose; }
- (float)verticalFOV { return _camera ? (float)_camera.camera.fieldOfView : _verticalFOV; }

- (void)aimFrom:(simd_float3)eye target:(simd_float3)target floor:(float)floor fieldOfView:(float)fov {
    // Direct pose keeps photo objectives aligned with the camera's view cone.
    eye.y = fmaxf(floor + .27f, eye.y);
    if (_camera) {
        _camera.camera.fieldOfView=fov;
        _camera.simdPosition=eye;
        [_camera simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
        return;
    }
    _verticalFOV=fov;
    _pose.columns[3]=simd_make_float4(eye,1);
    simd_float3 delta=eye-target;
    if (simd_length_squared(delta)==0) return;
    simd_float3 back=simd_normalize(delta);
    simd_float3 right={back.z,0,-back.x};
    if (simd_length_squared(right)<=1e-12f) right=simd_cross(back,(simd_float3){1,0,0});
    right=simd_normalize(right);
    _pose.columns[0]=simd_make_float4(right,0);
    _pose.columns[1]=simd_make_float4(simd_cross(back,right),0);
    _pose.columns[2]=simd_make_float4(back,0);
}

- (void)updateMarkers:(float)dt actor:(simd_float3)actor hasActor:(BOOL)hasActor
                 zone:(simd_float3)zone hasZone:(BOOL)hasZone {
    _time += dt;
    _hasActor=hasActor;
    _hasZone=hasZone;
    _objective.hidden = !hasActor;
    _zone.hidden = !hasZone;
    if (hasActor) {
        actor.y += 2.48f + .13f * sinf(_time * 4);
        simd_quatf orientation=simd_mul(simd_quaternion(_time*1.65f,(simd_float3){0,1,0}),
                                       simd_quaternion((float)M_PI,(simd_float3){1,0,0}));
        if (_objective) {
            _objective.simdPosition=actor;
            _objective.simdOrientation=orientation;
        } else {
            _objectivePose=simd_matrix4x4(orientation);
            _objectivePose.columns[3]=simd_make_float4(actor,1);
        }
    }
    if (hasZone) {
        zone.y += .075f;
        if (_zone) _zone.simdPosition=zone;
        else {
            _zonePose=matrix_identity_float4x4;
            _zonePose.columns[3]=simd_make_float4(zone,1);
        }
    }
}
- (void)submitMarkers:(LCActorBatch *)batch envelope:(const simd_float3 *)point {
    if (!_markerVertices) return;
    LCActorMaps maps={0};
    if (_hasActor && [batch visible:_objectivePose.columns[3].xyz radius:.38f])
        [batch submit:_markerVertices skin:nil indices:_markerIndices range:NSMakeRange(0,PyramidIndices)
            transform:_objectivePose surface:_objectiveSurface maps:maps receiver:0];
    if (_hasZone && [batch visible:_zonePose.columns[3].xyz radius:2.21f])
        [batch submit:_markerVertices skin:nil indices:_markerIndices range:NSMakeRange(PyramidIndices,TorusIndices)
            transform:_zonePose surface:_zoneSurface maps:maps receiver:0];
    if (point && [batch visible:*point radius:.16f]) {
        simd_float4x4 transform=matrix_identity_float4x4;
        transform.columns[3]=simd_make_float4(*point,1);
        [batch submit:_markerVertices skin:nil indices:_markerIndices range:NSMakeRange(PyramidIndices+TorusIndices,EnvelopeIndices)
            transform:transform surface:_envelopeSurface maps:maps receiver:0];
    }
}
@end
