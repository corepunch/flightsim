#import "CityGround.h"

// Original suspension-bridge kit. Everything is defined in a metric axis
// frame, not world coordinates or a pre-rendered illustration. The road
// deck is owned by the survey; this is its physical supporting structure.
static const float Spring=5.8f, Ring=1.35f, ShaftOffset=1.65f;
static const NSInteger Steel=11, CastStone=8;

typedef struct {
    LCSuspensionBridge spec;
    simd_float2 along,right;
    float length,half,height;
} Frame;

BOOL LCSuspensionValid(LCSuspensionBridge b) {
    float length=simd_distance(b.start,b.end);
    return isfinite(length) && isfinite(b.width) && isfinite(b.deckLevel) && isfinite(b.foundation) &&
        isfinite(b.towerNear) && isfinite(b.towerFar) && b.width>=8 && b.width<=20 && length>=5*b.width &&
        b.towerNear>=.05f && b.towerNear<.45f && b.towerFar>.55f && b.towerFar<=.95f &&
        (b.towerFar-b.towerNear)*length>=4*b.width && b.foundation<b.deckLevel-1;
}

float LCSuspensionHeight(LCSuspensionBridge b) {
    float half=b.width*.5f+.03f, outer=2*half+Ring;
    float apex=sqrtf(outer*outer-half*half);
    float main=simd_distance(b.start,b.end)*(b.towerFar-b.towerNear);
    return fmaxf(Spring+apex+2.7f,simd_clamp(.17f*main,23.f,34.f));
}

static Frame BridgeFrame(LCSuspensionBridge b) {
    simd_float2 axis=b.end-b.start;
    float length=simd_length(axis);
    simd_float2 along=axis/length,right={along.y,-along.x};
    return (Frame){b,along,right,length,b.width*.5f,LCSuspensionHeight(b)};
}

static simd_float3 At(Frame f,float station,float across,float height) {
    simd_float2 p=f.spec.start+f.along*station+f.right*across;
    return (simd_float3){p.x,height,p.y};
}

static simd_float3 Along(Frame f) { return (simd_float3){f.along.x,0,f.along.y}; }
static simd_float3 Right(Frame f) { return (simd_float3){f.right.x,0,f.right.y}; }
static simd_float3 Up(void) { return (simd_float3){0,1,0}; }

static BOOL Owned(Frame f,float s,float c,NSInteger key,NSInteger (^keyAt)(simd_float2)) {
    return key<0 || key==keyAt(LCXZ(At(f,s,c,0)));
}

static NSInteger PhotoSlot(NSString *name) {
    NSArray *panels=LCArchitectureCatalog()[@"panels"];
    for (NSUInteger i=0;i<panels.count;++i) if ([panels[i][@"name"] isEqual:name]) return LCMeshPanelStart()+i;
    NSCAssert(NO,@"Missing suspension bridge photo: %@",name);
    return CastStone;
}

// Face winding and UVs are derived from the actual physical surface; even
// beam ends and the sides of voussoirs use the photographed finishes.
static void Face(LCMeshBatch *batch,NSInteger slot,simd_float3 a,simd_float3 b,simd_float3 c,simd_float3 d,
                 simd_float3 outward,float visibility) {
    simd_float3 n=simd_cross(b-a,c-a);
    if (simd_length_squared(n)<1e-8f) return;
    if (simd_dot(n,outward)<0) { simd_float3 t=b;b=d;d=t;n=simd_cross(b-a,c-a); }
    n=simd_normalize(n);
    simd_float3 u=simd_normalize(b-a),v=simd_cross(n,u);
    simd_float3 vertices[]={a,b,c,d};
    for (int i=0;i<4;i++) {
        simd_float3 p=vertices[i];
        [batch vertex:p normal:n uv:(simd_float2){simd_dot(p-a,u),simd_dot(p-a,v)} light:visibility];
    }
    [batch quad:slot];
}

