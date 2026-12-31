#import "CityGround.h"

NSDictionary *LCRailStationAccess(NSDictionary *station,float height) {
    id data=station[@"sideAccess"];
    if(![data isKindOfClass:NSDictionary.class])return nil;
    NSDictionary *a=data;
    for(NSString *key in @[@"outerInner",@"outerEdge",@"lowerStart",@"lowerEnd",@"innerEdge",@"entry",
        @"upperStart",@"upperEnd",@"landingEnd",@"stairCenter",@"stairWidth",@"rises"])
        if(![a[key] isKindOfClass:NSNumber.class]||!isfinite([a[key] floatValue]))return nil;
    if(a[@"direction"]&&(![a[@"direction"] isKindOfClass:NSNumber.class]||
       fabs([a[@"direction"] doubleValue])!=1.0))return nil;
    float outerInner=[a[@"outerInner"] floatValue],outerEdge=[a[@"outerEdge"] floatValue],
          low=[a[@"lowerStart"] floatValue],high=[a[@"lowerEnd"] floatValue],
          edge=[a[@"innerEdge"] floatValue],entry=[a[@"entry"] floatValue],start=[a[@"upperStart"] floatValue],
          end=[a[@"upperEnd"] floatValue],land=[a[@"landingEnd"] floatValue],
          center=[a[@"stairCenter"] floatValue],width=[a[@"stairWidth"] floatValue],
          rise=height+1.02f-LCRailMezzanine;
    int count=[a[@"rises"] intValue];
    if(!(width>=1.5f&&width<=1.8f&&outerEdge-outerInner>=1.9f&&
         center-width/2>=edge+.15f&&center+width/2<=outerInner-.15f&&
         low<entry&&entry<start&&start<=high-.5f&&start-entry>=1.2f&&
         end>start&&land-end>=1.75f&&count>=13&&count<=22&&[a[@"rises"] floatValue]==count&&
         rise/count>=.15f&&rise/count<=.19f&&(end-start)/count>=.30f&&(end-start)/count<=.42f))return nil;
    return a;
}

typedef struct {
    float x0,x1,z0,z1,base,top;
    int steps; // positive: rise with z, negative: rise against z, zero: level
    BOOL ground;
} WalkPatch;
typedef struct { simd_float2 a,b; } WalkEdge;
typedef struct { WalkPatch patch[9]; NSUInteger n; WalkEdge edge[96]; NSUInteger count; } WalkSide;

