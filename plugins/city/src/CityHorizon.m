#import "City.h"

// A visual continuation of the actual finite city edge. Nothing here enters
// the terrain reader, playable frame, collision, routing or map chart.
typedef struct {
    simd_float3 point,normal;
    simd_float2 uv;
    simd_float4 color;
} LCBorderPoint;
typedef struct { LCBorderPoint a,b; NSInteger side,slot; } LCBorderEdge;
// A surveyed edge is evaluated many times per visible tile. Keep original
// float semantics with compact validated records, not an NSArray per row
// plus boxed numbers each time a render presentation mounts.
typedef struct {float low,high;uint8_t side,pad[3];} LCVisualSpan;
typedef struct {float center,width,depth,setback,height,rise;uint8_t side,finish,pad[2];} LCVisualWarehouse;
typedef struct {float center,distance,scale,yaw;uint8_t side,variant,pad[2];} LCVisualTree;
_Static_assert(sizeof(LCVisualSpan)==12&&sizeof(LCVisualWarehouse)==28&&sizeof(LCVisualTree)==20,"horizon records");
@interface LCHorizonRecipe ()
@property(nonatomic,readonly) NSData *records;
@property(nonatomic,readonly) NSUInteger spans,members;
@property(nonatomic,readonly) BOOL woodland;
@end
@implementation LCHorizonRecipe
- (instancetype)initWithRecords:(NSData *)records spans:(NSUInteger)spans members:(NSUInteger)members woodland:(BOOL)woodland {
    if(!(self=[super init]))return nil;
    _records=[records copy];_spans=spans;_members=members;_woodland=woodland;return self;
}
- (NSUInteger)packedBytes{return _records.length;}
@end
static float SpanStrength(const LCVisualSpan *p,NSUInteger count,NSInteger side,float along) {
    float weight=0;
    for(NSUInteger i=0;i<count;i++)if(p[i].side==side){
        float t=simd_clamp(fminf(along-p[i].low,p[i].high-along)/70.f,0.f,1.f);
        weight=fmaxf(weight,t*t*(3-2*t));
    }
    return weight;
}
static BOOL SpanContains(const LCVisualSpan *p,NSUInteger count,NSInteger side,float along){
    for(NSUInteger i=0;i<count;i++)if(p[i].side==side&&along>=p[i].low&&along<=p[i].high)return YES;
    return NO;
}
static BOOL Row(id row,NSUInteger count){
    if(![row isKindOfClass:NSArray.class]||[row count]!=count)return NO;
    for(id n in row)if(![n isKindOfClass:NSNumber.class]||!isfinite([n floatValue]))return NO;
    return YES;
}
static LCHorizonRecipe *VisualRecipe(id data,simd_float2 low,simd_float2 high,BOOL trees) {
    if(![data isKindOfClass:NSDictionary.class])return nil;
    NSArray *sp=data[@"regions"],*m=data[trees?@"trees":@"warehouses"];
    if(![sp isKindOfClass:NSArray.class]||![m isKindOfClass:NSArray.class]||sp.count>16||m.count>256)return nil;
    NSUInteger stride=trees?sizeof(LCVisualTree):sizeof(LCVisualWarehouse);
    NSMutableData *out=[NSMutableData dataWithLength:sp.count*sizeof(LCVisualSpan)+m.count*stride];
    LCVisualSpan *spans=out.mutableBytes;
    for(NSUInteger i=0;i<sp.count;i++){
        NSArray *v=sp[i];if(!Row(v,3))return nil;
        NSInteger side=[v[0] integerValue];if(side<0||side>3||[v[0] floatValue]!=side)return nil;
        float a=side<2?low.y:low.x,b=side<2?high.y:high.x,x=[v[1] floatValue],y=[v[2] floatValue];
        if(trees?(x<a+100||y>b-100||y-x<100):(x<a||y>b||x>=y))return nil;
        spans[i]=(LCVisualSpan){.low=x,.high=y,.side=(uint8_t)side};
    }
    uint8_t *members=(uint8_t *)out.mutableBytes+sp.count*sizeof(LCVisualSpan);
    NSMutableDictionary<NSNumber*,NSNumber*> *perTile=trees?[NSMutableDictionary new]:nil;
    for(NSUInteger i=0;i<m.count;i++){
        NSArray *v=m[i];if(!Row(v,trees?6:8))return nil;
        NSInteger side=[v[0] integerValue];if(side<0||side>3||[v[0] floatValue]!=side)return nil;
        float a=side<2?low.y:low.x,b=side<2?high.y:high.x,c=[v[1] floatValue],d=[v[2] floatValue],f=[v[3] floatValue];
        if(trees){
            float yaw=[v[5] floatValue];NSInteger variant=[v[4] integerValue];
            if(c<a+106||c>b-106||d<28||d>250||f<.9f||f>1.6f||variant<0||variant>2||
               [v[4] floatValue]!=variant||fabsf(yaw)>M_PI+.001f)return nil;
            NSInteger tile=(NSInteger)floorf((c-a)/100);float local=c-a-100*tile;
            if(local<6||local>94||SpanStrength(spans,sp.count,side,c-4)<=0||SpanStrength(spans,sp.count,side,c+4)<=0)return nil;
            NSNumber *key=@(side*100000+tile);NSInteger n=perTile[key].integerValue+1;
            if(n>8)return nil;perTile[key]=@(n);
            ((LCVisualTree*)members)[i]=(LCVisualTree){.center=c,.distance=d,.scale=f,.yaw=yaw,.side=(uint8_t)side,.variant=(uint8_t)variant};
        }else{
            float setback=[v[4] floatValue],h=[v[5] floatValue],rise=[v[6] floatValue];NSInteger finish=[v[7] integerValue];
            if(d<20||d>70||f<15||f>40||setback<18||setback>110||h<6||h>22||rise<1||rise>6||
                finish<0||finish>3||c-d*.5f<a+100||c+d*.5f>b-100||
                !SpanContains(spans,sp.count,side,c-d*.5f)||!SpanContains(spans,sp.count,side,c+d*.5f))return nil;
            ((LCVisualWarehouse*)members)[i]=(LCVisualWarehouse){.center=c,.width=d,.depth=f,.setback=setback,.height=h,.rise=rise,.side=(uint8_t)side,.finish=(uint8_t)finish};
        }
    }
    return [[LCHorizonRecipe alloc]initWithRecords:out spans:sp.count members:m.count woodland:trees];
}
static const float rings[]={0,24,64,140,270,500,800,1200};

