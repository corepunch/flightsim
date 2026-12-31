#import "CityPresentation.h"
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

typedef struct HChartEdge {
    double x0, y0, x1, y1;
    double ymin, ymax;
    int winding;
    struct HChartEdge *right,*nextRight;
    double start;
} HChartEdge;

typedef struct {
    HChartEdge *edge;
    double x;
} HChartCrossing;

static int HChartCompareDouble(const void *a, const void *b) {
    double x=*(const double *)a, y=*(const double *)b;
    return (x>y)-(x<y);
}

static int HChartCompareEdge(const void *a, const void *b) {
    const HChartEdge *x=a, *y=b;
    if (x->ymin<y->ymin) return -1;
    if (x->ymin>y->ymin) return 1;
    return 0;
}

static int HChartCompareCrossing(const void *a, const void *b) {
    double x=((const HChartCrossing *)a)->x, y=((const HChartCrossing *)b)->x;
    return (x>y)-(x<y);
}

// Matches HCityDrawChart's four half-plane clips while preserving each ring's
// original orientation. Scratch arrays are owned by the caller.
static NSUInteger HChartClipRing(const CGPoint *src, NSUInteger count, CGPoint *dst,
                                 BOOL vertical, CGFloat edge, BOOL lower) {
    if (!count) return 0;
    NSUInteger n=0;
    CGPoint a=src[count-1];
    CGFloat da=(vertical?a.x:a.y)-edge;
    for (NSUInteger i=0;i<count;i++) {
        CGPoint b=src[i];
        CGFloat db=(vertical?b.x:b.y)-edge;
        if ((da<0 && db>0) || (da>0 && db<0)) {
            CGFloat t=da/(da-db);
            dst[n++]=vertical ? CGPointMake(edge,a.y+t*(b.y-a.y))
                              : CGPointMake(a.x+t*(b.x-a.x),edge);
        }
        if (lower ? db>=0 : db<=0) dst[n++]=b;
        a=b; da=db;
    }
    return n;
}

static BOOL HChartAppendEdge(HChartEdge **edges, NSUInteger *count, NSUInteger *capacity,
                             CGPoint a, CGPoint b) {
    if (a.y==b.y) return YES;
    if (*count==*capacity) {
        NSUInteger next=*capacity ? *capacity*2 : 128;
        if (next<*capacity || next>SIZE_MAX/sizeof(HChartEdge)) return NO;
        HChartEdge *grown=realloc(*edges,next*sizeof(HChartEdge));
        if (!grown) return NO;
        *edges=grown; *capacity=next;
    }
    HChartEdge *e=&(*edges)[(*count)++];
    e->right=e->nextRight=NULL; e->start=0;
    e->x0=a.x; e->y0=a.y; e->x1=b.x; e->y1=b.y;
    e->ymin=fmin(a.y,b.y); e->ymax=fmax(a.y,b.y);
    e->winding=b.y>a.y ? 1 : -1;
    return YES;
}

static inline double HChartEdgeX(const HChartEdge *e,double y) {
    return e->x0+(y-e->y0)*(e->x1-e->x0)/(e->y1-e->y0);
}

static BOOL HChartAppendTriangle(NSMutableData *triangles, CGPoint a, CGPoint b, CGPoint c) {
    if (fabs((b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x))<1e-12) return YES;
    simd_float2 v[3]={{(float)a.x,(float)a.y},{(float)b.x,(float)b.y},{(float)c.x,(float)c.y}};
    if (triangles.length>NSUIntegerMax-sizeof(v)) return NO;
    [triangles appendBytes:v length:sizeof(v)];
    return YES;
}

// Keep a trapezoid open across all unrelated Y events. Without this, every
// vertex on any street would split the fill of every other visible block.
static BOOL HChartFinish(HChartEdge *left,double high,NSMutableData *triangles) {
    HChartEdge *right=left->right;
    if(!right)return YES;
    double low=left->start;
    CGPoint ll=CGPointMake(HChartEdgeX(left,low),low),lh=CGPointMake(HChartEdgeX(left,high),high);
    CGPoint rl=CGPointMake(HChartEdgeX(right,low),low),rh=CGPointMake(HChartEdgeX(right,high),high);
    return HChartAppendTriangle(triangles,ll,rl,rh) && HChartAppendTriangle(triangles,ll,rh,lh);
}

