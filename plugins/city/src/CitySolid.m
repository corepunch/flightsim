#import "CitySolid.h"
#import <malloc/malloc.h>

@interface LCSolidPointStore ()
- (BOOL)appendPoints:(const simd_float2 *)points count:(NSUInteger)count
                ends:(const NSUInteger *)ends loopCount:(NSUInteger)loops slice:(LCSolidSlice *)slice;
- (LCSolidPolygonView)view:(LCSolidSlice)slice;
@end

static void *Grow(void *base,size_t *capacity,size_t needed,size_t stride) {
    if (needed<=*capacity) return base;
    size_t max=SIZE_MAX/stride;
    if (needed>max) return NULL;
    size_t next=*capacity ?: MIN((size_t)256,max);
    while(next<needed) next=next>max/2 ? needed : next*2;
    void *result=realloc(base,next*stride);
    if(result)*capacity=next;
    return result;
}

@implementation LCSolidPointStore {
    simd_float2 *_points;
    uint32_t *_ends;
    size_t _pointCapacity, _endCapacity;
    uint32_t _pointCount, _loopEndCount;
    BOOL _sealed, _failed;
}
- (void)dealloc { free(_points); free(_ends); }
- (uint32_t)pointCount { return _pointCount; }
- (uint32_t)loopEndCount { return _loopEndCount; }
- (NSUInteger)logicalBytes { return (NSUInteger)_pointCount*sizeof(*_points)+(NSUInteger)_loopEndCount*sizeof(*_ends); }
- (NSUInteger)allocatedBytes { return (_points?malloc_size(_points):0)+(_ends?malloc_size(_ends):0); }
- (BOOL)isSealed { return _sealed; }
- (BOOL)appendPoints:(const simd_float2 *)points count:(NSUInteger)count
                ends:(const NSUInteger *)ends loopCount:(NSUInteger)loops slice:(LCSolidSlice *)slice {
    if (_sealed||_failed) return NO;
    NSUInteger storedEnds=loops>1?loops:0;
    if (count>UINT32_MAX-_pointCount || storedEnds>UINT32_MAX-_loopEndCount) { _failed=YES;return NO; }
    size_t nextPoint=(size_t)_pointCount+count,nextEnd=(size_t)_loopEndCount+storedEnds;
    simd_float2 *p=Grow(_points,&_pointCapacity,nextPoint,sizeof(*p));
    if(!p){_failed=YES;return NO;}_points=p;
    if(storedEnds){
        uint32_t *e=Grow(_ends,&_endCapacity,nextEnd,sizeof(*e));
        if(!e){_failed=YES;return NO;}_ends=e;
    }
    memcpy(_points+_pointCount,points,count*sizeof(*points));
    for(NSUInteger i=0;i<storedEnds;++i){
        NSUInteger end;memcpy(&end,(const uint8_t *)ends+i*sizeof(end),sizeof(end));
        _ends[_loopEndCount+i]=(uint32_t)end;
    }
    *slice=(LCSolidSlice){_pointCount,(uint32_t)count,_loopEndCount,(uint32_t)loops};
    _pointCount=(uint32_t)nextPoint;_loopEndCount=(uint32_t)nextEnd;
    return YES;
}
- (LCSolidPolygonView)view:(LCSolidSlice)slice {
    return (LCSolidPolygonView){_points+slice.firstPoint,slice.loopCount>1?_ends+slice.firstEnd:NULL,slice.pointCount,slice.loopCount};
}
- (BOOL)seal {
    if (_failed) return NO;
    if (!_sealed) {
        // Optional compacting shrink while no published view can borrow these
        // pointers. On allocation failure keep the already validated buffer.
        if (_pointCount&&_pointCapacity>_pointCount) {
            simd_float2 *p=realloc(_points,(size_t)_pointCount*sizeof(*p));
            if(p){_points=p;_pointCapacity=_pointCount;}
        }
        if (_loopEndCount&&_endCapacity>_loopEndCount) {
            uint32_t *e=realloc(_ends,(size_t)_loopEndCount*sizeof(*e));
            if(e){_ends=e;_endCapacity=_loopEndCount;}
        }
        _sealed=YES;
    }
    return YES;
}
@end

BOOL LCSolidRecordBlocks(LCSolidPointStore *store,LCSolidSlice slice,simd_float2 low,simd_float2 high,
                         simd_float2 p,float radius) {
    if(!LCInside(p,low-radius,high+radius))return NO;
    LCSolidPolygonView polygon=[store view:slice];const simd_float2 *points=polygon.points;
    uint32_t start=0;BOOL inside=NO;
    for(uint32_t loop=0;loop<polygon.loopCount;++loop){
        uint32_t end=LCSolidLoopEnd(polygon,loop);simd_float2 a=points[end-1];
        for(uint32_t i=start;i<end;++i){
            simd_float2 b=points[i],edge=b-a;
            float t=simd_clamp(simd_dot(p-a,edge)/fmaxf(simd_length_squared(edge),0.000001f),0,1);
            if(simd_distance_squared(p,a+edge*t)<=radius*radius)return YES;
            if((a.y>p.y)!=(b.y>p.y)&&p.x<a.x+edge.x*(p.y-a.y)/edge.y)inside=!inside;
            a=b;
        }
        start=end;
    }
    return inside;
}