static simd_float2 BorderOut(simd_float3 p,simd_float2 low,simd_float2 high) {
    return (simd_float2){(p.x==high.x)-(p.x==low.x),(p.z==high.y)-(p.z==low.y)};
}
static NSInteger BorderSide(simd_float3 a,simd_float3 b,simd_float2 low,simd_float2 high) {
    if (a.x==b.x) {
        if (a.x==low.x) return 0;
        if (a.x==high.x) return 1;
    }
    if (a.z==b.z) {
        if (a.z==low.y) return 2;
        if (a.z==high.y) return 3;
    }
    return -1;
}
static float LandLift(simd_float2 world,float distance) {
    // Smooth broad hills, zero value and zero derivative on the surveyed
    // edge. The global coordinates are shared by all neighbouring tiles.
    float t=1-expf(-distance/190.f);
    float hills=16+9*sinf(world.x*.0061f+world.y*.0038f)+5*cosf(world.y*.0091f-world.x*.0022f);
    return t*t*hills;
}
static float WoodlandStrength(LCHorizonRecipe *recipe,NSInteger side,float along) {
    return recipe.woodland?SpanStrength(recipe.records.bytes,recipe.spans,side,along):0;
}
static float WoodlandLift(simd_float2 p,float distance,float weight) {
    // Smoothly varying ridges and foothills, not a continuous wall. Zero
    // value/derivative at the actual survey seam. All tiles share the same
    // world-coordinate height field, including regional end tapers.
    float t=1-expf(-distance/105.f);
    float hill=18+7*sinf(p.x*.0087f+p.y*.013f)+6*cosf(p.y*.0083f-p.x*.0121f);
    return weight*t*t*hill;
}
static simd_float3 LandPoint(LCBorderPoint v,float distance,simd_float2 low,simd_float2 high,
                            LCHorizonRecipe *woodland,NSInteger side) {
    simd_float2 p=LCXZ(v.point)+BorderOut(v.point,low,high)*distance;
    float weight=WoodlandStrength(woodland,side,side<2?v.point.z:v.point.x);
    return (simd_float3){p.x,v.point.y+LandLift(p,distance)+WoodlandLift(p,distance,weight),p.y};
}
static LCBorderPoint BorderVertex(const float *v,simd_float4 color) {
    return (LCBorderPoint){{v[0],v[1],v[2]},{v[3],v[4],v[5]},{v[6],v[7]},color};
}
static BOOL LandSlot(NSInteger slot) {
    // Base terrain top surfaces, not curb/retaining-wall geometry.
    switch (slot) {
        case 0:case 1:case 2:case 9:case 10:case 11:case 35:case 36:case 37:
        case 53:case 54:case 55:case 56:case 60:case 61:case 62:case 63:case 64:
        case 66:case 67:case 68:case 69:case 70:case LCMeshLawn:case LCMeshSand:
        case LCMeshBikeLane:return YES;
        default:return NO;
    }
}
static BOOL AxialUV(NSInteger slot) {
    return slot==1 || slot==9 || slot==10 || slot==54 || slot==LCMeshAsphaltLot ||
           slot==LCMeshBikeLane || LCTerrainRaised((uint8_t)slot);
}
static void LandVertex(LCMeshBatch *batch,LCBorderPoint v,simd_float3 normal,float distance,
                       NSInteger slot,simd_float2 low,simd_float2 high,LCHorizonRecipe *woodland,NSInteger side) {
    simd_float3 p=LandPoint(v,distance,low,high,woodland,side);
    float blend=simd_clamp(distance/64.f,0.f,1.f);
    simd_float3 n=simd_normalize(simd_mix(v.normal,normal,(simd_float3){blend,blend,blend}));
    simd_float2 uv=distance==0 ? v.uv : (AxialUV(slot) ? v.uv+(simd_float2){distance,0} : LCXZ(p));
    simd_float4 color=v.color;
    // Keep source road profile/sidewalk UV channels; fade only baked
    // near-city ambient visibility into the unoccluded surrounding land.
    color.r=v.color.r+(1-v.color.r)*blend;
    if (!AxialUV(slot)) color.g=color.b=color.r;
    [batch vertex:p normal:n uv:uv color:color];
}
static NSData *BorderKey(LCBorderPoint p,NSInteger side) {
    // Different raised curb and road heights need their own edge skirt.
    float value[]={p.point.x,p.point.y,p.point.z,(float)side};
    return [NSData dataWithBytes:value length:sizeof(value)];
}

