#import "CityGround.h"

typedef struct { simd_float3 mouth,right,inward; } PortalFrame;
static simd_float3 PortalPoint(PortalFrame f,float across,float up,float depth) {
    return f.mouth+f.right*across+f.inward*depth+(simd_float3){0,up,0};
}

static void PortalFace(LCMeshBatch *batch,NSInteger slot,simd_float3 a,simd_float3 b,simd_float3 c,simd_float3 d,
                       simd_float3 normal,float light) {
    // Measured UVs keep photo concrete at the same scale on the edge trim.
    if (simd_dot(simd_cross(b-a,c-a),normal)<0) { simd_float3 p=b;b=d;d=p; }
    simd_float3 u=simd_normalize(b-a),v=simd_cross(normal,u),points[]={a,b,c,d};
    for (int i=0;i<4;i++) [batch vertex:points[i] normal:normal uv:(simd_float2){simd_dot(points[i]-a,u),simd_dot(points[i]-a,v)} light:light];
    [batch quad:slot];
}

static void PortalBox(LCMeshBatch *batch,PortalFrame f,float x0,float x1,float y0,float y1,float z0,float z1,NSInteger slot) {
    simd_float3 p[]={PortalPoint(f,x0,y0,z0),PortalPoint(f,x1,y0,z0),PortalPoint(f,x1,y1,z0),PortalPoint(f,x0,y1,z0),
                  PortalPoint(f,x0,y0,z1),PortalPoint(f,x1,y0,z1),PortalPoint(f,x1,y1,z1),PortalPoint(f,x0,y1,z1)};
    PortalFace(batch,slot,p[0],p[1],p[2],p[3],-f.inward,1);
    PortalFace(batch,slot,p[4],p[7],p[6],p[5],f.inward,.91f);
    PortalFace(batch,slot,p[0],p[3],p[7],p[4],-f.right,.91f);
    PortalFace(batch,slot,p[1],p[5],p[6],p[2],f.right,.91f);
    PortalFace(batch,slot,p[0],p[4],p[5],p[1],(simd_float3){0,-1,0},.86f);
    PortalFace(batch,slot,p[3],p[2],p[6],p[7],(simd_float3){0,1,0},1);
}

void LCTunnelPortalDraw(LCMeshBatch *batch,simd_float3 mouth,simd_float2 inward,float width,float clearance,NSString *name) {
    if (!isfinite(width) || !isfinite(clearance) || width<4 || clearance<3 || fabsf(simd_length(inward)-1)>.01f) return;
    PortalFrame f={mouth,{-inward.y,0,inward.x},{inward.x,0,inward.y}};
    float half=width*.5f;
    // Thick cast-concrete portal collar; every extra solid is outside the
    // exact rectangular vehicle throat, and overlaps the existing fascia.
    for (int side=-1;side<=1;side+=2) {
        float c=side*(half+.51f),l=c-.51f,r=c+.51f;
        PortalBox(batch,f,l,r,0,clearance+.85f,-.35f,.12f,8);
        PortalBox(batch,f,l,r,0,.42f,-.43f,-.33f,8);
        // A charcoal protective edge above the bumper zone, photograph steel.
        PortalBox(batch,f,c-.34f,c+.34f,.45f,1.42f,-.40f,-.35f,11);
    }
    PortalBox(batch,f,-half-1.02f,half+1.02f,clearance,clearance+.86f,-.35f,.12f,8);
    PortalBox(batch,f,-half-1.06f,half+1.06f,clearance+.86f,clearance+1.10f,-.43f,.15f,8);

    // Segmented hooded lamps across the upper face only. Inner soffit lamps
    // already belong to the tunnel renderer; these mark the arrival at its
    // portal and never hang into the 5.3 m clearance envelope.
    for (int side=-1;side<=1;side+=2) {
        float c=side*width*.32f;
        PortalBox(batch,f,c-.92f,c+.92f,clearance+.14f,clearance+.40f,-.51f,-.35f,11);
        PortalFace(batch,LCMeshDeckLight,PortalPoint(f,c-.82f,clearance+.20f,-.512f),
                   PortalPoint(f,c+.82f,clearance+.20f,-.512f),PortalPoint(f,c+.82f,clearance+.34f,-.512f),
                   PortalPoint(f,c-.82f,clearance+.34f,-.512f),-f.inward,1);
    }
    if (name.length) {
        float labelWidth=fminf(width*.44f,7.f);
        PortalBox(batch,f,-labelWidth*.5f,labelWidth*.5f,clearance+.15f,clearance+.76f,-.46f,-.35f,11);
        LCRoadLabel(batch,PortalPoint(f,0,clearance+.455f,-.464f),f.right,-f.inward,name,labelWidth-.25f,.48f);
    }
}

typedef struct {
    simd_float3 a,b;
    simd_float2 rightA,rightB;
    float half,clearance,distance,length;
} TunnelWall;

static NSInteger TunnelPanel(NSString *name) {
    NSArray *panels=LCArchitectureCatalog()[@"panels"];
    for (NSUInteger i=0;i<panels.count;i++) if ([panels[i][@"name"] isEqual:name]) return LCMeshPanelStart()+i;
    NSCAssert(NO,@"Missing tunnel photo panel %@",name);
    return 8;
}

static simd_float2 WallRight(TunnelWall w,float s) {
    float t=(s-w.distance)/w.length;
    return simd_normalize(simd_mix(w.rightA,w.rightB,t));
}
static simd_float3 WallPoint(TunnelWall w,int side,float s,float height,float inset) {
    float t=(s-w.distance)/w.length;
    simd_float2 r=WallRight(w,s)*(side*(w.half-inset));
    return simd_mix(w.a,w.b,t)+(simd_float3){r.x,height,r.y};
}