static void Box(LCMeshBatch *batch,Frame f,float s,float c,float hs,float hc,float y0,float y1,NSInteger slot,float light) {
    simd_float3 p[]={At(f,s-hs,c-hc,y0),At(f,s-hs,c+hc,y0),At(f,s-hs,c+hc,y1),At(f,s-hs,c-hc,y1),
        At(f,s+hs,c-hc,y0),At(f,s+hs,c+hc,y0),At(f,s+hs,c+hc,y1),At(f,s+hs,c-hc,y1)};
    simd_float3 a=Along(f),r=Right(f),u=Up();
    Face(batch,slot,p[0],p[3],p[2],p[1],-a,light);
    Face(batch,slot,p[4],p[5],p[6],p[7],a,light);
    Face(batch,slot,p[0],p[4],p[7],p[3],-r,light);
    Face(batch,slot,p[1],p[2],p[6],p[5],r,light);
    Face(batch,slot,p[0],p[1],p[5],p[4],-u,light*.90f);
    Face(batch,slot,p[3],p[7],p[6],p[2],u,light);
}

static void Beam(LCMeshBatch *batch,simd_float3 a,simd_float3 b,float half,NSInteger slot,BOOL caps,float light) {
    if (simd_distance_squared(a,b)<1e-6f) return;
    simd_float3 axis=simd_normalize(b-a);
    simd_float3 u=fabsf(axis.y)>.99f ? (simd_float3){1,0,0} : simd_normalize(simd_cross(axis,Up()));
    simd_float3 v=simd_cross(axis,u),normals[]={u,v,-u,-v};
    for (int i=0;i<4;i++) {
        simd_float3 n=normals[i],w=simd_cross(axis,n)*half;
        Face(batch,slot,a+n*half-w,a+n*half+w,b+n*half+w,b+n*half-w,n,light);
    }
    if (caps) {
        Face(batch,slot,a+(u+v)*half,a+(u-v)*half,a-(u+v)*half,a-(u-v)*half,-axis,light);
        Face(batch,slot,b+(u+v)*half,b-(u-v)*half,b-(u+v)*half,b+(u-v)*half,axis,light);
    }
}

// Pointed arch from two circular arcs: a real opening, not a cut-out photo.
// The same curves determine the visible inner reveal and collision ceiling.
static simd_float2 Arch(Frame f,int side,float t,BOOL outer) {
    float half=f.half+.03f,radius=2*half+(outer?Ring:0);
    float angle=acosf(half/radius)*t;
    // Sample angle rather than X, avoiding an undersampled almost-vertical
    // springing even on the simpler distant ring.
    float x=t>=1.f ? 0 : side*(radius*cosf(angle)-half);
    return (simd_float2){x,f.spec.deckLevel+Spring+radius*sinf(angle)};
}

void LCSuspensionSolids(LCSuspensionBridge b,void (^add)(LCSuspensionSolid)) {
    if (!LCSuspensionValid(b) || !add) return;
    Frame f=BridgeFrame(b);float deck=b.deckLevel,top=deck+f.height;
    void (^solid)(float,float,float,float,float,float)=^(float s,float c,float hs,float hc,float lo,float hi) {
        add((LCSuspensionSolid){LCXZ(At(f,s,c,0)),f.along,f.right,hs,hc,lo,hi});
    };
    for (int tower=0;tower<2;tower++) {
        float s=f.length*(tower ? b.towerFar : b.towerNear);
        for (int side=-1;side<=1;side+=2) {
            float c=side*(f.half+ShaftOffset);
            solid(s,c,3.2f,2.2f,b.foundation,deck-.52f);
            solid(s,c,2.65f,1.65f,deck-.52f,top+.22f);
        }
        for (int side=-1;side<=1;side+=2) for (int j=0;j<12;j++) {
            simd_float2 p=Arch(f,side,(float)j/12,NO),q=Arch(f,side,(float)(j+1)/12,NO);
            solid(s,(p.x+q.x)*.5f,2.45f,fabsf(p.x-q.x)*.5f,fminf(p.y,q.y),top-.55f);
        }
    }
    for (int end=0;end<2;end++) for (int side=-1;side<=1;side+=2)
        solid(end*f.length,side*(f.half+1.45f),1.4f,.95f,deck-.52f,deck+1.65f);
}