static NSData *LandEdges(LCMesh *terrain,simd_float2 low,simd_float2 high,NSMutableDictionary<NSData *,NSNumber *> *ends) {
    const float *v=terrain.vertices.bytes;
    const simd_float4 *colors=terrain.colors.bytes;
    if (!v || !colors) return nil;
    NSMutableData *edges=[NSMutableData data];
    for (LCMeshGroup *group in terrain.groups) {
        if (!LandSlot(group.slot)) continue;
        const uint32_t *ids=group.indices.bytes;
        for (NSUInteger i=0;i<group.indices.length/sizeof(*ids);i+=3) {
            LCBorderPoint p[3];
            for (int j=0;j<3;++j) p[j]=BorderVertex(v+8*ids[i+j],colors[ids[i+j]]);
            simd_float3 normal=simd_cross(p[1].point-p[0].point,p[2].point-p[0].point);
            if (fabsf(normal.y)<.05f*simd_length(normal)) continue;
            for (int j=0;j<3;++j) {
                LCBorderPoint a=p[j],b=p[(j+1)%3];
                NSInteger side=BorderSide(a.point,b.point,low,high);
                if (side<0 || simd_distance_squared(LCXZ(a.point),LCXZ(b.point))<.000001f) continue;
                LCBorderEdge e={a,b,side,group.slot};
                [edges appendBytes:&e length:sizeof(e)];
                for (int k=0;k<2;++k) {
                    NSData *key=BorderKey(k ? b:a,side);
                    ends[key]=@(ends[key].integerValue+1);
                }
            }
        }
    }
    return edges;
}

