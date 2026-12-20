#import "BreachDepotMesh.h"

simd_float3 DepotCurvePoint(DepotQuadratic curve, float t) {
    simd_float3 a=simd_mix(curve.points[0],curve.points[1],t);
    simd_float3 b=simd_mix(curve.points[1],curve.points[2],t);
    return simd_mix(a,b,t);
}

DepotQuadratic DepotCurveMoved(DepotQuadratic curve, simd_float3 offset) {
    for (int i=0;i<3;i++) curve.points[i]+=offset;
    return curve;
}

typedef struct {
    simd_float3 position, normal;
    simd_float2 uv, wear;
} DepotVertex;

@implementation DepotBatch {
    NSMutableData *_vertices, *_indices;
    NSMutableArray *_solidFaces;
    simd_float3 _signTop;
    simd_float2 _signSize;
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
- (void)finishSolid {
    if (_solidFaces.count) self.recordSolid(_solidFaces);
    _solidFaces=nil;
}
- (BOOL)empty { return _vertices.length == 0; }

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
       uShift:(float)shift upperEdge:(int)edge {
    [self face:p count:count tangent:u uShift:shift upperEdge:edge wearAlong:u];
}
- (void)face:(const simd_float3 *)p count:(int)count tangent:(simd_float3)u
       uShift:(float)shift upperEdge:(int)edge wearAlong:(simd_float3)along {
    const simd_float3 n = simd_normalize(simd_cross(p[1]-p[0], p[count-1]-p[0]));
    u = simd_normalize(u);
    const simd_float3 v = simd_cross(n,u);
    along = simd_normalize(along);
    const simd_float3 inward = simd_cross(n,along);
    const float tile = (float)DepotTilePixels / DepotTexelsPerMeter;
    const float strip = (float)DepotWearPixels / DepotTexelsPerMeter;
    float wearRepeat = tile, wearShift = shift;
    if (self.railWearRepeatMeters > 0 && edge >= 0) {
        wearRepeat = self.railWearRepeatMeters;
        // Both faces of a rim share its direction and phase. Parallel rims
        // sample different parts of the strip, even across adjacent modules.
        if (simd_dot(along, simd_make_float3(1,1.3f,1.7f)) < 0) along = -along;
        const simd_float3 anchor = p[edge] - along * simd_dot(p[edge],along);
        wearShift = simd_dot(anchor,simd_make_float3(7.23f,3.51f,5.87f));
    }
    const uint32_t first = (uint32_t)(_vertices.length / sizeof(DepotVertex));
    NSMutableArray *face=self.recordSolid ? [NSMutableArray arrayWithCapacity:count] : nil;
    const simd_float4 chart=self.bakedCharts.count ? [self takeBakedChart] : (simd_float4){0,1,0,1};
    for (int i=0; i<count; i++) {
        const simd_float2 meters = {simd_dot(p[i],u) + shift, simd_dot(p[i],v)};
        const float distance = edge < 0 ? strip : fabsf(simd_dot(p[i]-p[edge],inward));
        DepotVertex vertex = {p[i], n, meters/tile,
            {(simd_dot(p[i],along)+wearShift)/wearRepeat, .5f + distance/strip}};
        if (self.bakedCharts.count) vertex.wear=ChartCorner(chart,i);
        if (self.fitsTextureToBoxFaces) {
            const simd_float2 quadUV[]={{0,1},{1,1},{1,0},{0,0}};
            vertex.uv=quadUV[i];
        }
        if (_deckTrimTop) {
            simd_float4 layout=self.deckTrimChart;
            const BOOL alongX=layout.x==0;
            const float length=alongX ? p[i].x : p[i].z;
            const float across=((alongX ? p[i].z : p[i].x)-layout.z)/layout.w;
            vertex.uv=(simd_float2){length/layout.y,alongX ? across : 1-across};
        }
        if (_signSize.x>0)
            vertex.uv=simd_make_float2(.5f+(p[i].x-_signTop.x)/_signSize.x,.5f+(p[i].z-_signTop.z)/_signSize.y);
        if (face) [face addObject:@[@(p[i].x),@(-p[i].z),@(p[i].y),@(vertex.uv.x),@(vertex.uv.y),
                                     @(vertex.wear.x),@(vertex.wear.y)]];
        [_vertices appendBytes:&vertex length:sizeof vertex];
    }
    if (face) { if (!_solidFaces) _solidFaces=[NSMutableArray array]; [_solidFaces addObject:face]; }
    for (int i=1; i<count-1; i++) {
        const uint32_t tri[] = {first, first+i, first+i+1};
        [_indices appendBytes:tri length:sizeof tri];
    }
}
// Split the top at its medial axis. Each fragment samples the distance to its
// nearest real edge while the diffuse map stays continuous across the splits.
- (void)boxTop:(const simd_float3 *)p u:(simd_float3)u v:(simd_float3)v {
    const float hu=simd_length(u), hv=simd_length(v), inset=fminf(hu,hv);
    const simd_float3 center=(p[0]+p[2])*.5f;
    const simd_float3 a=(hu-inset)*simd_normalize(u), b=(hv-inset)*simd_normalize(v);
    const simd_float3 ridge[]={center-a-b,center+a-b,center+a+b,center-a+b};
    for (int i=0; i<4; i++) {
        const int j=(i+1)%4;
        const simd_float3 strip[]={p[i],p[j],ridge[j],ridge[i]};
        const int count=simd_distance_squared(ridge[i],ridge[j]) < 1e-10f ? 3 : 4;
        [self face:strip count:count tangent:u uShift:0 upperEdge:0 wearAlong:p[j]-p[i]];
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
        if (i==2 && self.wearsAtEdges) [self boxTop:points u:u v:v];
        else [self face:points count:4 tangent:u uShift:0 upperEdge:(i==2 || i==3) ? -1 : 2];
    }
    _deckTrimTop=NO;
    [self finishSolid];
}

- (void)signAt:(simd_float3)top width:(float)width depth:(float)depth {
    _signTop=top;
    _signSize=simd_make_float2(width,depth);
    [self boxAt:top-simd_make_float3(0,.015f,0) size:simd_make_float3(width,.03f,depth)];
    _signSize=0;
}

// Unroll the perimeter by chord length so adjacent panels share a continuous tile.
- (void)bandFrom:(const simd_float3 *)bottom to:(const simd_float3 *)top count:(int)count {
    float run = bottom[0].x + bottom[0].z;
    for (int i=0; i<count; i++) {
        const int j=(i+1)%count;
        const simd_float3 side=bottom[j]-bottom[i], u=simd_normalize(side);
        const simd_float3 quad[]={bottom[i],bottom[j],top[j],top[i]};
        [self face:quad count:4 tangent:u uShift:run-simd_dot(bottom[i],u) upperEdge:2];
        run += simd_length(side);
    }
}
- (void)drumAt:(simd_float3)p radius:(float)r height:(float)h {
    enum { sides=24 };
    simd_float3 bottom[sides], top[sides], underside[sides];
    for (int i=0; i<sides; i++) {
        const float angle = 2*M_PI*i/sides;
        top[i]=p+simd_make_float3(r*cosf(angle), h*.5f, -r*sinf(angle));
        underside[sides-1-i]=bottom[i]=top[i]-simd_make_float3(0,h,0);
    }
    [self bandFrom:bottom to:top count:sides];
    [self face:top count:sides tangent:simd_make_float3(1,0,0) uShift:0 upperEdge:-1];
    [self face:underside count:sides tangent:simd_make_float3(1,0,0) uShift:0 upperEdge:-1];
    [self finishSolid];
}

- (void)emitSweepFace:(const simd_float3[4])p center:(simd_float3)center
                  run:(float)run followsCurve:(BOOL)followsCurve {
    const simd_float3 tangent=simd_normalize(p[1]-p[0]);
    const BOOL outward=simd_dot(simd_cross(p[1]-p[0],p[3]-p[0]),p[0]-center)>0;
    const simd_float3 reverse[]={p[1],p[0],p[3],p[2]};
    [self face:outward?p:reverse count:4 tangent:tangent
         uShift:run-simd_dot(p[0],tangent) upperEdge:followsCurve?2:-1];
}

- (void)recordPatchBetween:(DepotQuadratic)a and:(DepotQuadratic)b center:(simd_float3)center {
    const simd_float3 along=a.points[2]-a.points[0], across=b.points[1]-a.points[1];
    if (simd_dot(simd_cross(along,across),DepotCurvePoint(a,.5f)+across*.5f-center)<0) {
        DepotQuadratic swap=a; a=b; b=swap;
    }
    const float tile=(float)DepotTilePixels/DepotTexelsPerMeter;
    const float halfLength=simd_distance(DepotCurvePoint(a,0),DepotCurvePoint(a,.5f));
    const float length=halfLength+simd_distance(DepotCurvePoint(a,.5f),DepotCurvePoint(a,1));
    NSMutableArray *rows=[NSMutableArray arrayWithCapacity:3];
    for (int row=0;row<3;row++) {
        NSMutableArray *points=[NSMutableArray arrayWithCapacity:3];
        for (int col=0;col<3;col++) {
            simd_float3 p=simd_mix(a.points[col],b.points[col],row*.5f);
            float s=(col==0?0:col==1?halfLength:length)/tile;
            float t=simd_length(across)*row*.5f/tile;
            [points addObject:@[@(p.x),@(-p.z),@(p.y),@(s),@(t)]];
        }
        [rows addObject:points];
    }
    self.recordPatch(rows);
}

- (void)sweepSection:(const DepotQuadratic[4])paths segments:(int)segments {
    if (self.recordPatch) {
        simd_float3 center=0;
        for (int i=0;i<4;i++) center+=DepotCurvePoint(paths[i],.5f)*.25f;
        for (int j=0;j<4;j++) [self recordPatchBetween:paths[j] and:paths[(j+1)%4] center:center];
        // A straight quadratic patch closes each end using the same limiting corners.
        for (int end=0;end<=2;end+=2) {
            simd_float3 a=paths[0].points[end],b=paths[1].points[end];
            simd_float3 c=paths[3].points[end],d=paths[2].points[end];
            [self recordPatchBetween:(DepotQuadratic){{a,(a+b)*.5f,b}}
                                 and:(DepotQuadratic){{c,(c+d)*.5f,d}} center:center];
        }
        return;
    }
    // The existing baked BSP and live fallback consume the same closed convex slices.
    float runs[4]={0};
    for (int i=0;i<segments;i++) {
        simd_float3 a[4],b[4],center=0;
        for (int j=0;j<4;j++) {
            a[j]=DepotCurvePoint(paths[j],(float)i/segments);
            b[j]=DepotCurvePoint(paths[j],(float)(i+1)/segments);
            center+=(a[j]+b[j])*.125f;
        }
        for (int j=0;j<4;j++) {
            int k=(j+1)%4;
            const simd_float3 quad[]={a[j],b[j],b[k],a[k]};
            [self emitSweepFace:quad center:center run:runs[j] followsCurve:YES];
            runs[j]+=simd_distance(a[j],b[j]);
        }
        [self emitSweepFace:a center:center run:0 followsCurve:NO];
        [self emitSweepFace:b center:center run:0 followsCurve:NO];
        [self finishSolid];
    }
}
- (void)housingAt:(simd_float3)p size:(simd_float3)s corner:(float)c shoulder:(float)lip {
    const float w=s.x*.5f, d=s.z*.5f;
    const simd_float2 ring[]={{w,d-c},{w,-d+c},{w-c,-d},{-w+c,-d},
                              {-w,-d+c},{-w,d-c},{-w+c,d},{w-c,d}};
    simd_float3 base[8], rim[8], cap[8];
    for (int i=0; i<8; i++) {
        const simd_float2 q=ring[i];
        base[i]=p+simd_make_float3(q.x,0,q.y);
        rim[i]=base[i]+simd_make_float3(0,s.y-lip,0);
        // Parallel offsets keep the facets planar through the sloped shoulder.
        cap[i]=rim[i]+simd_make_float3(-copysignf(lip,q.x),lip,-copysignf(lip,q.y));
    }
    [self bandFrom:base to:rim count:8];
    [self bandFrom:rim to:cap count:8];
    [self face:cap count:8 tangent:simd_make_float3(1,0,0) uShift:0 upperEdge:-1];
    simd_float3 underside[8];
    for (int i=0;i<8;i++) underside[i]=base[7-i];
    [self face:underside count:8 tangent:simd_make_float3(1,0,0) uShift:0 upperEdge:-1];
    [self finishSolid];
}
- (SCNNode *)nodeWithMaterial:(SCNMaterial *)material {
    NSInteger count=_vertices.length/sizeof(DepotVertex);
    SCNGeometrySource *(^source)(SCNGeometrySourceSemantic, NSUInteger, NSInteger) =
    ^SCNGeometrySource *(SCNGeometrySourceSemantic semantic, NSUInteger offset, NSInteger components) {
        return [SCNGeometrySource geometrySourceWithData:_vertices semantic:semantic vectorCount:count
            floatComponents:YES componentsPerVector:components bytesPerComponent:sizeof(float)
            dataOffset:offset dataStride:sizeof(DepotVertex)];
    };
    SCNGeometryElement *triangles=[SCNGeometryElement geometryElementWithData:_indices
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:_indices.length/(3*sizeof(uint32_t))
        bytesPerIndex:sizeof(uint32_t)];
    SCNGeometry *mesh=[SCNGeometry geometryWithSources:@[source(SCNGeometrySourceSemanticVertex,offsetof(DepotVertex,position),3),
        source(SCNGeometrySourceSemanticNormal,offsetof(DepotVertex,normal),3),
        source(SCNGeometrySourceSemanticTexcoord,offsetof(DepotVertex,uv),2),
        source(SCNGeometrySourceSemanticTexcoord,offsetof(DepotVertex,wear),2)] elements:@[triangles]];
    mesh.firstMaterial=material;
    return [SCNNode nodeWithGeometry:mesh];
}
@end