@interface LCCitySolid ()
@property(nonatomic, nullable) LCRailWalkway *walkway;
@property(nonatomic) simd_float2 low, high;
@property(nonatomic) float bottom, top;
@end

@implementation LCCitySolid {
    LCSolidPointStore *_pointStore;
    LCSolidSlice _slice;
}
- (instancetype)initWithStore:(LCSolidPointStore *)store points:(const simd_float2 *)points
                         count:(NSUInteger)count ends:(const NSUInteger *)ends loopCount:(NSUInteger)loops
                        bottom:(float)bottom top:(float)top {
    if (!store||!points||!ends||count<3||count>UINT32_MAX||loops<1||loops>count/3||
        !isfinite(bottom)||!isfinite(top)||top<=bottom) return nil;
    NSUInteger start=0;
    for(NSUInteger i=0;i<loops;++i){
        NSUInteger end;memcpy(&end,(const uint8_t *)ends+i*sizeof(end),sizeof(end));
        if(end>count||end<start||end-start<3)return nil;
        start=end;
    }
    if(start!=count||!(self=[super init]))return nil;
    simd_float2 corner;memcpy(&corner,points,sizeof(corner));_low=_high=corner;
    for(NSUInteger i=0;i<count;++i){
        memcpy(&corner,(const uint8_t *)points+i*sizeof(corner),sizeof(corner));
        if(!isfinite(corner.x)||!isfinite(corner.y))return nil;
        _low=simd_min(_low,corner);_high=simd_max(_high,corner);
    }
    if(![store appendPoints:points count:count ends:ends loopCount:loops slice:&_slice])return nil;
    _pointStore=store;_bottom=bottom;_top=top;
    return self;
}
- (instancetype)initWithStore:(LCSolidPointStore *)store slice:(LCSolidSlice)slice
                           low:(simd_float2)low high:(simd_float2)high bottom:(float)bottom top:(float)top
                       walkway:(LCRailWalkway *)walkway {
    if(!store||slice.pointCount<3||slice.loopCount<1||slice.loopCount>slice.pointCount/3||
       slice.firstPoint>store.pointCount||slice.pointCount>store.pointCount-slice.firstPoint||
       (slice.loopCount>1&&(slice.firstEnd>store.loopEndCount||slice.loopCount>store.loopEndCount-slice.firstEnd))||
       !isfinite(low.x)||!isfinite(low.y)||!isfinite(high.x)||!isfinite(high.y)||
       !isfinite(bottom)||!isfinite(top)||top<=bottom||!LCInside(low,low,high)||!LCInside(high,low,high)||!(self=[super init]))return nil;
    _pointStore=store;_slice=slice;_low=low;_high=high;_bottom=bottom;_top=top;_walkway=walkway;
    return self;
}
- (instancetype)initWithPoints:(NSData *)points ends:(NSData *)ends bottom:(float)bottom top:(float)top {
    if(!points.length||points.length%sizeof(simd_float2)||!ends.length||ends.length%sizeof(NSUInteger))return nil;
    LCSolidPointStore *store=[LCSolidPointStore new];
    self=[self initWithStore:store points:points.bytes count:points.length/sizeof(simd_float2)
                       ends:ends.bytes loopCount:ends.length/sizeof(NSUInteger) bottom:bottom top:top];
    return self&&[store seal]?self:nil;
}
- (LCSolidPointStore *)pointStore { return _pointStore; }
- (LCSolidSlice)slice { return _slice; }
- (LCSolidPolygonView)polygon { return [_pointStore view:_slice]; }
// Compatibility/export snapshots retain the original full byte sequence and
// native NSUInteger loop-end convention. Collision never calls these getters.
- (NSData *)points {
    LCSolidPolygonView polygon=self.polygon;
    return [NSData dataWithBytes:polygon.points length:(NSUInteger)polygon.pointCount*sizeof(simd_float2)];
}
- (NSData *)ends {
    LCSolidPolygonView polygon=self.polygon;
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)polygon.loopCount*sizeof(NSUInteger)];
    NSUInteger *out=data.mutableBytes;
    for(uint32_t i=0;i<polygon.loopCount;++i)out[i]=LCSolidLoopEnd(polygon,i);
    return [data copy];
}
- (BOOL)blocks:(simd_float2)p radius:(float)radius {
    return LCSolidRecordBlocks(_pointStore,_slice,_low,_high,p,radius);
}
@end