static float Along(simd_float3 p, NSInteger side) { return side<2 ? p.z:p.x; }

static BOOL IndustryAt(LCHorizonRecipe *recipe,NSInteger side,float along){
    return recipe&&!recipe.woodland&&SpanContains(recipe.records.bytes,recipe.spans,side,along);
}
LCMesh *LCWoodlandLandHorizon(LCMesh *terrain,simd_float2 low,simd_float2 high,LCHorizonRecipe *recipe,LCHorizonRecipe *woodland) {
    NSMutableDictionary<NSData *,NSNumber *> *ends=[NSMutableDictionary dictionary];
    NSData *edges=LandEdges(terrain,low,high,ends);
    if (!edges.length) return nil;
    LCMeshBatch *batch=[LCMeshBatch new];
    const LCBorderEdge *rows=edges.bytes;
    for (NSUInteger i=0;i<edges.length/sizeof(*rows);++i) {
        LCBorderEdge e=rows[i];
        float at=(Along(e.a.point,e.side)+Along(e.b.point,e.side))*.5f;
        BOOL industrial=IndustryAt(recipe,e.side,at);
        // Industry and the existing actual sand coast always retain their
        // old horizon style, not suburban turf. Source regions also exclude
        // industrial and wet/sandy frontage with a 35m buffer.
        LCHorizonRecipe *woods=industrial||e.slot==LCMeshSand ? nil:woodland;
        BOOL wooded=WoodlandStrength(woods,e.side,at)>0;
        for (NSUInteger ring=1;ring<sizeof(rings)/sizeof(*rings);++ring) {
            float a=rings[ring-1],b=rings[ring];
            simd_float3 p=LandPoint(e.a,a,low,high,woods,e.side),q=LandPoint(e.b,a,low,high,woods,e.side);
            simd_float3 r=LandPoint(e.a,b,low,high,woods,e.side),s=LandPoint(e.b,b,low,high,woods,e.side);
            simd_float3 n=simd_normalize(simd_cross(p-q,r-q));
            if (n.y<0) n=-n;
            // Match source triangle winding, then continue its outside strip.
            // The authored industrial edge transitions to unmarked pavement
            // and then soil instead of extending a fictional painted road or
            // striped parking lot to the visible horizon.
            NSInteger slot=industrial && a>=24 ? (a<270 ? LCMeshGroundConcrete:LCMeshSoil):
                           wooded && a>=24 ? LCMeshLawn:e.slot;
            if (slot==e.slot) {
                LandVertex(batch,e.b,n,a,slot,low,high,woods,e.side);
                LandVertex(batch,e.a,n,a,slot,low,high,woods,e.side);
                LandVertex(batch,e.a,n,b,slot,low,high,woods,e.side);
                LandVertex(batch,e.b,n,b,slot,low,high,woods,e.side);
            } else {
                for (int k=0;k<4;++k) {
                    simd_float3 v[]={q,p,r,s};
                    [batch vertex:v[k] normal:n uv:v[k].xz light:1];
                }
            }
            [batch quad:slot];
            // Close a dry/wet or tile-end gap. Internal coincident end caps
            // are hidden by the neighbouring strip; real coastline ends show
            // a photographed earth/gravel face, not sky below the ground.
            for (int j=0;j<2;++j) {
                LCBorderPoint v=j ? e.b:e.a;
                if (ends[BorderKey(v,e.side)].integerValue!=1) continue;
                simd_float3 start=j?q:p,end=j?s:r;
                simd_float3 floorA={start.x,-.06f,start.z},floorB={end.x,-.06f,end.z};
                if (start.y<-.05f && end.y<-.05f) continue;
                simd_float3 direction=simd_normalize(end-start);
                simd_float3 side=simd_normalize(simd_cross(direction,(simd_float3){0,1,0}))*(j ? 1.f:-1.f);
                simd_float3 corner[]={floorA,floorB,end,start};
                if (!j) { corner[0]=floorB;corner[1]=floorA;corner[2]=start;corner[3]=end; }
                for (int k=0;k<4;++k)
                    [batch vertex:corner[k] normal:side uv:(simd_float2){simd_dot(LCXZ(corner[k]),LCXZ(direction)),corner[k].y} light:.85f];
                [batch quad:LCMeshSoil];
            }
        }
    }
    return batch.mesh;
}

