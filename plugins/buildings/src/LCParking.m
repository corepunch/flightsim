#import "LCBuilding.h"

static BOOL GaragePoint(NSArray *pair, vector_float2 *result) {
    if (![pair isKindOfClass:NSArray.class] || pair.count != 2 ||
        ![pair[0] isKindOfClass:NSNumber.class] || ![pair[1] isKindOfClass:NSNumber.class]) return NO;
    *result = (vector_float2){[pair[0] floatValue],[pair[1] floatValue]};
    return YES;
}

@implementation LCGarage
- (instancetype)initWithDictionary:(NSDictionary *)record {
    if (!(self = [super init])) return nil;
    if (![record isKindOfClass:NSDictionary.class] || !GaragePoint(record[@"center"],&_center) ||
        !GaragePoint(record[@"inward"],&_inward)) return nil;
    for (NSString *key in @[@"width",@"depth",@"lintel"]) if (![record[key] isKindOfClass:NSNumber.class]) return nil;
    _width = [record[@"width"] floatValue];
    _depth = [record[@"depth"] floatValue];
    _lintel = [record[@"lintel"] floatValue];
    _exit = record[@"exit"] == NSNull.null ? nil : record[@"exit"];
    _access = record[@"access"] == NSNull.null ? nil : record[@"access"];
    _maxHeight = record[@"maxHeight"] == NSNull.null ? nil : record[@"maxHeight"];
    if ((_exit && ![_exit isKindOfClass:NSNumber.class]) || (_access && ![_access isKindOfClass:NSString.class]) ||
        (_maxHeight && ![_maxHeight isKindOfClass:NSNumber.class])) return nil;
    return self;
}
- (vector_float2)across { return (vector_float2){-_inward.y,_inward.x}; }
@end

// MARK: - Open parking structures

float LCParkingCeiling(LCRegionalBuilding *plan, NSInteger floor) {
    return floor+1 == plan.floors ? plan.top-.28f : plan.street+(floor+1)*plan.storey;
}

// Check both the exposed edges and triangulated deck to exclude courtyards.
static BOOL FitsDeck(LCRegionalBuilding *plan, vector_float2 p, float clearance) {
    for (LCBuildingWall *wall in plan.walls) {
        vector_float2 d = p-wall.start;
        if (simd_length(d-wall.along*LCClamp(simd_dot(d,wall.along),0,wall.width))<=clearance) return NO;
    }
    const vector_float2 *outline = plan.outline.bytes;
    const uint16_t *idx = plan.roof.bytes;
    for (NSUInteger i=0; i+2<plan.roof.length/sizeof(*idx); i+=3) {
        vector_float2 a = outline[idx[i]], b = outline[idx[i+1]], c = outline[idx[i+2]];
        LCMeshTriangle tri = {{a.x,0,a.y},{b.x,0,b.y},{c.x,0,c.y}};
        float height;
        if (LCMeshTriangleHeight(tri,p,&height)) return YES;
    }
    return NO;
}

static void ColumnRow(LCMeshBatch *batch, vector_float2 l, vector_float2 r, vector_float3 normal,
                      float bottom, float y, float light, NSInteger slot) {
    uint32_t i = [batch vertex:(vector_float3){l.x,y,l.y} normal:normal uv:(vector_float2){0,-y} light:light];
    [batch vertex:(vector_float3){r.x,y,r.y} normal:normal uv:(vector_float2){.56f,-y} light:light];
    if (y>bottom) {
        [batch triangle:slot a:i-2 b:i c:i+1];
        [batch triangle:slot a:i-2 b:i+1 c:i-1];
    }
}

void LCParkingColumns(LCMeshBatch *batch, LCRegionalBuilding *plan, LCBuildingDetail detail, NSArray<LCGarage *> *garages) {
    if (detail == LCBuildingDetailSkyline || !plan.walls.count) return;
    LCBuildingWall *spine = plan.walls.firstObject;
    for (LCBuildingWall *wall in plan.walls) if (wall.width>spine.width) spine = wall;
    vector_float2 u = spine.along, v = {-u.y,u.x}, low = {INFINITY,INFINITY}, high = -low;
    const vector_float2 *outline = plan.outline.bytes;
    for (NSUInteger i=0; i<plan.outline.length/sizeof(*outline); i++) {
        vector_float2 p = {simd_dot(outline[i],u),simd_dot(outline[i],v)};
        low = simd_min(low,p);
        high = simd_max(high,p);
    }
    vector_float2 count = {fmaxf(1,roundf((high.x-low.x)/11)),fmaxf(1,roundf((high.y-low.y)/11))};
    vector_float2 pitch = (high-low)/count;
    for (int i=1; i<count.x; i++) for (int j=1; j<count.y; j++) {
        vector_float2 p = low+(vector_float2){i,j}*pitch, center = u*p.x+v*p.y;
        if (!FitsDeck(plan,center,4)) continue;
        // Upper supports continue over the driveable volume.
        float bottom = plan.street;
        for (LCGarage *gate in garages) {
            vector_float2 d = center-gate.center;
            float depth = simd_dot(d,gate.inward);
            if (fabsf(simd_dot(d,gate.across))<gate.width/2+.4f && depth>=-.4f && depth<=gate.depth+.4f) {
                bottom = gate.lintel;
                break;
            }
        }
        vector_float2 a = u*.28f, b = v*.28f, ring[] = {center-a-b,center+a-b,center+a+b,center-a+b};
        for (int k=0; k<4; k++) {
            vector_float2 l = ring[k], r = ring[(k+1)%4];
            vector_float3 n = simd_normalize((vector_float3){r.y-l.y,0,l.x-r.x});
            if (detail == LCBuildingDetailFlat) {
                ColumnRow(batch,l,r,n,bottom,bottom,.40f,7);
                ColumnRow(batch,l,r,n,bottom,plan.top,.48f,7);
                continue;
            }
            ColumnRow(batch,l,r,n,bottom,bottom,.24f,7);
            for (int level=0; level<plan.floors; level++) {
                float y = plan.street+level*plan.storey, band = y+plan.storey*.45f;
                if (band>bottom) ColumnRow(batch,l,r,n,bottom,band,.78f,LCMeshOrange);
                if (y+plan.storey>bottom) ColumnRow(batch,l,r,n,bottom,y+plan.storey,.24f,7);
            }
        }
    }
}

