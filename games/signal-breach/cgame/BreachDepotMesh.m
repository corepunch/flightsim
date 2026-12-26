#import "BreachDepotMesh.h"
#import "../../../plugins/bsp/render/BSPGeometry.h"
#import "../../../plugins/mesh/Mesh.h"
#import "Shared.h"

typedef struct {
    simd_float3 position, normal;
    simd_float2 uv, lightmap;
} DepotVertex;

@implementation DepotBatch {
    NSMutableData *_vertices, *_indices;
    NSUInteger _bakedChartIndex;
    BOOL _deckTrimTop;
}
@synthesize bakedCharts=_bakedCharts;
- (instancetype)init {
    if ((self = [super init])) {
        _vertices = [NSMutableData data];
        _indices = [NSMutableData data];
    }
    return self;
}
- (void)setBakedCharts:(NSArray<NSArray<NSNumber *> *> *)charts {
    _bakedCharts=[charts copy];
    _bakedChartIndex=0;
}

- (simd_float4)takeBakedChart {
    const NSUInteger index=MIN(_bakedChartIndex,_bakedCharts.count-1);
    ++_bakedChartIndex;
    NSArray *r=_bakedCharts[index];
    return (simd_float4){[r[0] floatValue],[r[1] floatValue],[r[2] floatValue],[r[3] floatValue]};
}

static simd_float2 ChartCorner(simd_float4 chart, int i) {
    return (simd_float2){ (i==1 || i==2) ? chart.z : chart.x, i<2 ? chart.w : chart.y };
}

- (void)quad:(const simd_float3[4])p textureCoordinates:(const simd_float2[4])uv {
    const simd_float3 n = simd_normalize(simd_cross(p[1]-p[0],p[3]-p[0]));
    const uint32_t first = (uint32_t)(_vertices.length / sizeof(DepotVertex));
    const simd_float4 chart=self.bakedCharts.count ? [self takeBakedChart] : (simd_float4){0,1,0,1};
    for (int i=0; i<4; i++) {
        const DepotVertex v={p[i],n,uv[i],ChartCorner(chart,i)};
        [_vertices appendBytes:&v length:sizeof v];
    }
    const uint32_t indices[] = {first,first+1,first+2,first,first+2,first+3};
    [_indices appendBytes:indices length:sizeof indices];
}

// Service pipes all lie in the wall plane. A constant first axis means the UV
// seam faces the wall and doesn't spin across elbows.
- (void)pipeThrough:(const simd_float3 *)p tangents:(const simd_float3 *)t
              count:(int)count radius:(float)radius {
    enum { Sides=8, Ring=Sides+1 };
    const uint32_t first = (uint32_t)(_vertices.length / sizeof(DepotVertex));
    const simd_float3 back={-1,0,0};
    float length=0;
    const simd_float4 chart=self.bakedCharts.count ? [self takeBakedChart] : (simd_float4){0,1,0,1};
    for (int i=0; i<count; i++) {
        if (i) length+=simd_distance(p[i],p[i-1]);
        const simd_float3 second=simd_cross(t[i],back);
        for (int j=0; j<Ring; j++) {
            const float a=2*M_PI*(j%Sides)/Sides;
            const simd_float3 n=back*cosf(a)+second*sinf(a);
            const DepotVertex v={p[i]+radius*n,n,{(float)j/Sides,length*.75f},chart.xy};
            [_vertices appendBytes:&v length:sizeof v];
        }
        if (!i) continue;
        for (int j=0; j<Sides; j++) {
            const uint32_t a=first+(i-1)*Ring+j, b=a+1, c=a+Ring, d=c+1;
            const uint32_t indices[] = {a,b,c,b,d,c};
            [_indices appendBytes:indices length:sizeof indices];
        }
    }
}