LCMesh *LCIndustrialLandHorizon(LCMesh *terrain,simd_float2 low,simd_float2 high,LCHorizonRecipe *recipe) {
    return LCWoodlandLandHorizon(terrain,low,high,recipe,nil);
}

LCMesh *LCLandHorizon(LCMesh *terrain,simd_float2 low,simd_float2 high) {
    return LCIndustrialLandHorizon(terrain,low,high,nil);
}

// Invalid visual-only rows never put geometry outside the real survey.
LCHorizonRecipe *LCIndustrialHorizonRecipe(id data,simd_float2 low,simd_float2 high) {
    return VisualRecipe(data,low,high,NO);
}

static BOOL HeightAt(const LCBorderEdge *rows,NSUInteger count,NSInteger side,float along,float *height) {
    BOOL found=NO;
    float floor=INFINITY;
    for (NSUInteger i=0;i<count;++i) {
        LCBorderEdge e=rows[i];if (e.side!=side) continue;
        float a=Along(e.a.point,side),b=Along(e.b.point,side);
        if (fabsf(a-b)<.00001f || along<fminf(a,b)-.001f || along>fmaxf(a,b)+.001f) continue;
        float h=e.a.point.y+(e.b.point.y-e.a.point.y)*simd_clamp((along-a)/(b-a),0.f,1.f);
        floor=fminf(floor,h);found=YES;
    }
    if(found)*height=floor;return found;
}

static BOOL FullDrySpan(const LCBorderEdge *rows,NSUInteger count,NSInteger side,float low,float high) {
    // Exact interval coverage, including narrow interruptions: merely
    // sampling the frontage could skip a small wet inlet.
    float cursor=low;
    for(NSUInteger attempt=0;attempt<=count && cursor<high-.0001f;++attempt) {
        float next=cursor;
        for(NSUInteger i=0;i<count;++i) {
            LCBorderEdge e=rows[i];if(e.side!=side)continue;
            float a=Along(e.a.point,side),b=Along(e.b.point,side);
            if(fminf(a,b)<=cursor+.0001f)next=fmaxf(next,fmaxf(a,b));
        }
        if(next<=cursor+.0001f)return NO;
        cursor=next;
    }
    return cursor>=high-.0001f;
}

static simd_float2 HorizonXZ(NSInteger side,float along,float distance,simd_float2 low,simd_float2 high) {
    if(side==0)return(simd_float2){low.x-distance,along};
    if(side==1)return(simd_float2){high.x+distance,along};
    if(side==2)return(simd_float2){along,low.y-distance};
    return(simd_float2){along,high.y+distance};
}

static simd_float3 HorizonXYZ(NSInteger side,float along,float distance,float y,simd_float2 low,simd_float2 high) {
    simd_float2 p=HorizonXZ(side,along,distance,low,high);return(simd_float3){p.x,y,p.y};
}

static void HorizonFace(LCMeshBatch *batch,simd_float3 *p,simd_float2 *uv,NSUInteger count,simd_float3 outward,NSInteger slot) {
    simd_float3 n=simd_normalize(simd_cross(p[1]-p[0],p[2]-p[0]));
    BOOL reverse=simd_dot(n,outward)<0;if(reverse)n=-n;
    for (NSUInteger j=0;j<count;++j) {
        NSUInteger i=reverse?count-1-j:j;
        [batch vertex:p[i] normal:n uv:uv[i] light:.94f];
    }
    if(count==4)[batch quad:slot];else [batch triangle:slot];
}