static void Tower(LCMeshBatch *batch,Frame f,float station,NSInteger stone,NSInteger base,BOOL detail) {
    float deck=f.spec.deckLevel,top=deck+f.height,cap=top-1.55f;
    // Broad water foundations and slender structural legs. The full 18 m
    // road remains clear; the tower legs start at (not inside) either edge.
    for (int side=-1;side<=1;side+=2) {
        float c=side*(f.half+ShaftOffset);
        Box(batch,f,station,c,3.2f,2.2f,f.spec.foundation,deck-1.25f,base,.86f);
        Box(batch,f,station,c,3.10f,2.10f,deck-1.25f,deck-.52f,CastStone,.9f);
        Box(batch,f,station,c,2.4f,1.6f,deck-.52f,top-.72f,stone,1);
        // Stepped plinth and restrained string courses/stone pilasters.
        Box(batch,f,station,c,2.6f,1.64f,deck-.48f,deck+.58f,CastStone,.96f);
        Box(batch,f,station,c,2.52f,1.63f,deck+Spring-.20f,deck+Spring+.12f,CastStone,.95f);
        if (detail) {
            for (int face=-1;face<=1;face+=2) {
                Box(batch,f,station+face*2.39f,c+side*.66f,.12f,.29f,deck+.65f,cap-.2f,CastStone,.96f);
                Box(batch,f,station+face*2.43f,c-side*.57f,.075f,.18f,deck+.65f,deck+Spring-.24f,stone,.95f);
            }
        }
        Box(batch,f,station,c,2.58f,1.645f,top-1.15f,top-.72f,CastStone,1);
        Box(batch,f,station,c,2.05f,1.38f,top-.72f,top-.22f,stone,1);
        Box(batch,f,station,c,2.18f,1.46f,top-.22f,top,CastStone,1);
        // Steel cable saddles sit on the masonry caps.
        Box(batch,f,station,c-side*.14f,.62f,.60f,top,top+.20f,Steel,1);
    }

    // Recessed infill over the curved stone ring and clear arch reveal.
    // More voussoirs at street distance, but both LODs share spring/apex.
    int pieces=detail?12:8;
    float depth=2.45f,wallDepth=2.14f;
    for (int side=-1;side<=1;side+=2) for (int j=0;j<pieces;j++) {
        float t0=(float)j/pieces,t1=(float)(j+1)/pieces;
        simd_float2 a=Arch(f,side,t0,NO),b=Arch(f,side,t1,NO),c=Arch(f,side,t1,YES),d=Arch(f,side,t0,YES);
        for (int front=-1;front<=1;front+=2) {
            float s=station+front*depth;
            Face(batch,stone,At(f,s,a.x,a.y),At(f,s,b.x,b.y),At(f,s,c.x,c.y),At(f,s,d.x,d.y),Along(f)*front,.98f);
            float inset=station+front*wallDepth;
            Face(batch,stone,At(f,inset,d.x,d.y),At(f,inset,c.x,c.y),At(f,inset,c.x,cap),At(f,inset,d.x,cap),Along(f)*front,.94f);
        }
        Face(batch,stone,At(f,station-depth,a.x,a.y),At(f,station+depth,a.x,a.y),
             At(f,station+depth,b.x,b.y),At(f,station-depth,b.x,b.y),-Up()-Right(f)*side,.82f);
        Face(batch,CastStone,At(f,station-depth,d.x,d.y),At(f,station-depth,c.x,c.y),
             At(f,station+depth,c.x,c.y),At(f,station+depth,d.x,d.y),Up()+Right(f)*side,.97f);
    }
    // A slim crown above the arch, not a giant solid rectangular tower.
    Box(batch,f,station,0,2.31f,f.half+3.14f,cap,cap+.32f,CastStone,1);
    Box(batch,f,station,0,1.96f,f.half+2.98f,cap+.32f,top-.54f,stone,1);
}