// Project on an orthonormal basis in the face plane. Slopes keep the same density
// as horizontal slabs. Convex faces keep a single chart across the triangle fan.
- (void)face:(const simd_float3 *)p count:(int)count tangent:(simd_float3)u
       uShift:(float)shift {
    const simd_float3 n = simd_normalize(simd_cross(p[1]-p[0], p[count-1]-p[0]));
    u = simd_normalize(u);
    const simd_float3 v = simd_cross(n,u);
    const float tile = (float)DepotTilePixels / DepotTexelsPerMeter;
    const uint32_t first = (uint32_t)(_vertices.length / sizeof(DepotVertex));
    const simd_float4 chart=self.bakedCharts.count ? [self takeBakedChart] : (simd_float4){0,1,0,1};
    for (int i=0; i<count; i++) {
        const simd_float2 meters = {simd_dot(p[i],u) + shift, simd_dot(p[i],v)};
        DepotVertex vertex = {p[i],n,meters/tile,ChartCorner(chart,i)};
        if (self.fitsTextureToBoxFaces) {
            const simd_float2 quadUV[]={{0,1},{1,1},{1,0},{0,0}};
            vertex.uv=quadUV[i];
            if (self.mirrorRearFace) {
                if (n.z<-.9f) vertex.uv.x=1-vertex.uv.x;
                if (fabsf(n.z)<.1f) vertex.uv=(simd_float2){.016f,.5f};
            }
        }
        if (_deckTrimTop) {
            simd_float4 layout=self.deckTrimChart;
            const BOOL alongX=layout.x==0;
            const float length=alongX ? p[i].x : p[i].z;
            const float across=((alongX ? p[i].z : p[i].x)-layout.z)/layout.w;
            vertex.uv=(simd_float2){length/layout.y,alongX ? across : 1-across};
        }
        [_vertices appendBytes:&vertex length:sizeof vertex];
    }
    for (int i=1; i<count-1; i++) {
        const uint32_t tri[] = {first, first+i, first+i+1};
        [_indices appendBytes:tri length:sizeof tri];
    }
}
- (void)boxAt:(simd_float3)p size:(simd_float3)size {
    [self boxAt:p size:size rotation:simd_quaternion(0, simd_make_float3(0,1,0))];
}
- (void)boxAt:(simd_float3)p size:(simd_float3)size rotation:(simd_quatf)rotation {
    const simd_float3 h = size * .5f;
    const simd_float3 x = simd_act(rotation, simd_make_float3(h.x,0,0));
    const simd_float3 y = simd_act(rotation, simd_make_float3(0,h.y,0));
    const simd_float3 z = simd_act(rotation, simd_make_float3(0,0,h.z));
    const simd_float3 offsets[] = {x,-x,y,-y,z,-z};
    const simd_float3 us[] = {-z,z,x,x,x,-x}, vs[] = {y,y,-z,z,y,y};
    for (int i=0; i<6; i++) {
        const simd_float3 center=p+offsets[i], u=us[i], v=vs[i];
        const simd_float3 points[] = {center-u-v,center+u-v,center+u+v,center-u+v};
        _deckTrimTop=i==2 && self.deckTrimChart.y>0;
        [self face:points count:4 tangent:u uShift:0];
    }
    _deckTrimTop=NO;
}

// Unroll the perimeter by chord length so adjacent panels share a continuous tile.
- (void)bandFrom:(const simd_float3 *)bottom to:(const simd_float3 *)top count:(int)count {
    float run = bottom[0].x + bottom[0].z;
    for (int i=0; i<count; i++) {
        const int j=(i+1)%count;
        const simd_float3 side=bottom[j]-bottom[i], u=simd_normalize(side);
        const simd_float3 quad[]={bottom[i],bottom[j],top[j],top[i]};
        [self face:quad count:4 tangent:u uShift:run-simd_dot(bottom[i],u)];
        run += simd_length(side);
    }
}
- (void)drumAt:(simd_float3)p radius:(float)r height:(float)h {
    enum { sides=DepotDrumSides };
    simd_float3 bottom[sides], top[sides], underside[sides];
    for (int i=0; i<sides; i++) {
        const float angle = 2*M_PI*i/sides;
        top[i]=p+simd_make_float3(r*cosf(angle), h*.5f, -r*sinf(angle));
        underside[sides-1-i]=bottom[i]=top[i]-simd_make_float3(0,h,0);
    }
    [self bandFrom:bottom to:top count:sides];
    [self face:top count:sides tangent:simd_make_float3(1,0,0) uShift:0];
    [self face:underside count:sides tangent:simd_make_float3(1,0,0) uShift:0];
}

- (SCNNode *)nodeWithMaterial:(SCNMaterial *)material {
    const NSUInteger stride = sizeof(DepotVertex);
    NSArray *sources = @[
        MeshFloatSource(_vertices, SCNGeometrySourceSemanticVertex, 3, offsetof(DepotVertex, position), stride),
        MeshFloatSource(_vertices, SCNGeometrySourceSemanticNormal, 3, offsetof(DepotVertex, normal), stride),
        MeshFloatSource(_vertices, SCNGeometrySourceSemanticTexcoord, 2, offsetof(DepotVertex, uv), stride),
        MeshFloatSource(_vertices, SCNGeometrySourceSemanticTexcoord, 2, offsetof(DepotVertex, lightmap), stride),
    ];
    SCNGeometry *mesh = [SCNGeometry geometryWithSources:sources elements:@[MeshTriangleElement(_indices)]];
    mesh.firstMaterial=material;
    return [SCNNode nodeWithGeometry:mesh];
}
@end

// MARK: - Vertex-lit equipment

// Interleaved little-endian floats from cold_return_props.py. Avoid simd_float3
// padding so SceneKit can use the decoded bytes directly.
typedef struct {
    float position[3], normal[3], uv[2], color[3];
} DepotPropVertex;

