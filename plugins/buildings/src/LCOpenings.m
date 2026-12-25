#import "LCBuilding.h"

static void LCCutCrown(LCFacadeCut cut, float y, void (^span)(vector_float2, vector_float2)) {
    LCFacadeRect rect = cut.rect;
    vector_float2 start = {rect.l, y};
    if (cut.arched) {
        vector_float2 radius = {LCFacadeRectWidth(rect) / 2, rect.t - y};
        float center = LCFacadeRectCenter(rect).x;
        for (int i = 1; i < 12; i++) {
            float angle = i * (float)M_PI / 12;
            vector_float2 end = i == 6 ? (vector_float2){center, rect.t} :
                (vector_float2){center, y} + radius * (vector_float2){-cosf(angle), sinf(angle)};
            span(start, end);
            start = end;
        }
    }
    span(start, (vector_float2){rect.r, y});
}

static float LCCutSpring(LCFacadeCut cut) {
    return cut.rect.t - (cut.arched ? fminf(LCFacadeRectHeight(cut.rect), LCFacadeRectWidth(cut.rect) / 2) : 0);
}

void LCFacadeCutReveals(LCFacadeCut cut, void (^emit)(LCFacadeReveal)) {
    LCFacadeRect rect = cut.rect;
    if (cut.depth <= 0 || LCFacadeRectWidth(rect) <= 0 || LCFacadeRectHeight(rect) <= 0) return;
    float spring = LCCutSpring(cut);
    vector_float3 inward = {0, 0, cut.depth}, vertical = {0, spring - rect.b, 0};
    if (vertical.y > 0) {
        emit((LCFacadeReveal){LCFacadeEdgeLeft, {rect.l, rect.b, 0}, inward, vertical});
        emit((LCFacadeReveal){LCFacadeEdgeRight, {rect.r, rect.b, cut.depth}, -inward, vertical});
    }
    LCCutCrown(cut, spring, ^(vector_float2 a, vector_float2 b) {
        emit((LCFacadeReveal){LCFacadeEdgeHead, {a.x, a.y, cut.depth}, {b.x - a.x, b.y - a.y, 0}, -inward});
    });
    emit((LCFacadeReveal){LCFacadeEdgeBase, {rect.l, rect.b, 0}, {LCFacadeRectWidth(rect), 0, 0}, inward});
}

static LCPanel LCPanelForRect(LCFacadeRect rect) {
    return (LCPanel){rect.l, rect.r, rect.b, rect.t};
}

void LCFacadeBandSubtract(LCFacadeRect *remaining, LCFacadeCut cut,
                          void (^panel)(LCFacadeRect),
                          void (^spandrel)(vector_float2, vector_float2, float)) {
    __auto_type parts = LCCutPanel(LCPanelForRect(*remaining), LCPanelForRect(cut.rect));
    LCPanel panels[] = {parts.left, parts.foot, parts.head};
    for (NSUInteger i = 0; i < sizeof(panels) / sizeof(*panels); i++) {
        LCPanel p = panels[i];
        if (LCPanelValid(p)) panel((LCFacadeRect){p.l, p.r, p.b, p.t});
    }
    if (cut.arched) LCCutCrown(cut, LCCutSpring(cut), ^(vector_float2 a, vector_float2 b) { spandrel(a, b, cut.rect.t); });
    remaining->l = parts.right.l;
}

vector_float2 LCWindowGlassCode(NSInteger exposure, NSInteger shift, NSInteger wear) {
    return (vector_float2){exposure + 0.125f, shift * 4 + wear + 0.125f};
}

NSData *LCWindowBayKey(LCWindowBay bay, LCBuildingWall *wall) {
    LCWindowBayID key = {wall.start, wall.along, bay.rect};
    return [NSData dataWithBytes:&key length:sizeof(key)];
}

NSValue *LCFacadeRectKey(LCFacadeRect rect) {
    return [NSValue valueWithBytes:&rect objCType:@encode(LCFacadeRect)];
}