static BOOL Inside(WalkPatch r,simd_float2 p) {
    return p.x>=r.x0 && p.x<=r.x1 && p.y>=r.z0 && p.y<=r.z1;
}
static BOOL Covered(WalkSide *s,simd_float2 p) {
    for(NSUInteger i=0;i<s->n;i++)if(Inside(s->patch[i],p))return YES;
    return NO;
}
static int CompareFloat(const void *a,const void *b) {
    float x=*(const float*)a,y=*(const float*)b;
    return (x>y)-(x<y);
}
// Extract only exterior edges of the connected rectangles. A disk crossing
// a real threshold must fit through the gap, not be inset on both sides of
// an artificial rectangle seam. The short approach patches end in open street.
static BOOL BuildRim(WalkSide *s) {
    for(NSUInteger i=0;i<s->n;i++) {
        WalkPatch p=s->patch[i];
        for(int edge=0;edge<4;edge++){
            BOOL fixedX=edge<2; float sign=(edge%2)?1:-1;
            float fixed=fixedX?(sign>0?p.x1:p.x0):(sign>0?p.z1:p.z0);
            float a=fixedX?p.z0:p.x0,b=fixedX?p.z1:p.x1;
            if(p.ground&&!fixedX&&fabsf(fixed)==fmaxf(fabsf(p.z0),fabsf(p.z1)))continue;
            float cut[20]={a,b}; int n=2;
            for(NSUInteger j=0;j<s->n;j++){
                WalkPatch q=s->patch[j]; float ends[]={fixedX?q.z0:q.x0,fixedX?q.z1:q.x1};
                for(int k=0;k<2;k++)if(ends[k]>a&&ends[k]<b)cut[n++]=ends[k];
            }
            qsort(cut,n,sizeof(float),CompareFloat);
            for(int j=1;j<n;j++){
                if(cut[j]-cut[j-1]<.0001f)continue;
                float mid=(cut[j]+cut[j-1])*.5f,out=fixed+sign*.001f;
                if(Covered(s,fixedX?(simd_float2){out,mid}:(simd_float2){mid,out}))continue;
                if(s->count>=sizeof(s->edge)/sizeof(*s->edge))return NO;
                WalkEdge wall=fixedX?(WalkEdge){{fixed,cut[j-1]},{fixed,cut[j]}}:
                                      (WalkEdge){{cut[j-1],fixed},{cut[j],fixed}};
                s->edge[s->count++]=wall;
            }
        }
    }
    return YES;
}
@implementation LCRailWalkway {
    simd_float2 _center,_along,_across;
    WalkSide _side[2];
}
- (instancetype)initWithStation:(NSDictionary *)station height:(float)height {
    NSDictionary *a=LCRailStationAccess(station,height);
    if(!a || !(self=[super init]))return nil;
    if(!LCJSONPoint(station[@"center"],&_center)||!LCJSONPoint(station[@"along"],&_along))return nil;
    _across=(simd_float2){_along.y,-_along.x};
    if([a[@"direction"] integerValue]<0)_along=-_along;
    float inner=[a[@"outerInner"] floatValue],outer=[a[@"outerEdge"] floatValue],
          low=[a[@"lowerStart"] floatValue],high=[a[@"lowerEnd"] floatValue],
          edge=[a[@"innerEdge"] floatValue],entry=[a[@"entry"] floatValue],
          start=[a[@"upperStart"] floatValue],end=[a[@"upperEnd"] floatValue],
          finish=[a[@"landingEnd"] floatValue],cx=[a[@"stairCenter"] floatValue],
          half=[a[@"stairWidth"] floatValue]/2,top=height+1.02f;
    _low=(simd_float2){INFINITY,INFINITY};_high=-_low;
    for(NSDictionary *deck in station[@"platforms"]){
        int sign=[deck[@"offset"] floatValue]>0?1:-1;
        WalkSide *side=&_side[sign>0];
        float offset=fabsf([deck[@"offset"] floatValue]),w=[deck[@"width"] floatValue]/2;
        float z0=[deck[@"start"] floatValue],z1=[deck[@"end"] floatValue];
        if([a[@"direction"] integerValue]<0){float old=z0;z0=-z1;z1=-old;}
        if(side->n || !(z1>=finish && z0<low && offset>w && offset+w<cx-half))return nil;
        side->patch[side->n++]=(WalkPatch){offset-w,offset+w,z0,z1,top,top};
        side->patch[side->n++]=(WalkPatch){offset+w,cx+half,end,finish,top,top};
        side->patch[side->n++]=(WalkPatch){cx-half,cx+half,start,end,LCRailMezzanine,top,[a[@"rises"] intValue]};
        side->patch[side->n++]=(WalkPatch){edge,inner,entry,start,LCRailMezzanine,LCRailMezzanine};
        side->patch[side->n++]=(WalkPatch){inner,outer,low,high,LCRailMezzanine,LCRailMezzanine};
        for(NSDictionary *st in station[@"stairs"]){
            if(![st isKindOfClass:NSDictionary.class]||![st[@"width"] isKindOfClass:NSNumber.class])return nil;
            simd_float2 foot,head;
            if(!LCJSONPoint(st[@"low"],&foot)||!LCJSONPoint(st[@"high"],&head))return nil;
            foot-=_center;head-=_center;float u=simd_dot(foot,_across)*sign;
            if(u<=0)continue;
            float z=simd_dot(foot,_along),t=simd_dot(head,_along),sw=[st[@"width"] floatValue]*.5f;
            if(side->n+2>9||fabsf(u-(inner+outer)/2)>.01f||fabsf(sw-(outer-inner)/2)>.01f||
               fabsf(simd_dot(head,_across)*sign-u)>.01f || fabsf(t-(z<t?low:high))>.01f)return nil;
            // Pin adjoining endpoints to the same float after rotating from world space.
            t=z<t?low:high;int direction=z<t?1:-1;
            side->patch[side->n++]=(WalkPatch){inner,outer,fminf(z,t),fmaxf(z,t),LCRailStreetBase,LCRailMezzanine,direction*LCRailStreetSteps};
            float toe=z-direction*.7f;
            side->patch[side->n++]=(WalkPatch){inner,outer,fminf(z,toe),fmaxf(z,toe),0,0,0,YES};
        }
        if(side->n!=9||!BuildRim(side))return nil;
        for(NSUInteger i=0;i<side->n;i++){
            WalkPatch q=side->patch[i];
            for(int k=0;k<4;k++){
                simd_float2 p=_center+_across*(sign*(k&1?q.x1:q.x0))+_along*(k&2?q.z1:q.z0);
                _low=simd_min(_low,p);_high=simd_max(_high,p);
            }
        }
    }
    return _side[0].n&&_side[1].n?self:nil;
}
- (float)floorAt:(simd_float2)point ground:(float)ground reference:(float)reference radius:(float)radius {
    simd_float2 d=point-_center;float x=simd_dot(d,_across);
    WalkSide *s=&_side[x>0];simd_float2 p={fabsf(x),simd_dot(d,_along)};
    float best=NAN;
    for(NSUInteger i=0;i<s->n;i++){
        WalkPatch q=s->patch[i];if(!Inside(q,p))continue;
        float y=q.ground?ground:q.top;
        if(q.steps){
            int n=abs(q.steps);float t=(q.steps>0?p.y-q.z0:q.z1-p.y)/(q.z1-q.z0);
            int k=MIN(n,1+(int)floorf(t*n));
            y=q.base+(q.top-q.base)*k/n;
        }
        if(fabsf(y-reference)<=.34f&&(!isfinite(best)||fabsf(y-reference)<fabsf(best-reference)))best=y;
    }
    if(!isfinite(best))return NAN;
    float clearance=radius+.045f; // actual 90mm rail, in addition to actor radius
    for(NSUInteger i=0;i<s->count;i++){
        WalkEdge e=s->edge[i];simd_float2 v=e.b-e.a;
        float t=simd_clamp(simd_dot(p-e.a,v)/simd_length_squared(v),0.f,1.f);
        if(simd_distance_squared(p,e.a+t*v)<clearance*clearance)return NAN;
    }
    return best;
}
@end
