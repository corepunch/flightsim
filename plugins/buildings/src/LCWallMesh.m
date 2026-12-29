#import "LCBuilding.h"

typedef struct { NSInteger slot; LCFacadeRect rect; vector_float2 uvOrigin, uvSize; } LCContactPanel;

@interface LCWallContacts ()
@property(nonatomic, readonly) NSMutableData *panels, *solids;
@end
@implementation LCWallContacts
- (instancetype)init {
    if ((self = [super init])) {
        _panels = [NSMutableData data];
        _solids = [NSMutableData data];
    }
    return self;
}
@end

vector_float3 LCWorld(LCElevation e, vector_float3 p) {
    vector_float2 u = e.wall.along;
    return LC3(u.x * p.x - u.y * p.z, p.y, u.y * p.x + u.x * p.z);
}

vector_float3 LCOrigin(LCElevation e) {
    vector_float2 p = e.wall.start + LC2(e.wall.along.y, -e.wall.along.x) * e.projection;
    return LC3(p.x, 0, p.y);
}

float LCShade(LCElevation e, vector_float3 p, vector_float3 n) {
    vector_float4 v = e.wall.light;
    float width = e.wall.width;
    float x = p.x / width, y = LCClamp((p.y - e.wall.base) / (e.wall.top - e.wall.base), 0, 1);
    float base = (v.x + (v.y - v.x) * x) * (1 - y) + (v.z + (v.w - v.z) * x) * y;
    return base * (n.y < 0 ? 0.75f : 1);
}

void LCContactBox(LCElevation e, vector_float3 low, vector_float3 high) {
    HarborAOBox box = {low, high};
    [e.contacts.solids appendBytes:&box length:sizeof(box)];
}