void LCWindowBayBars(LCWindowBay bay, void (^emit)(LCFacadeRect, BOOL)) {
    LCFacadeRect rect = bay.rect;
    float w = LCFacadeRectWidth(rect), h = LCFacadeRectHeight(rect);
    if (bay.finish==LCWindowBoarded) return;
    if (bay.finish==LCWindowRefitted) {
        // Modern inset sash: fixed jambs, head and sill. A horizontal slider
        // divides a wide opening; a smaller awning transom serves tall bays.
        // Frame faces meet at the edges without overlapping coplanar quads.
        const float jamb=.072f, rail=.067f;
        emit((LCFacadeRect){rect.l,rect.l+jamb,rect.b,rect.t},YES);
        emit((LCFacadeRect){rect.r-jamb,rect.r,rect.b,rect.t},YES);
        emit((LCFacadeRect){rect.l+jamb,rect.r-jamb,rect.b,rect.b+jamb},NO);
        emit((LCFacadeRect){rect.l+jamb,rect.r-jamb,rect.t-jamb,rect.t},NO);
        if(w>=h*.85f) {
            float x=rect.l+w*.50f;emit((LCFacadeRect){x-rail*.5f,x+rail*.5f,rect.b+jamb,rect.t-jamb},YES);
        } else {
            float y=rect.b+h*.68f;emit((LCFacadeRect){rect.l+jamb,rect.r-jamb,y-rail*.5f,y+rail*.5f},NO);
        }
        return;
    }
    void (^stile)(float, float, float) = ^(float x, float width, float low) {
        emit((LCFacadeRect){rect.l + x - width / 2, rect.l + x + width / 2, rect.b + low, rect.t}, YES);
    };
    void (^rail)(float, float) = ^(float y, float height) {
        emit((LCFacadeRect){rect.l, rect.r, rect.b + y, rect.b + y + height}, NO);
    };
    float edge = 0.055f;
    rail(0, edge);
    rail(h - edge, edge);
    stile(edge / 2, edge, 0);
    stile(w - edge / 2, edge, 0);
    if (w >= 1.5f && w >= h * 0.7f) stile(w / 2, 0.064f, 0);
    else if (h > 1.65f) rail(h * 0.72f, 0.065f);
}

NSData *LCWindowBayPanes(LCWindowBay bay) {
    if(bay.finish==LCWindowBoarded)return [NSData data];
    __block NSMutableData *pieces = [NSMutableData dataWithBytes:&bay.rect length:sizeof(bay.rect)];
    LCWindowBayBars(bay, ^(LCFacadeRect bar, BOOL vertical) {
        NSMutableData *next = [NSMutableData data];
        const LCFacadeRect *rects = pieces.bytes;
        for (NSUInteger i = 0; i < pieces.length / sizeof(*rects); i++) {
            LCFacadeRect part = rects[i];
            if (vertical && bar.b <= part.b && bar.t >= part.t && bar.r > part.l && bar.l < part.r) {
                if (part.l < bar.l) [next appendBytes:&(LCFacadeRect){part.l, bar.l, part.b, part.t} length:sizeof(part)];
                if (part.r > bar.r) [next appendBytes:&(LCFacadeRect){bar.r, part.r, part.b, part.t} length:sizeof(part)];
            } else if (!vertical && bar.t > part.b && bar.b < part.t) {
                if (part.b < bar.b) [next appendBytes:&(LCFacadeRect){part.l, part.r, part.b, bar.b} length:sizeof(part)];
                if (part.t > bar.t) [next appendBytes:&(LCFacadeRect){part.l, part.r, bar.t, part.t} length:sizeof(part)];
            } else [next appendBytes:&part length:sizeof(part)];
        }
        pieces = next;
    });
    NSMutableData *panes = [NSMutableData data];
    const LCFacadeRect *rects = pieces.bytes;
    for (NSUInteger i = 0; i < pieces.length / sizeof(*rects); i++) {
        if (LCFacadeRectWidth(rects[i]) > 0.001f && LCFacadeRectHeight(rects[i]) > 0.001f) {
            [panes appendBytes:&rects[i] length:sizeof(*rects)];
        }
    }
    return panes;
}