static void Warehouse(LCMeshBatch *batch,NSInteger side,float center,float width,float depth,float setback,
                      float base,float eave,float rise,NSInteger finish,simd_float2 low,simd_float2 high) {
    float a=center-width*.5f,b=center+width*.5f,f=setback,g=setback+depth,y=base+eave;
    simd_float3 p[4]={HorizonXYZ(side,a,f,base,low,high),HorizonXYZ(side,b,f,base,low,high),
                      HorizonXYZ(side,b,g,base,low,high),HorizonXYZ(side,a,g,base,low,high)};
    simd_float3 centerPoint=(p[0]+p[2])*.5f;
    NSArray *finishes=@[@"works",@"quay",@"mill",@"graphite"];
    NSInteger facade=LCMeshFittedFacadeStart+LCFacadeNamed(finishes[finish]);
    for(int i=0;i<4;i++) {
        simd_float3 v=p[i],q=p[(i+1)%4],up={0,eave,0};
        simd_float3 corners[]={v,q,q+up,v+up};
        float u=simd_distance(v,q)/(i%2?3.f:8.f),vt=i%2?eave/3.f:1.f;
        simd_float2 uv[]={{0,0},{u,0},{u,vt},{0,vt}};
        HorizonFace(batch,corners,uv,4,(v+q)*.5f-centerPoint,i%2?11:facade);
    }
    // Genuine pitched roof planes and triangular end walls. The existing
    // photographed metal plate material covers every exposed roof/side.
    simd_float3 ridgeA=HorizonXYZ(side,a,(f+g)*.5f,y+rise,low,high),ridgeB=HorizonXYZ(side,b,(f+g)*.5f,y+rise,low,high);
    simd_float3 t[4];for(int i=0;i<4;i++)t[i]=p[i]+(simd_float3){0,eave,0};
    for(int i=0;i<2;i++) {
        simd_float3 q[]={t[i?3:0],t[i?2:1],ridgeB,ridgeA};
        simd_float2 uv[]={{0,0},{width/3,0},{width/3,depth/6},{0,depth/6}};
        HorizonFace(batch,q,uv,4,(simd_float3){0,1,0},11);
    }
    for(int i=0;i<2;i++) {
        simd_float3 q[]={t[i?1:0],t[i?2:3],i?ridgeB:ridgeA};
        simd_float2 uv[]={{0,0},{depth/3,0},{depth/6,rise/3}};
        HorizonFace(batch,q,uv,3,(q[0]+q[1])*.5f-centerPoint,11);
    }
}

LCMesh *LCIndustrialHorizonBuildings(LCMesh *terrain,simd_float2 low,simd_float2 high,LCHorizonRecipe *recipe) {
    if (!recipe) return nil;
    NSData *edges=LandEdges(terrain,low,high,nil);
    const LCBorderEdge *rows=edges.bytes;NSUInteger count=edges.length/sizeof(*rows);
    if (!count) return nil;
    LCMeshBatch *batch=[LCMeshBatch new];
    if(recipe.woodland)return nil;
    const LCVisualWarehouse *buildings=(const void*)((const LCVisualSpan*)recipe.records.bytes+recipe.spans);
    for(NSUInteger index=0;index<recipe.members;index++) {
        const LCVisualWarehouse row=buildings[index];
        NSInteger side=row.side;float center=row.center,width=row.width,depth=row.depth,setback=row.setback;
        if(!FullDrySpan(rows,count,side,center-width*.5f,center+width*.5f))continue;
        float minY=INFINITY,maxY=-INFINITY;
        // Exact dry edge support, not a district-name guess. Require the
        // projected full frontage on this tile; wet or shared seam rejects.
        BOOL valid=YES;
        for (int i=0;i<=ceilf(width);i++) {
            float along=center-width*.5f+width*i/ceilf(width),height;
            if(!HeightAt(rows,count,side,along,&height)){valid=NO;break;}
            for(int j=0;j<2;j++) {
                float distance=setback+j*depth;
                float floor=height+LandLift(HorizonXZ(side,along,distance,low,high),distance);
                minY=fminf(minY,floor);maxY=fmaxf(maxY,floor);
            }
        }
        // Reject abrupt edge cliffs and straddling a wet inlet.
        if(!valid||maxY-minY>5.f||minY<0)continue;
        Warehouse(batch,side,center,width,depth,setback,minY-1.6f,row.height+1.6f,
                  row.rise,row.finish,low,high);
    }
    return batch.mesh;
}