typedef struct { float from,to,y0,y1,sag,r0,r1; } CableSpan;
static CableSpan Cable(Frame f,int i) {
    float a=f.length*f.spec.towerNear,b=f.length*f.spec.towerFar;
    float low=f.spec.deckLevel+1.28f,high=f.spec.deckLevel+f.height+.25f;
    if (!i) return (CableSpan){0,a,low,high,1.3f,.14f,.18f};
    if (i==1) return (CableSpan){a,b,high,high,f.height-4.9f,.18f,.18f};
    return (CableSpan){b,f.length,high,low,1.3f,.18f,.14f};
}
static float CableY(CableSpan c,float t) { return c.y0+(c.y1-c.y0)*t-4*c.sag*t*(1-t); }

// Round, smooth-normal, mildly tapered wire rope. Both levels keep identical
// longitudinal rings, so every tower/hanger attachment and silhouette agrees.
static void CablePiece(LCMeshBatch *batch,Frame f,CableSpan c,float cross,float ta,float tb,BOOL detail) {
    int sides=detail?8:4; uint32_t rings[2][9];
    float ts[]={ta,tb};
    for (int ring=0;ring<2;ring++) {
        float t=ts[ring],s=c.from+(c.to-c.from)*t;
        float slope=(c.y1-c.y0-4*c.sag*(1-2*t))/(c.to-c.from);
        simd_float3 tangent=simd_normalize(Along(f)+Up()*slope),r=Right(f),u=simd_cross(tangent,r);
        float radius=c.r0+(c.r1-c.r0)*t;
        simd_float3 p=At(f,s,cross,CableY(c,t));
        for (int j=0;j<=sides;j++) {
            float a=(float)(2*M_PI*j/sides);simd_float3 n=r*cosf(a)+u*sinf(a);
            rings[ring][j]=[batch vertex:p+n*radius normal:n uv:(simd_float2){s,radius*(float)(2*M_PI*j/sides)} light:1];
        }
    }
    for (int j=0;j<sides;j++) {
        [batch triangle:Steel a:rings[0][j] b:rings[1][j+1] c:rings[1][j]];
        [batch triangle:Steel a:rings[0][j] b:rings[0][j+1] c:rings[1][j+1]];
    }
}

static void CablesAndHangers(LCMeshBatch *batch,Frame f,NSInteger key,NSInteger (^keyAt)(simd_float2),BOOL detail) {
    float deck=f.spec.deckLevel;
    for (int span=0;span<3;span++) {
        CableSpan c=Cable(f,span);float length=c.to-c.from;
        int segments=MAX(2,(int)ceilf(length/4.5f));
        int supports=MAX(2,(int)lroundf(length/7.f));
        for (int side=-1;side<=1;side+=2) {
            float cross=side*(f.half+1.45f);
            for (int j=0;j<segments;j++) {
                float ta=(float)j/segments,tb=(float)(j+1)/segments;
                if (!Owned(f,c.from+length*(ta+tb)*.5f,cross,key,keyAt)) continue;
                for (int strand=-1;strand<=1;strand+=2)
                    CablePiece(batch,f,c,cross+strand*.31f,ta,tb,detail);
            }
            for (int j=1;j<supports;j++) {
                float t=(float)j/supports,s=c.from+length*t;
                if (!Owned(f,s,cross,key,keyAt)) continue;
                // The two hangers terminate on a cantilevered steel deck
                // beam, not in mid-air at the offset suspension cable plane.
                Beam(batch,At(f,s,side*(f.half-.28f),deck-.38f),At(f,s,cross+side*.43f,deck-.38f),.13f,Steel,detail,.90f);
                for (int strand=-1;strand<=1;strand+=2) {
                    float x=cross+strand*.31f;
                    Beam(batch,At(f,s,x,deck-.27f),At(f,s,x,CableY(c,t)),.044f,Steel,NO,1);
                    if (detail) Box(batch,f,s,x,.13f,.095f,deck-.27f,deck-.08f,Steel,.91f);
                }
            }
        }
    }
    for (int end=0;end<2;end++) for (int side=-1;side<=1;side+=2) {
        float s=end*f.length,c=side*(f.half+1.45f);
        if (!Owned(f,s,c,key,keyAt)) continue;
        Box(batch,f,s,c,1.40f,.95f,deck-.52f,deck+1.10f,CastStone,.93f);
        Box(batch,f,s,c,.66f,.68f,deck+1.10f,deck+1.58f,Steel,1);
    }
}