// The cook unions and orients each color layer, so its rings do not cross.
// Each Y event starts or ends edges. A nonzero winding interval fills a
// trapezoid, including the two separate spans on either side of a courtyard.
static BOOL HChartTessellate(HChartEdge *edges,NSUInteger count,NSMutableData *triangles) {
    if(count<2)return YES;
    if(count>SIZE_MAX/(2*sizeof(double)) || count>SIZE_MAX/sizeof(HChartCrossing))return NO;
    double *levels=malloc(count*2*sizeof(*levels));
    HChartCrossing *active=malloc(count*sizeof(*active));
    if(!levels || !active){ free(levels);free(active);return NO; }
    for(NSUInteger i=0;i<count;i++){ levels[i*2]=edges[i].ymin; levels[i*2+1]=edges[i].ymax; }
    qsort(levels,count*2,sizeof(*levels),HChartCompareDouble);
    qsort(edges,count,sizeof(*edges),HChartCompareEdge);
    NSUInteger n=0,next=0;
    BOOL ok=YES;
    for(NSUInteger band=0;band<count*2 && ok;){
        double low=levels[band++];
        while(band<count*2 && levels[band]==low)band++;
        NSUInteger kept=0;
        for(NSUInteger i=0;i<n;++i){
            HChartEdge *edge=active[i].edge;
            if(edge->ymax>low)active[kept++].edge=edge;
            else if(!HChartFinish(edge,low,triangles))ok=NO;
        }
        if(band==count*2 || !ok)break;
        n=kept;
        while(next<count && edges[next].ymin<=low)active[n++].edge=&edges[next++];
        double mid=low+(levels[band]-low)*.5;
        for(NSUInteger i=0;i<n;i++)active[i].x=HChartEdgeX(active[i].edge,mid);
        qsort(active,n,sizeof(*active),HChartCompareCrossing);
        int winding=0;
        HChartEdge *left=NULL;
        for(NSUInteger i=0;i<n;){
            double x=active[i].x;
            int before=winding;
            HChartEdge *e=active[i].edge;
            do{ winding+=active[i++].edge->winding; }while(i<n && fabs(active[i].x-x)<1e-10);
            if(!before && winding)left=e;
            else if(before && !winding && left)left->nextRight=e;
        }
        for(NSUInteger i=0;i<n;i++){
            HChartEdge *edge=active[i].edge;
            if(edge->right!=edge->nextRight){
                if(!HChartFinish(edge,low,triangles)){ok=NO;break;}
                edge->start=low;
                edge->right=edge->nextRight;
            }
            edge->nextRight=NULL;
        }
    }
    free(levels);free(active);
    return ok;
}

BOOL HCityChartTriangles(NSData *data, simd_float2 span, CGRect window,
                         void (^draw)(uint32_t rgb, const simd_float2 *vertices, NSUInteger count)) {
    if (data.length<4 || data.length%4 || memcmp(data.bytes,"HCP1",4)) return NO;
    BOOL clipped=!CGRectIsInfinite(window);
    CGFloat clipEdges[]={CGRectGetMinX(window),CGRectGetMaxX(window),CGRectGetMinY(window),CGRectGetMaxY(window)};
    const uint32_t *words=data.bytes;
    NSUInteger end=data.length/4, cursor=1;
    while (cursor<end) {
        if (end-cursor<2) return NO;
        uint32_t rgb=CFSwapInt32LittleToHost(words[cursor++]);
        uint32_t bytes=CFSwapInt32LittleToHost(words[cursor++]);
        if (rgb>0xffffff || !bytes || bytes%4 || bytes/4>end-cursor) return NO;
        NSUInteger limit=cursor+bytes/4;
        HChartEdge *edges=NULL; NSUInteger edgeCount=0, edgeCapacity=0;
        CGPoint *front=NULL, *back=NULL; NSUInteger pointCapacity=0;
        BOOL valid=YES;
        while (cursor<limit && valid) {
            NSUInteger count=CFSwapInt32LittleToHost(words[cursor++]);
            if (count<3 || count>limit-cursor || count>SIZE_MAX/(2*sizeof(CGPoint))) { valid=NO; break; }
            if ((NSUInteger)count+8>pointCapacity) {
                NSUInteger needed=(NSUInteger)count+8;
                CGPoint *nf=malloc(needed*sizeof(CGPoint));
                CGPoint *nb=malloc(needed*sizeof(CGPoint));
                if (!nf || !nb) { free(nf); free(nb); valid=NO; break; }
                free(front); free(back); front=nf; back=nb; pointCapacity=needed;
            }
            for (uint32_t i=0;i<count;i++) {
                uint32_t xy=CFSwapInt32LittleToHost(words[cursor++]);
                front[i]=CGPointMake(((xy&65535)/65535.0-.5)*span.x,
                                     (.5-(xy>>16)/65535.0)*span.y);
            }
            NSUInteger n=count;
            if (clipped) for (int j=0;j<4 && n>=3;j++) {
                if (n>NSUIntegerMax/2/sizeof(CGPoint)) { valid=NO; break; }
                NSUInteger needed=n*2;
                if (needed>pointCapacity) {
                    CGPoint *nf=malloc(needed*sizeof(CGPoint));
                    CGPoint *nb=malloc(needed*sizeof(CGPoint));
                    if (!nf || !nb) { free(nf); free(nb); valid=NO; break; }
                    memcpy(nf,front,n*sizeof(CGPoint));
                    free(front); free(back); front=nf; back=nb; pointCapacity=needed;
                }
                n=HChartClipRing(front,n,back,j<2,clipEdges[j],!(j&1));
                CGPoint *swap=front; front=back; back=swap;
            }
            if (!valid) break;
            if (n>=3) for (NSUInteger i=0;i<n;i++)
                if (!HChartAppendEdge(&edges,&edgeCount,&edgeCapacity,front[i],front[(i+1)%n])) { valid=NO; break; }
        }
        if (cursor!=limit) valid=NO;
        NSMutableData *triangles=[NSMutableData data];
        if (valid) valid=HChartTessellate(edges,edgeCount,triangles);
        free(front); free(back); free(edges);
        if (!valid) return NO;
        if (draw && triangles.length) draw(rgb,triangles.bytes,triangles.length/sizeof(simd_float2));
    }
    return end>1;
}
