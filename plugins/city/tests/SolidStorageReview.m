// Native typed collision owner contract, no world renderer or private assets.
#import "../src/CitySolid.h"
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);} } while(0)

static void EqualPolygon(LCCitySolid *solid,const simd_float2 *points,NSUInteger count,const NSUInteger *ends,NSUInteger loops) {
    LCSolidPolygonView view=solid.polygon;
    CHECK(view.pointCount==count&&view.loopCount==loops);
    CHECK(memcmp(view.points,points,count*sizeof(*points))==0);
    CHECK((view.loopEnds==NULL)==(loops==1));
    for(uint32_t i=0;i<view.loopCount;++i)CHECK(LCSolidLoopEnd(view,i)==ends[i]);
    NSData *p=solid.points,*e=solid.ends;
    CHECK(p.length==count*sizeof(*points)&&memcmp(p.bytes,points,p.length)==0);
    CHECK(e.length==loops*sizeof(*ends)&&memcmp(e.bytes,ends,e.length)==0);
}
int main(void){@autoreleasepool{
    const simd_float2 quad[]={{0,0},{4,0},{4,4},{0,4}};
    const simd_float2 hole[]={{0,0},{10,0},{10,10},{0,10},{3,3},{7,3},{7,7},{3,7}};
    const NSUInteger four=4,holeEnds[]={4,8},badEnds[]={3,7};
    __weak LCSolidPointStore *weakStore=nil;
    LCCitySolid *escaped=nil;
    @autoreleasepool{
        LCSolidPointStore *store=[LCSolidPointStore new];weakStore=store;
        LCCitySolid *box=[[LCCitySolid alloc]initWithStore:store points:quad count:4 ends:&four loopCount:1 bottom:-1 top:4];
        LCCitySolid *ring=[[LCCitySolid alloc]initWithStore:store points:hole count:8 ends:holeEnds loopCount:2 bottom:-2 top:8];
        CHECK(box&&ring&&box.pointStore==ring.pointStore&&store.pointCount==12&&store.loopEndCount==2);
        EqualPolygon(box,quad,4,&four,1);EqualPolygon(ring,hole,8,holeEnds,2);
        CHECK(simd_all(box.low==((simd_float2){0,0}))&&simd_all(box.high==((simd_float2){4,4}))&&box.bottom==-1&&box.top==4);
        CHECK([box blocks:((simd_float2){2,2}) radius:0]&&![box blocks:((simd_float2){5,2}) radius:0]);
        CHECK([box blocks:((simd_float2){4.05f,2}) radius:.1f]);
        CHECK([ring blocks:((simd_float2){1,1}) radius:0]&&![ring blocks:((simd_float2){5,5}) radius:0]);
        CHECK([ring blocks:((simd_float2){3.05f,5}) radius:.1f]);
        CHECK(![[LCCitySolid alloc]initWithStore:store points:hole count:8 ends:badEnds loopCount:2 bottom:0 top:4]);
        CHECK(![[LCCitySolid alloc]initWithStore:store points:quad count:4 ends:&four loopCount:1 bottom:4 top:4]);
        const simd_float2 invalid[]={{0,0},{INFINITY,0},{4,4},{0,4}};
        CHECK(![[LCCitySolid alloc]initWithStore:store points:invalid count:4 ends:&four loopCount:1 bottom:0 top:4]);
        CHECK(store.pointCount==12&&store.loopEndCount==2);
        // Force repeated table growth. Escaped solids retain offsets, not
        // pointers into a reallocating builder.
        for(int i=0;i<600;++i)@autoreleasepool{
            LCCitySolid *other=[[LCCitySolid alloc]initWithStore:store points:quad count:4 ends:&four loopCount:1 bottom:0 top:2];
            CHECK(other&&other.pointStore==store);if(i%57==0)EqualPolygon(box,quad,4,&four,1);
        }
        CHECK(store.pointCount==2412&&store.loopEndCount==2&&store.logicalBytes==2412*sizeof(simd_float2)+2*sizeof(uint32_t));
        CHECK([store seal]&&store.sealed&&[store seal]&&store.allocatedBytes>=store.logicalBytes);
        EqualPolygon(box,quad,4,&four,1);EqualPolygon(ring,hole,8,holeEnds,2);
        CHECK(![[LCCitySolid alloc]initWithStore:store points:quad count:4 ends:&four loopCount:1 bottom:0 top:2]&&store.pointCount==2412);
        escaped=box;
    }
    @autoreleasepool{CHECK(weakStore&&escaped.pointStore==weakStore);EqualPolygon(escaped,quad,4,&four,1);escaped=nil;}
    CHECK(!weakStore);
    // The historical NSData initializer still owns an immutable snapshot,
    // even if its caller mutates the original source after construction.
    NSMutableData *p=[NSMutableData dataWithBytes:quad length:sizeof(quad)],*e=[NSMutableData dataWithBytes:&four length:sizeof(four)];
    LCCitySolid *standalone=[[LCCitySolid alloc]initWithPoints:p ends:e bottom:0 top:4];CHECK(standalone&&standalone.pointStore.sealed);
    memset(p.mutableBytes,0,p.length);memset(e.mutableBytes,0,e.length);EqualPolygon(standalone,quad,4,&four,1);
    CHECK(![[LCCitySolid alloc]initWithPoints:[NSData dataWithBytes:quad length:sizeof(quad)-1] ends:e bottom:0 top:4]);
    printf("PASS typed solid storage: exact quad/multiloop bytes, hole/edge contacts, reallocating builder, implicit loop, immutable seal, source snapshot and weak release.\n");
    return 0;
}}
