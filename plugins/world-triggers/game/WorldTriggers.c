#include "../WorldTriggers.h"
#include <stdlib.h>
#include <string.h>

typedef struct { WTBox box; uint32_t left,right; } Node; // leaf: left==right==volume index
typedef struct { uint32_t vol; int64_t center; } SortKey;
typedef struct { uint32_t vol,id; double t; } Hit;
typedef struct { uint32_t vol,id,actor; uint64_t due; } Pending;
typedef struct { uint64_t next; uint8_t fired,queued; } State;
struct WTWorld {
    WTVolume *v; Node *nodes; State *state; Hit *hits; Pending *pending;
    uint32_t n,nodeCount,pendingCount; uint64_t tick,signature;
    bool busy,regionsOnly;
};
static int byID(const void *a,const void *b) {
    uint32_t x=((const WTVolume*)a)->id,y=((const WTVolume*)b)->id;
    return (x>y)-(x<y);
}
static int byCenter(const void *a,const void *b) {
    const SortKey *x=a,*y=b;
    return x->center!=y->center ? (x->center>y->center)-(x->center<y->center) : (x->vol>y->vol)-(x->vol<y->vol);
}
static int byHit(const void *a,const void *b) {
    const Hit *x=a,*y=b;
    return x->t!=y->t ? (x->t>y->t)-(x->t<y->t) : (x->id>y->id)-(x->id<y->id);
}
// Do not delegate hot-path sorting to libc qsort: large partitions may
// allocate temporary buffers on some platforms. Heap sort needs no scratch.
static void siftHits(Hit *h,uint32_t i,uint32_t n) {
    Hit root=h[i];while(i<n/2){uint32_t c=2*i+1;
        if(c+1<n&&byHit(h+c,h+c+1)<0)++c;
        if(byHit(&root,h+c)>=0)break;
        h[i]=h[c];i=c;
    } h[i]=root;
}
static void orderHits(Hit *h,uint32_t n) {
    for(uint32_t i=n/2;i>0;i--)siftHits(h,i-1,n);
    while(n>1){Hit max=h[0];h[0]=h[--n];h[n]=max;siftHits(h,0,n);}
}
static int32_t axis(WTPoint p,int i) { return i==0?p.x:i==1?p.y:p.z; }
static WTBox unite(WTBox a,WTBox b) {
#define JOIN(k) if(b.min.k<a.min.k)a.min.k=b.min.k; if(b.max.k>a.max.k)a.max.k=b.max.k
    JOIN(x); JOIN(y); JOIN(z);
#undef JOIN
    return a;
}
static uint32_t build(WTWorld *w,SortKey *k,uint32_t count) {
    uint32_t index=w->nodeCount++; Node *n=w->nodes+index;
    n->box=w->v[k[0].vol].bounds;
    if(count==1) { n->left=n->right=k[0].vol; return index; }
    for(uint32_t i=1;i<count;i++) n->box=unite(n->box,w->v[k[i].vol].bounds);
    int d=0;
    for(int j=1;j<3;j++)
        if((int64_t)axis(n->box.max,j)-axis(n->box.min,j)>(int64_t)axis(n->box.max,d)-axis(n->box.min,d)) d=j;
    for(uint32_t i=0;i<count;i++) {
        WTBox b=w->v[k[i].vol].bounds;
        k[i].center=(int64_t)axis(b.min,d)+axis(b.max,d);
    }
    qsort(k,count,sizeof(*k),byCenter);
    n->left=build(w,k,count/2); n->right=build(w,k+count/2,count-count/2);
    return index;
}
static bool bound(const uint32_t *ids,size_t n,uint32_t target) {
    size_t i=0,j=n;
    while(i<j) { size_t m=i+(j-i)/2; if(ids[m]<target)i=m+1; else j=m; }
    return i<n && ids[i]==target;
}
// This is an accidental-mismatch guard, not an authenticity mechanism.
static void signWord(uint64_t *h,uint32_t v) {
    for(int k=0;k<4;k++) { *h^=(uint8_t)(v>>(k*8)); *h*=UINT64_C(1099511628211); }
}
static WTWorld *createWorld(const WTVolume *v,size_t n,const uint32_t *targets,size_t nt,bool regionsOnly) {
    if((n&&!v)||(nt&&!targets)||n>UINT32_MAX/2u||n>(SIZE_MAX-24u)/32u) return NULL;
    for(size_t i=0;i<nt;i++) if(!targets[i]||(i&&targets[i-1]>=targets[i])) return NULL;
    WTWorld *w=calloc(1,sizeof(*w)); if(!w)return NULL;
    w->signature=UINT64_C(14695981039346656037); w->n=(uint32_t)n;w->regionsOnly=regionsOnly;
    if(!n)return w;
    w->v=calloc(n,sizeof(*w->v)); w->nodes=calloc(n*2-1,sizeof(*w->nodes));
    if(!regionsOnly){
        w->state=calloc(n,sizeof(*w->state));w->hits=calloc(n,sizeof(*w->hits));w->pending=calloc(n,sizeof(*w->pending));
    }
    SortKey *keys=calloc(n,sizeof(*keys));
    if(!w->v||!w->nodes||!keys||(!regionsOnly&&(!w->state||!w->hits||!w->pending)))goto bad;
    memcpy(w->v,v,n*sizeof(*v)); qsort(w->v,n,sizeof(*v),byID);
    for(size_t i=0;i<n;i++) {
        WTVolume a=w->v[i]; WTBox b=a.bounds;
        if(regionsOnly&&(a.once||a.delayTicks||a.cooldownTicks))goto bad;
        if(!a.id||!a.teams||!bound(targets,nt,a.target)||(i&&w->v[i-1].id==a.id))goto bad;
        signWord(&w->signature,a.id); signWord(&w->signature,a.target); signWord(&w->signature,a.teams);
        signWord(&w->signature,a.cooldownTicks); signWord(&w->signature,a.delayTicks); signWord(&w->signature,a.once); if(a.priority)signWord(&w->signature,a.priority);
        for(int d=0;d<3;d++) {
            if(axis(b.min,d)>=axis(b.max,d))goto bad;
            signWord(&w->signature,(uint32_t)axis(b.min,d)); signWord(&w->signature,(uint32_t)axis(b.max,d));
        }
        keys[i].vol=(uint32_t)i;
    }
    build(w,keys,w->n); free(keys); return w;
bad: free(keys); WTWorldDestroy(w); return NULL;
}
WTWorld *WTWorldCreate(const WTVolume *v,size_t n,const uint32_t *ids,size_t nt) {return createWorld(v,n,ids,nt,false);}
WTWorld *WTWorldCreateRegions(const WTVolume *v,size_t n,const uint32_t *ids,size_t nt) {return createWorld(v,n,ids,nt,true);}
void WTWorldDestroy(WTWorld *w) {
    if(w) { free(w->v); free(w->nodes); free(w->state); free(w->hits); free(w->pending); free(w); }
}
size_t WTWorldVolumeCount(const WTWorld *w) { return w?w->n:0; }
uint64_t WTWorldTick(const WTWorld *w) { return w?w->tick:0; }
static bool inside(WTBox b,WTPoint p) {
    return p.x>b.min.x&&p.x<b.max.x&&p.y>b.min.y&&p.y<b.max.y&&p.z>b.min.z&&p.z<b.max.z;
}
static bool containsFace(WTBox b,WTPoint p) {
    return p.x>=b.min.x&&p.x<=b.max.x&&p.y>=b.min.y&&p.y<=b.max.y&&p.z>=b.min.z&&p.z<=b.max.z;
}
static void locate(const WTWorld *w,uint32_t index,WTPoint p,uint32_t teams,const WTVolume **best) {
    const Node *n=w->nodes+index;if(!containsFace(n->box,p))return;
    if(n->left!=n->right) {locate(w,n->left,p,teams,best);locate(w,n->right,p,teams,best);return;}
    const WTVolume *v=w->v+n->left,*b=*best;
    if((v->teams&teams)&&(!b||v->priority<b->priority||(v->priority==b->priority&&v->id<b->id)))*best=v;
}
bool WTWorldTrackPoint(const WTWorld *w,WTContact *previous,WTPoint p,
                       uint32_t actor,uint32_t teams,uint64_t t,WTDispatch dispatch,void *ctx) {
    if(!w||!previous||!actor||!teams||!dispatch)return false;
    const WTVolume *v=NULL;if(w->n)locate(w,0,p,teams,&v);
    uint32_t target=v?v->target:0;
    if(previous->target!=target) {
        previous->target=target;
        dispatch(ctx,(WTEvent){v?v->id:0,target,actor,t});
    }
    return true;
}
static bool clip(WTBox b,WTPoint p,WTPoint q,double *entry) {
    double lo=0.0,hi=1.0;
    for(int d=0;d<3;d++) {
        double a=axis(p,d),v=(double)axis(q,d)-a,x=axis(b.min,d),y=axis(b.max,d);
        if(!v) { if(a<=x||a>=y)return false; continue; }
        double t=(x-a)/v,u=(y-a)/v; if(t>u) { double s=t; t=u; u=s; }
        if(t>lo)lo=t;
        if(u<hi)hi=u;
        if(lo>=hi)return false;
    }
    *entry=lo; return true;
}
static void query(WTWorld *w,uint32_t i,WTPoint p,WTPoint q,uint32_t teams,uint32_t *count) {
    Node n=w->nodes[i]; double t;
    if(!clip(n.box,p,q,&t))return;
    if(n.left!=n.right) { query(w,n.left,p,q,teams,count); query(w,n.right,p,q,teams,count); return; }
    uint32_t v=n.left; WTVolume a=w->v[v]; State s=w->state[v];
    if((teams&a.teams)&&!s.queued&&!(a.once&&s.fired)&&w->tick>=s.next&&!inside(n.box,p))
        w->hits[(*count)++]=(Hit){v,a.id,t};
}
static uint64_t plus(uint64_t t,uint32_t dt) { return t>UINT64_MAX-dt ? UINT64_MAX : t+dt; }
static bool earlier(Pending a,Pending b) { return a.due<b.due||(a.due==b.due&&a.id<b.id); }
static void push(WTWorld *w,Pending p) {
    uint32_t i=w->pendingCount++;
    while(i&&earlier(p,w->pending[(i-1)/2])) { w->pending[i]=w->pending[(i-1)/2]; i=(i-1)/2; }
    w->pending[i]=p;
}
static Pending pop(WTWorld *w) {
    Pending p=w->pending[0],x=w->pending[--w->pendingCount]; uint32_t i=0;
    while(i<w->pendingCount/2) {
        uint32_t child=2*i+1;
        if(child+1<w->pendingCount&&earlier(w->pending[child+1],w->pending[child]))child++;
        if(!earlier(w->pending[child],x))break;
        w->pending[i]=w->pending[child]; i=child;
    }
    w->pending[i]=x; return p;
}
static void drain(WTWorld *w,uint64_t tick,WTDispatch dispatch,void *ctx) {
    w->tick=tick;
    while(w->pendingCount&&w->pending[0].due<=tick) {
        Pending p=pop(w); w->state[p.vol].queued=false;
        dispatch(ctx,(WTEvent){p.id,w->v[p.vol].target,p.actor,p.due});
    }
}
bool WTWorldAdvance(WTWorld *w,uint64_t t,WTDispatch f,void *ctx) {
    if(!w||w->regionsOnly||!f||w->busy||t<w->tick)return false;
    w->busy=true; drain(w,t,f,ctx); w->busy=false; return true;
}
bool WTWorldMove(WTWorld *w,uint32_t actor,uint32_t teams,WTPoint p,WTPoint q,uint64_t t,WTDispatch f,void *ctx) {
    if(!w||w->regionsOnly||!f||!actor||!teams||w->busy||t<w->tick)return false;
    w->busy=true; drain(w,t,f,ctx); uint32_t count=0;
    if(w->n)query(w,0,p,q,teams,&count);
    if(count>1)orderHits(w->hits,count);
    for(uint32_t i=0;i<count;i++) {
        uint32_t j=w->hits[i].vol; WTVolume a=w->v[j]; State *s=w->state+j;
        s->fired=true; s->next=plus(t,a.cooldownTicks);
        if(a.delayTicks&&t!=UINT64_MAX) { s->queued=true; push(w,(Pending){j,a.id,actor,plus(t,a.delayTicks)}); }
        else f(ctx,(WTEvent){a.id,a.target,actor,t});
    }
    w->busy=false; return true;
}
static void put(uint8_t *p,uint64_t v,int n) { for(int i=0;i<n;i++)p[i]=(uint8_t)(v>>(i*8)); }
static uint64_t get(const uint8_t *p,int n) { uint64_t v=0; for(int i=0;i<n;i++)v|=(uint64_t)p[i]<<(i*8); return v; }
size_t WTWorldSaveSize(const WTWorld *w) { return w&&!w->regionsOnly?24+(size_t)w->n*32:0; }
bool WTWorldSave(const WTWorld *w,void *bytes,size_t size) {
    if(!w||w->regionsOnly||w->busy||!bytes||size!=WTWorldSaveSize(w))return false;
    uint8_t *b=bytes; memset(b,0,size); memcpy(b,"WT01",4);
    put(b+4,w->n,4); put(b+8,w->signature,8); put(b+16,w->tick,8);
    for(uint32_t i=0;i<w->n;i++) {
        uint8_t *r=b+24+(size_t)i*32; State s=w->state[i];
        put(r,w->v[i].id,4); put(r+4,s.fired|(s.queued<<1),4); put(r+8,s.next,8);
    }
    for(uint32_t i=0;i<w->pendingCount;i++) {
        Pending p=w->pending[i]; uint8_t *r=b+24+(size_t)p.vol*32;
        put(r+16,p.actor,4); put(r+24,p.due,8);
    }
    return true;
}
bool WTWorldRestore(WTWorld *w,const void *bytes,size_t size) {
    const uint8_t *b=bytes;
    if(!w||w->regionsOnly||w->busy||!b||size!=WTWorldSaveSize(w)||memcmp(b,"WT01",4)||
       get(b+4,4)!=w->n||get(b+8,8)!=w->signature)return false;
    uint64_t t=get(b+16,8);
    for(uint32_t i=0;i<w->n;i++) {
        const uint8_t *r=b+24+(size_t)i*32; uint32_t f=(uint32_t)get(r+4,4),actor=(uint32_t)get(r+16,4);
        uint64_t next=get(r+8,8),due=get(r+24,8);
        if(get(r,4)!=w->v[i].id||get(r+20,4)||f==2||f>3||(!f&&next)||next>plus(t,w->v[i].cooldownTicks)||
           (f==3?(!actor||!w->v[i].delayTicks||due<=t||due>plus(t,w->v[i].delayTicks)):(actor||due)))return false;
    }
    w->tick=t; w->pendingCount=0;
    for(uint32_t i=0;i<w->n;i++) {
        const uint8_t *r=b+24+(size_t)i*32; uint8_t flags=r[4];
        w->state[i]=(State){get(r+8,8),flags&1,(flags>>1)&1};
        if(flags&2)push(w,(Pending){i,w->v[i].id,(uint32_t)get(r+16,4),get(r+24,8)});
    }
    return true;
}