void LCFinishWall(LCElevation e) {
    LCWallContacts *contacts = e.contacts;
    if (!contacts.panels.length) return;
    float radius = HarborContactRadius;
    if (LCClose(e) && e.wall.base <= e.plan.street) {
        LCContactBox(e, LC3(-radius, e.wall.base - radius, -radius), LC3(e.wall.width + radius, e.plan.street, 0));
    }
    vector_float3 normal = LC3(0, 0, -1), outward = LCWorld(e, normal), offset = LCOrigin(e);
    NSData *panelData = contacts.panels, *solidData = contacts.solids;
    const LCContactPanel *panels = panelData.bytes;
    const HarborAOBox *solids = solidData.bytes;
    for (NSUInteger i = 0; i < panelData.length / sizeof(*panels); i++) {
        LCContactPanel panel = panels[i];
        float l = panel.rect.l, r = panel.rect.r, b = panel.rect.b, t = panel.rect.t;
        NSMutableData *nearby = [NSMutableData data];
        for (NSUInteger j = 0; j < solidData.length / sizeof(*solids); j++) {
            HarborAOBox box = solids[j];
            if (box.high.y > b - radius && box.low.y < t + radius && box.high.x > l - radius && box.low.x < r + radius) {
                [nearby appendBytes:&box length:sizeof(box)];
            }
        }
        if (!nearby.length) {
            LCEmitFace(e, e.shell, panel.slot, LC3(l, b, 0), LC3(l, t, 0), LC3(r, t, 0), LC3(r, b, 0),
                   normal, panel.uvSize, panel.uvOrigin, LCWHITE);
            continue;
        }
        NSMutableSet *xs = [NSMutableSet setWithArray:@[@(l), @(r)]], *ys = [NSMutableSet setWithArray:@[@(b), @(t)]];
        const HarborAOBox *boxes = nearby.bytes;
        int count = (int)(nearby.length / sizeof(*boxes));
        for (int j = 0; j < count; j++) {
            HarborAOBox box = boxes[j];
            float reach = fminf(radius, -2.4f * box.low.z), step = fminf(0.30f, -box.low.z);
            float points[] = {box.low.x - step, box.low.x + step, box.high.x - step, box.high.x + step};
            for (int k = 0; k < 4; k++) if (points[k] > l && points[k] < r) [xs addObject:@(points[k])];
            float distances[] = {0, reach, reach == radius ? radius / 2 : 0};
            for (int k = 0; k < 3; k++) {
                float a = box.low.y - distances[k], z = box.high.y + distances[k];
                if (a > b && a < t) [ys addObject:@(a)];
                if (z > b && z < t) [ys addObject:@(z)];
            }
        }
        NSArray<NSNumber *> *columns = [xs.allObjects sortedArrayUsingSelector:@selector(compare:)];
        uint32_t stride = (uint32_t)columns.count;
        vector_float2 uvScale = panel.uvSize / LC2(r - l, t - b);
        for (NSNumber *v in [ys.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
            float y = v.floatValue;
            for (NSNumber *u in columns) {
                float x = u.floatValue;
                vector_float3 p = LC3(x, y, 0);
                float light = LCShade(e, p, normal) * HarborContactVisibility(p, normal, boxes, count);
                uint32_t index = [e.shell vertex:offset + LCWorld(e, p) normal:outward
                                            uv:panel.uvOrigin + LC2(x - l, t - y) * uvScale light:light];
                if (x > l && y > b) {
                    [e.shell triangle:panel.slot a:index - stride - 1 b:index - 1 c:index];
                    [e.shell triangle:panel.slot a:index - stride - 1 b:index c:index - stride];
                }
            }
        }
    }
}

static void LCColoredFace(LCElevation e, LCMeshBatch *batch, NSInteger slot, vector_float3 a, vector_float3 b,
            vector_float3 c, vector_float3 d, vector_float3 normal, vector_float2 size, vector_float2 origin,
            vector_float4 tint, const vector_float3 *paint) {
    vector_float3 worldNormal = LCWorld(e, normal), offset = LCOrigin(e);
    void (^add)(vector_float3, vector_float2, float) = ^(vector_float3 p, vector_float2 uv, float factor) {
        float visibility = factor * LCShade(e, p, normal);
        vector_float4 color = paint ? LC4(paint->x,paint->y,paint->z,visibility) : LC4(visibility,visibility,visibility,1);
        [batch vertex:offset + LCWorld(e, p) normal:worldNormal uv:origin + uv * size color:color];
    };
    add(a, LC2(0, 1), tint.x);
    add(b, LC2(0, 0), tint.y);
    add(c, LC2(1, 0), tint.z);
    add(d, LC2(1, 1), tint.w);
    [batch quad:slot];
}

void LCEmitFace(LCElevation e, LCMeshBatch *batch, NSInteger slot, vector_float3 a, vector_float3 b,
            vector_float3 c, vector_float3 d, vector_float3 normal, vector_float2 size, vector_float2 origin,
            vector_float4 tint) {
    LCColoredFace(e, batch, slot, a, b, c, d, normal, size, origin, tint, NULL);
}

vector_float2 LCBlindUV(LCElevation e, float x, float y) {
    return LC2(simd_dot(e.wall.start, e.wall.along) + x, e.plan.top - y);
}

NSInteger LCMasonrySlot(LCElevation e) {
    return LCBlindWallSlot(e.plan);
}

static void LCPanelWithContact(LCElevation e, LCMeshBatch *batch, NSInteger slot, float l, float r, float b, float t,
                               float z, vector_float2 size, vector_float2 origin, vector_float4 tint, BOOL blind) {
    if (r - l <= 0.0001f || t - b <= 0.0001f) return;
    if (e.contacts && batch == e.shell && z == 0 &&
        (blind || LCMeshIsFittedFacade(slot) || LCMeshIsStorefront(slot) || LCMeshIsElevation(slot) || LCMeshIsPhotoPier(slot))) {
        LCContactPanel panel = {slot, {l, r, b, t}, origin, size};
        [e.contacts.panels appendBytes:&panel length:sizeof(panel)];
        return;
    }
    LCEmitFace(e, batch, slot, LC3(l, b, z), LC3(l, t, z), LC3(r, t, z), LC3(r, b, z),
           LC3(0, 0, -1), size, origin, tint);
}

void LCPanelMesh(LCElevation e, LCMeshBatch *batch, NSInteger slot, float l, float r, float b, float t,
                 float z, vector_float2 size, vector_float2 origin, vector_float4 tint) {
    LCPanelWithContact(e, batch, slot, l, r, b, t, z, size, origin, tint, NO);
}

void LCPlainPanel(LCElevation e, LCMeshBatch *batch, NSInteger slot, float l, float r, float b, float t, float z) {
    LCPanelMesh(e, batch, slot, l, r, b, t, z, LC2(r - l, t - b), slot == LCMeshStone ? LC2(l, 0) : LCZERO, LCWHITE);
}

void LCBlindPanel(LCElevation e, NSInteger slot, float l, float r, float b, float t, float z) {
    LCPanelWithContact(e, e.shell, slot, l, r, b, t, z, LC2(r - l, t - b), LCBlindUV(e, l, t), LCWHITE, YES);
}

void LCFacadePanel(LCElevation e, float l, float r, float b, float t, float z) {
    if (r - l <= 0.0001f || t - b <= 0.0001f) return;
    LCBlindPanel(e, LCMasonrySlot(e), l, r, b, t, z);
}

void LCEmitSide(LCElevation e, LCMeshBatch *batch, NSInteger slot, float x, float b, float t, float z, float end, vector_float2 light) {
    LCEmitFace(e, batch, slot, LC3(x, b, z), LC3(x, t, z), LC3(x, t, end), LC3(x, b, end),
           LC3(end > z ? 1 : -1, 0, 0), LC2(fabsf(end - z), t - b), LCZERO, LC4(light.x, light.x, light.y, light.y));
}

void LCSlab(LCElevation e, LCMeshBatch *batch, NSInteger slot, float l, float r, float y, float z, float end, vector_float2 light) {
    LCEmitFace(e, batch, slot, LC3(l, y, z), LC3(l, y, end), LC3(r, y, end), LC3(r, y, z),
           LC3(0, end > z ? 1 : -1, 0), LC2(r - l, fabsf(end - z)), LCZERO, LC4(light.x, light.y, light.y, light.x));
}

void LCFin(LCElevation e, LCMeshBatch *batch, NSInteger slot, float l, float r, float b, float t,
           float z, float end, float contact) {
    LCPlainPanel(e, batch, slot, l, r, b, t, z);
    LCEmitSide(e, batch, slot, l, b, t, end, z, LC2(contact, 1));
    LCEmitSide(e, batch, slot, r, b, t, z, end, LC2(1, contact));
}

void LCLedgeAO(LCElevation e, LCMeshBatch *batch, float l, float r, float y, float depth,
               float thickness, float back, NSInteger slot, BOOL bakedShadow, const vector_float3 *paint, vector_float2 miter, void (^front)(void)) {
    float b = y - thickness;
    // At a street corner the two backs meet on the building edge. The noses
    // meet on its angle bisector, without overlapping caps or stretched print.
    float printL = l, printR = r;
    if (miter.x > 0) l = 0;
    if (miter.y > 0) r = e.wall.width;
    float left = l - miter.x, right = r + miter.y;
    if (LCClose(e) && !bakedShadow) LCContactBox(e, LC3(l, b, -depth), LC3(r, y, 0));
    float v = slot == LCMeshStone ? depth + back : -y;
    LCColoredFace(e, batch, slot, LC3(left, y, -depth), LC3(l, y, back), LC3(r, y, back), LC3(right, y, -depth),
           LC3(0, 1, 0), LC2(r - l, depth + back), LC2(l, v - depth - back), LC4(1, 0.48f, 0.48f, 1), paint);
    LCColoredFace(e, batch, slot, LC3(l, b, 0), LC3(left, b, -depth), LC3(right, b, -depth), LC3(r, b, 0),
           LC3(0, -1, 0), LC2(r - l, depth), LC2(l, v + thickness), LC4(0.46f, 0.86f, 0.86f, 0.46f), paint);
    if (front) front();
    else LCPanelMesh(e, batch, slot, l, r, b, y, -depth, LC2(r - l, thickness), LC2(l, v), LCWHITE);
    if (miter.x > 0)
        LCColoredFace(e, batch, slot, LC3(left, b, -depth), LC3(left, y, -depth), LC3(printL, y, -depth), LC3(printL, b, -depth),
               LC3(0, 0, -1), LC2(printL - left, thickness), LC2(left, v), LCWHITE, paint);
    else LCColoredFace(e, batch, slot, LC3(l, b, 0), LC3(l, y, 0), LC3(l, y, -depth), LC3(l, b, -depth),
           LC3(-1, 0, 0), LC2(depth, thickness), LC2(l - depth, v), LCWHITE, paint);
    if (miter.y > 0)
        LCColoredFace(e, batch, slot, LC3(printR, b, -depth), LC3(printR, y, -depth), LC3(right, y, -depth), LC3(right, b, -depth),
               LC3(0, 0, -1), LC2(right - printR, thickness), LC2(printR, v), LCWHITE, paint);
    else LCColoredFace(e, batch, slot, LC3(r, b, -depth), LC3(r, y, -depth), LC3(r, y, 0), LC3(r, b, 0),
           LC3(1, 0, 0), LC2(depth, thickness), LC2(r, v), LCWHITE, paint);
}

void LCLedge(LCElevation e, LCMeshBatch *batch, float l, float r, float y, float depth,
             float thickness, float back, NSInteger slot, void (^front)(void)) {
    LCLedgeAO(e, batch, l, r, y, depth, thickness, back, slot, NO, NULL, LCZERO, front);
}

void LCPost(LCElevation e, float l, float r, float b, float t, float z, float end, NSInteger slot) {
    LCFin(e, e.shell, slot, l, r, b, t, z, end, 1);
    LCEmitFace(e, e.shell, slot, LC3(r, b, end), LC3(r, t, end), LC3(l, t, end), LC3(l, b, end),
           LC3(0, 0, 1), LC2(r - l, t - b), LCZERO, LCWHITE);
}

void LCSubtractOpening(LCElevation e, LCFacadeCut cut, LCFacadeRect *remaining, float z) {
    LCFacadeBandSubtract(remaining, cut, ^(LCFacadeRect r) {
        LCFacadePanel(e, r.l, r.r, r.b, r.t, z);
    }, ^(vector_float2 a, vector_float2 b, float top) {
        vector_float3 n = LC3(0, 0, -1), offset = LCOrigin(e);
        void (^point)(vector_float2) = ^(vector_float2 v) {
            vector_float3 p = LC3(v.x, v.y, z);
            [e.shell vertex:offset + LCWorld(e, p) normal:LCWorld(e, n) uv:LCBlindUV(e, v.x, v.y) light:LCShade(e, p, n)];
        };
        if (a.y < top) {
            point(a);
            point(LC2(a.x, top));
            point(LC2(b.x, top));
            [e.shell triangle:LCMasonrySlot(e)];
        }
        if (b.y < top) {
            point(a);
            point(LC2(b.x, top));
            point(b);
            [e.shell triangle:LCMasonrySlot(e)];
        }
    });
}

void LCLining(LCElevation e, LCFacadeCut cut, LCMeshBatch *batch, NSInteger slot, float z, float contact,
              vector_float2 (^uv)(vector_float3, vector_float3)) {
    BOOL projects = cut.depth < 0;
    cut.depth = fabsf(cut.depth);
    LCFacadeCutReveals(cut, ^(LCFacadeReveal surface) {
        vector_float4 tint = LCWHITE;
        switch (surface.edge) {
            case LCFacadeEdgeLeft: tint = LC4(1, 1, contact, contact); break;
            case LCFacadeEdgeRight: tint = LC4(contact, contact, 1, 1); break;
            case LCFacadeEdgeHead: tint = LC4(contact, 1, 1, contact); break;
            case LCFacadeEdgeBase: break;
        }
        // Translating the lining to the outside exchanges its front/back
        // planes; reverse the winding and photo's horizontal axis.
        if (projects) {
            surface.origin += surface.across - LC3(0, 0, cut.depth);
            surface.across = -surface.across;
            tint = LC4(tint.w, tint.z, tint.y, tint.x);
        }
        vector_float3 normal = simd_normalize(simd_cross(surface.up, surface.across));
        vector_float3 a = surface.origin + LC3(0, 0, z), d = a + surface.across, b = a + surface.up;
        vector_float2 size, origin;
        if (uv) {
            origin = uv(b, normal);
            size = uv(d, normal) - origin;
        } else {
            size = LC2(simd_length(surface.across), simd_length(surface.up));
            origin = LCBlindUV(e, b.x, b.y);
            if (surface.edge == LCFacadeEdgeRight) origin -= LC2(size.x, 0);
            if (surface.edge == LCFacadeEdgeBase) origin -= LC2(0, size.y);
        }
        LCEmitFace(e, batch, slot, a, b, d + surface.up, d, normal, size, origin, tint);
    });
}