static void DeckSteel(LCMeshBatch *batch,Frame f,NSInteger key,NSInteger (^keyAt)(simd_float2),BOOL detail) {
    float deck=f.spec.deckLevel;
    int bays=MAX(4,(int)ceilf(f.length/6.f));
    for (int i=0;i<bays;i++) {
        float a=f.length*i/bays,b=f.length*(i+1)/bays,mid=(a+b)*.5f;
        for (int side=-1;side<=1;side+=2) {
            float c=side*(f.half+.16f);
            if (!Owned(f,mid,c,key,keyAt)) continue;
            simd_float3 p=At(f,a,c,deck-.38f),q=At(f,b,c,deck-.38f),
                        r=At(f,b,c,deck-1.90f),s=At(f,a,c,deck-1.90f);
            Beam(batch,p,q,.13f,Steel,NO,.89f);
            Beam(batch,s,r,.13f,Steel,NO,.81f);
            // At distance the two continuous chords and diagonal Warren
            // members carry the same silhouette; retain fewer verticals.
            if (detail || !(i&1)) Beam(batch,p,s,.085f,Steel,NO,.91f);
            Beam(batch,(i&1)?p:s,(i&1)?r:q,.081f,Steel,NO,.87f);
            // Existing concrete rail collision and base remain intact. A
            // narrower steel handrail and posts finish its upper edge.
            float rail=side*(f.half-.08f);
            Beam(batch,At(f,a,rail,deck+1.18f),At(f,b,rail,deck+1.18f),.065f,Steel,NO,1);
            if (detail || !(i&1)) Beam(batch,At(f,a,rail,deck+.78f),At(f,a,rail,deck+1.18f),.057f,Steel,NO,1);
            if (detail) Beam(batch,At(f,mid,rail,deck+.78f),At(f,mid,rail,deck+1.18f),.047f,Steel,NO,1);
        }
        if (Owned(f,mid,0,key,keyAt)) {
            if (detail || i%3==0) Beam(batch,At(f,mid,-f.half,deck-1.86f),At(f,mid,f.half,deck-1.86f),.11f,Steel,NO,.79f);
            if (detail && (i&1)==0) Beam(batch,At(f,a,-f.half,deck-1.55f),At(f,b,f.half,deck-1.55f),.070f,Steel,NO,.81f);
        }
    }
}

void LCSuspensionDraw(LCMeshBatch *batch,LCSuspensionBridge bridge,NSInteger key,
                      NSInteger (^keyAt)(simd_float2),BOOL detail) {
    if (!LCSuspensionValid(bridge) || (key>=0 && !keyAt)) return;
    Frame f=BridgeFrame(bridge);
    NSInteger stone=PhotoSlot(@"photo_concrete"),base=PhotoSlot(@"photo_stone");
    for (int i=0;i<2;i++) {
        float s=f.length*(i?bridge.towerFar:bridge.towerNear);
        if (Owned(f,s,0,key,keyAt)) Tower(batch,f,s,stone,base,detail);
    }
    CablesAndHangers(batch,f,key,keyAt,detail);
    DeckSteel(batch,f,key,keyAt,detail);
}