static void WallBand(LCMeshBatch *batch,TunnelWall w,int side,float lo,float hi,float y0,float y1,
                     float inset,NSInteger slot,BOOL rotatedUV,float light) {
    lo=fmaxf(lo,w.distance);hi=fminf(hi,w.distance+w.length);
    if (hi-lo<.005f || y1-y0<.005f) return;
    simd_float2 xy[]={{lo,y0},{hi,y0},{hi,y1},{lo,y1}};
    simd_float3 p0=WallPoint(w,side,lo,y0,inset),p1=WallPoint(w,side,hi,y0,inset),p2=WallPoint(w,side,hi,y1,inset);
    simd_float2 right=WallRight(w,(lo+hi)*.5f);
    simd_float3 inward={-side*right.x,0,-side*right.y};
    BOOL reverse=simd_dot(simd_cross(p1-p0,p2-p0),inward)<0;
    for (int i=0;i<4;i++) {
        simd_float2 q=xy[reverse?3-i:i],r=WallRight(w,q.x);
        simd_float3 normal={-side*r.x,0,-side*r.y};
        // The global station feeds continuous repeating photo coordinates;
        // a vent's rotated UVs put the original ribs across the grille.
        simd_float2 uv=rotatedUV ? (simd_float2){q.y,q.x} : q;
        [batch vertex:WallPoint(w,side,q.x,q.y,inset) normal:normal uv:uv light:light];
    }
    [batch quad:slot];
}

static void Vent(LCMeshBatch *batch,TunnelWall w,int side,float s,NSInteger ribs) {
    float y0=2.28f,y1=fminf(3.28f,w.clearance-.82f);
    if (y1-y0<.4f) return;
    // Thin steel perimeter with a photo-based louvred interior, aligned to
    // the real lane wall. Pieces clipped at any span seam retain the UV.
    WallBand(batch,w,side,s-.84f,s+.84f,y0,y1,.045f,11,NO,.95f);
    WallBand(batch,w,side,s-.72f,s+.72f,y0+.11f,y1-.11f,.049f,ribs,YES,.64f);
    // Horizontal shadowed divider is an actual narrow steel strip.
    WallBand(batch,w,side,s-.71f,s+.71f,(y0+y1)*.5f-.025f,(y0+y1)*.5f+.025f,.053f,11,NO,.87f);
}

void LCTunnelWallDetails(LCMeshBatch *batch,simd_float3 startFloor,simd_float3 endFloor,
                         simd_float2 startRight,simd_float2 endRight,float width,float clearance,float distance) {
    float length=simd_distance(LCXZ(startFloor),LCXZ(endFloor));
    if (!(length>.01f && width>=4 && clearance>=4 && isfinite(length) && isfinite(distance))) return;
    TunnelWall w={startFloor,endFloor,startRight,endRight,width*.5f,clearance,distance,length};
    float end=distance+length;NSInteger ribs=TunnelPanel(@"photo_corrugated");
    for (int side=-1;side<=1;side+=2) {
        // The survey already lays the cleaning-resistant lower plaster and
        // concrete base. Add only its narrow guide band and a continuous
        // service cable tray, without duplicating any main wall lining.
        WallBand(batch,w,side,distance,end,2.035f,2.15f,.015f,50,NO,1);
        WallBand(batch,w,side,distance,end,clearance-.82f,clearance-.61f,.026f,11,NO,.88f);

        // Tiny reflector plates every 18 metres (aligned with the tunnel's
        // lamp cadence). The overlap test prevents seams at cell boundaries.
        for (float mark=floorf((distance-.10f)/18.f)*18.f+9.f;mark<end+.10f;mark+=18.f) {
            if (mark+.10f<=distance) continue;
            WallBand(batch,w,side,mark-.10f,mark+.10f,.76f,.91f,.025f,11,NO,1);
            WallBand(batch,w,side,mark-.075f,mark+.075f,.79f,.88f,.030f,LCMeshDeckLight,NO,1);
        }
        // Stagger utility grilles across the two walls rather than building
        // a ruler of identical equipment. A grille remains metre-scaled and
        // shallow enough to preserve the original shoulder.
        float phase=side<0 ? 21.f : 42.f;
        for (float mark=floorf((distance-1.f-phase)/42.f)*42.f+phase;mark<end+1.f;mark+=42.f) {
            if (mark+.84f<=distance || mark<5 || mark>end+1.f) continue;
            Vent(batch,w,side,mark,ribs);
        }
        // A compact emergency call plate, once per 84 m on alternate walls.
        // Text uses the already-shared physical road-glyph atlas, not a
        // generated wall image. An owned centre station avoids duplication.
        float callPhase=side<0 ? 42.f : 84.f;
        for (float mark=floorf((distance-callPhase)/84.f)*84.f+callPhase;mark<end;mark+=84.f) {
            if (mark<distance || mark<8) continue;
            simd_float2 r=WallRight(w,mark);simd_float3 normal={-side*r.x,0,-side*r.y};
            simd_float3 center=WallPoint(w,side,mark,1.70f,.047f),horizontal=simd_cross((simd_float3){0,1,0},normal);
            simd_float3 x=horizontal*.31f,y=(simd_float3){0,.26f,0};
            PortalFace(batch,11,center-x-y,center+x-y,center+x+y,center-x+y,normal,1);
            LCRoadLabel(batch,center+normal*.004f+(simd_float3){0,.07f,0},horizontal,normal,@"SOS",.49f,.30f);
            simd_float3 lamp=center-(simd_float3){0,.155f,0}+normal*.005f;
            x=horizontal*.08f;y=(simd_float3){0,.035f,0};
            PortalFace(batch,LCMeshDeckLight,lamp-x-y,lamp+x-y,lamp+x+y,lamp-x+y,normal,1);
        }
    }
}