static BOOL DepotPatchSpans(NSString *encoded, NSMutableData *vertices, NSMutableData *indices) {
    const NSUInteger stride=sizeof(DepotPropVertex);
    if (!encoded.length || encoded.length>512*1024) return NO;
    NSData *controls=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
    NSUInteger spans=controls.length/(9*stride);
    if (!spans || controls.length%(9*stride) || vertices.length/stride+spans*BSPQ3VertexCount>UINT16_MAX) return NO;
    const float *values=controls.bytes;
    for (NSUInteger i=0;i<controls.length/sizeof(float);i++)
        if (!isfinite(values[i]) || fabsf(values[i])>1024) return NO;
    const DepotPropVertex *src=controls.bytes;
    for (NSUInteger span=0;span<spans;span++) {
        BSPVertex control[3][3]={0}, grid[BSPQ3VertexCount];
        uint32_t tris[BSPQ3IndexCount];
        for (int v=0;v<3;v++) for (int u=0;u<3;u++,src++) {
            BSPVertex *p=&control[v][u];
            memcpy(&p->position,src->position,sizeof src->position);
            memcpy(&p->normal,src->normal,sizeof src->normal);
            memcpy(&p->diffuse,src->uv,sizeof src->uv);
            memcpy(&p->color,src->color,sizeof src->color);
            p->color.w=1;
        }
        BSPQ3Patch(control,(uint32_t)(vertices.length/stride),grid,tris);
        for (int j=0;j<BSPQ3VertexCount;j++) {
            DepotPropVertex dst;
            memcpy(dst.position,&grid[j].position,sizeof dst.position);
            memcpy(dst.normal,&grid[j].normal,sizeof dst.normal);
            memcpy(dst.uv,&grid[j].diffuse,sizeof dst.uv);
            memcpy(dst.color,&grid[j].color,sizeof dst.color);
            [vertices appendBytes:&dst length:stride];
        }
        uint16_t compact[BSPQ3IndexCount];
        for (int j=0;j<BSPQ3IndexCount;j++) compact[j]=(uint16_t)tris[j];
        [indices appendBytes:compact length:sizeof compact];
    }
    return YES;
}

static SCNGeometry *DepotLitGeometry(NSData *vertices, NSData *indices) {
    const NSUInteger stride=sizeof(DepotPropVertex);
    NSArray *sources=@[
        MeshFloatSource(vertices,SCNGeometrySourceSemanticVertex,3,offsetof(DepotPropVertex,position),stride),
        MeshFloatSource(vertices,SCNGeometrySourceSemanticNormal,3,offsetof(DepotPropVertex,normal),stride),
        MeshFloatSource(vertices,SCNGeometrySourceSemanticTexcoord,2,offsetof(DepotPropVertex,uv),stride),
        MeshFloatSource(vertices,SCNGeometrySourceSemanticColor,3,offsetof(DepotPropVertex,color),stride)
    ];
    return [SCNGeometry geometryWithSources:sources elements:@[MeshTriangleElement16(indices)]];
}

SCNGeometry *DepotCurveGeometry(NSString *encoded) {
    NSMutableData *vertices=[NSMutableData data], *indices=[NSMutableData data];
    if (!DepotPatchSpans(encoded,vertices,indices)) return nil;
    return DepotLitGeometry(vertices,indices);
}

SCNGeometry *DepotPropGeometry(NSDictionary *batch) {
    NSString *v=JSONString(batch,@"vertices"), *i=JSONString(batch,@"indices");
    const NSUInteger stride=sizeof(DepotPropVertex);
    if (!v.length || v.length>4*1024*1024 || !i.length || i.length>1024*1024) return nil;
    NSData *vertices=[[NSData alloc] initWithBase64EncodedString:v options:0];
    NSData *indices=[[NSData alloc] initWithBase64EncodedString:i options:0];
    NSUInteger count=vertices.length/stride;
    if (!count || count>UINT16_MAX || vertices.length%stride ||
        !indices.length || indices.length%(3*sizeof(uint16_t))) return nil;
    const uint16_t *index=indices.bytes;
    for (NSUInteger j=0;j<indices.length/sizeof(uint16_t);++j)
        if (index[j]>=count) return nil;
    const float *data=vertices.bytes;
    for (NSUInteger j=0;j<vertices.length/sizeof(float);++j)
        if (!isfinite(data[j]) || fabsf(data[j])>1024) return nil;
    if (batch[@"patchDef2"]) {
        NSMutableData *expanded=[vertices mutableCopy], *triangles=[indices mutableCopy];
        if (!DepotPatchSpans(JSONString(batch,@"patchDef2"),expanded,triangles)) return nil;
        vertices=expanded;
        indices=triangles;
    }
    return DepotLitGeometry(vertices,indices);
}