// A small, bounded optional layout recipe. Tree rows are visual scenery only:
// side, along, distance beyond the edge, uniform scale, broadleaf variant, yaw.
LCHorizonRecipe *LCWoodlandHorizonRecipe(id data,simd_float2 low,simd_float2 high) {
    return VisualRecipe(data,low,high,YES);
}

static float WoodlandSurface(LCMesh *land,simd_float2 p) {
    float height=NAN;
    const float *v=land.vertices.bytes;
    for(LCMeshGroup *g in land.groups){
        if(g.slot!=LCMeshLawn)continue;
        const uint32_t *ids=g.indices.bytes;
        for(NSUInteger i=0;i<g.indices.length/sizeof(*ids);i+=3){
            LCCityTriangle face;
            simd_float3 q[3];
            for(int j=0;j<3;j++){const float *a=v+8*ids[i+j];q[j]=(simd_float3){a[0],a[1],a[2]};}
            face=(LCCityTriangle){q[0],q[1],q[2]};
            height=fmaxf(height,LCTriangleHeight(face,p));
        }
    }
    return height;
}

NSArray<NSArray<NSNumber *> *> *LCWoodlandHorizonTrees(LCMesh *terrain,LCMesh *land,simd_float2 low,simd_float2 high,LCHorizonRecipe *recipe) {
    if(!recipe||!land)return @[];
    NSData *edges=LandEdges(terrain,low,high,nil);
    NSMutableData *dry=[NSMutableData data];
    const LCBorderEdge *rows=edges.bytes;
    for(NSUInteger i=0;i<edges.length/sizeof(*rows);i++)if(rows[i].slot!=LCMeshSand)
        [dry appendBytes:rows+i length:sizeof(*rows)];
    NSMutableArray *out=[NSMutableArray array];
    if(!recipe.woodland)return @[];
    const LCVisualTree *trees=(const void*)((const LCVisualSpan*)recipe.records.bytes+recipe.spans);
    for(NSUInteger index=0;index<recipe.members;index++){
        const LCVisualTree row=trees[index];NSInteger side=row.side;
        float c=row.center,distance=row.distance,scale=row.scale;
        // Real width of broadleaf crowns is <=2.27m radius before scale;
        // reject beach, wet inlets, cut margins and partial tile support.
        float reach=2.27f*scale;
        if(!FullDrySpan(dry.bytes,dry.length/sizeof(*rows),side,c-reach,c+reach))continue;
        simd_float2 p=HorizonXZ(side,c,distance,low,high);
        float y=WoodlandSurface(land,p),bottom=y,top=y;
        if(!isfinite(y))continue;
        BOOL valid=YES;
        // Sample actual rendered triangles around the trunk, not an
        // analytic approximation of the intentionally coarse surface.
        for(int i=0;i<4;i++){
            simd_float2 sample=p+((simd_float2){cosf(i*M_PI_2),sinf(i*M_PI_2)})*.38f*scale;
            float h=WoodlandSurface(land,sample);
            if(!isfinite(h)){valid=NO;break;}
            bottom=fminf(bottom,h);top=fmaxf(top,h);
        }
        if(!valid||top-bottom>.6f)continue;
        [out addObject:@[@(p.x),@(bottom-.10f),@(p.y),@(scale),@(row.variant),@(row.yaw)]];
    }
    return out;
}