static void GuardRail(LCElevation e, float l, float r, float b, float t) {
    LCPanelMesh(e,e.shell,39,l,r,b,t,.12f,(vector_float2){r-l,t-b},(vector_float2){0},(vector_float4){1,1,1,1});
}

void LCParkingBays(LCElevation e) {
    LCBuildingWall *wall = e.wall;
    LCRegionalBuilding *plan = e.plan;
    float width = wall.width, height = plan.streetHeight;
    if (wall.front) LCGroundFront(e);
    else LCFacadePanel(e,0,width,wall.base,fminf(wall.top,plan.street),0);
    int count = MAX(1,(int)roundf(width/7));
    float step = width/count, pier = fminf(step/2,.26f);
    NSMutableData *lights = [NSMutableData data];
    if (e.detail != LCBuildingDetailSkyline && step>=5.6f) for (int i=0; i<count; i++) {
        float x = (i+.5f)*step;
        vector_float2 p = wall.start+LCWorld(e,(vector_float3){x,0,1.8f}).xz;
        if (FitsDeck(plan,p,1.6f)) [lights appendBytes:&x length:sizeof(x)];
    }
    for (int floor=wall.front ? 1 : 0; floor<plan.floors; floor++) {
        float y = plan.street+floor*height, base = fmaxf(wall.base,y), top = fminf(wall.top,y+height);
        if (top<=base) continue;
        float sill = fmaxf(base,y+fminf(floor ? .98f : 1.32f,height*.46f));
        float beam = fminf(top,y+height-.32f);
        if (beam<=sill || width<=1.6f) {
            LCFacadePanel(e,0,width,base,top,0);
            continue;
        }
        LCFacadePanel(e,0,width,base,sill,0);
        LCFacadePanel(e,0,width,beam,top,0);
        for (int i=0; i<=count; i++)
            LCFacadePanel(e,fmaxf(0,i*step-pier),fminf(width,i*step+pier),sill,beam,0);
        if (e.detail == LCBuildingDetailSkyline) continue;
        float ceiling = LCParkingCeiling(plan,floor);
        const float *centers = lights.bytes;
        if (top+.001f>=ceiling) for (NSUInteger i=0; i<lights.length/sizeof(float); i++) {
            if ((i+plan.seed+floor*3)%5 == 0) continue;
            float x = centers[i];
            LCEmitFace(e,e.shell,LCMeshDeckLight,(vector_float3){x-.75f,ceiling-.12f,1.91f},(vector_float3){x-.75f,ceiling,1.69f},
                (vector_float3){x+.75f,ceiling,1.69f},(vector_float3){x+.75f,ceiling-.12f,1.91f},
                (vector_float3){0,-.878f,-.479f},(vector_float2){1.5f,.25f},(vector_float2){0},(vector_float4){1,1,1,1});
        }
        if (!floor && beam-sill>.6f) {
            GuardRail(e,0,width,sill+.37f,sill+.47f);
            if (LCClose(e)) for (int i=0; i<count; i++) {
                float x = (i+.5f)*step;
                GuardRail(e,x-.035f,x+.035f,sill,sill+.37f);
            }
        }
        if (!LCClose(e)) continue;
        vector_float2 lit = {1,1};
        LCSlab(e,e.shell,7,0,width,sill,0,.24f,lit);
        for (int i=0; i<count; i++) {
            float l = i*step+pier, r = (i+1)*step-pier;
            LCEmitSide(e,e.shell,7,l,sill,beam,0,.42f,lit);
            LCEmitSide(e,e.shell,7,r,sill,beam,.42f,0,lit);
            LCSlab(e,e.shell,8,l,r,beam,.42f,0,lit);
        }
    }
}
