#import "DStationRooms.h"
#import "WorldTriggers.h"
#import "ActionBindings.h"
#import <math.h>

static int compareU32(const void *p,const void *q) {
    uint32_t a=*(const uint32_t*)p,b=*(const uint32_t*)q;return (a>b)-(a<b);
}
// Binary32 sign/magnitude: exponent+mantissa are monotonic in absolute value.
// This gives exact inclusive point comparisons, including a one-ULP step or
// negative zero, without rounding to millimetres. Never use these keys for a
// distance or sweep. Each source and queried point goes through the same map.
static int32_t scalarKey(float v) {
    uint32_t bits;memcpy(&bits,&v,4);
    int32_t magnitude=(int32_t)(bits&0x7fffffffu);
    return bits>>31?-magnitude:magnitude;
}
static WTPoint pointKey(simd_float3 p) {return (WTPoint){scalarKey(p.x),scalarKey(p.y),scalarKey(p.z)};}
static BOOL readPoint(id row,WTPoint *out) {
    if(![row isKindOfClass:NSArray.class]||[row count]!=3)return NO;
    simd_float3 p;for(int i=0;i<3;i++){if(![row[i] isKindOfClass:NSNumber.class])return NO;p[i]=[row[i] floatValue];if(!isfinite(p[i]))return NO;}
    *out=pointKey(p);return YES;
}
static uint32_t addBytes(uint32_t value,const void *bytes,size_t n) {
    const uint8_t *p=bytes;for(size_t i=0;i<n;i++)value=(value^p[i])*UINT32_C(16777619);return value;
}
static uint32_t hashKey(NSString *s) {
    NSData *utf8=[s dataUsingEncoding:NSUTF8StringEncoding];return addBytes(UINT32_C(2166136261),utf8.bytes,utf8.length);
}
static uint32_t hashPoint(uint32_t h,WTPoint p) {
    uint32_t xyz[]={(uint32_t)p.x,(uint32_t)p.y,(uint32_t)p.z};
    for(size_t i=0;i<3;i++)for(size_t k=0;k<4;k++){uint8_t b=(uint8_t)(xyz[i]>>(8*k));h=addBytes(h,&b,1);}
    return h;
}
@interface DStationRooms ()
- (void)receive:(WTEvent)e;
@end
static void publishRoom(void *ctx,WTEvent e){[(__bridge DStationRooms*)ctx receive:e];}
@implementation DStationRooms {
    WTWorld *_world;WTContact _contact;WTPoint _last;BOOL _sampled;
    NSDictionary<NSNumber *,NSString *> *_names;FSActionHandler _enter;
    void (^_entered)(NSString *name);
}
- (void)dealloc{WTWorldDestroy(_world);}
- (instancetype)initWithZones:(NSArray *)zones entered:(void (^)(NSString *))entered {
    if(!(self=[super init])||![zones isKindOfClass:NSArray.class]||zones.count>UINT16_MAX)return nil;
    NSMutableData *source=[NSMutableData dataWithLength:zones.count*sizeof(WTVolume)];
    WTVolume *v=source.mutableBytes;NSMutableDictionary *names=[NSMutableDictionary new];
    for(NSUInteger i=0;i<zones.count;i++){
        NSDictionary *row=zones[i];if(![row isKindOfClass:NSDictionary.class])return nil;
        NSString *name=row[@"name"];if(![name isKindOfClass:NSString.class]||!name.length)return nil;
        if([name hasPrefix:@"{#"]&&[name hasSuffix:@"}"])name=[name substringWithRange:NSMakeRange(2,name.length-3)];
        if(!name.length||!readPoint(row[@"min"],&v[i].bounds.min)||!readPoint(row[@"max"],&v[i].bounds.max))return nil;
        uint32_t target=hashKey(name),sourceID=hashPoint(hashPoint(target,v[i].bounds.min),v[i].bounds.max);
        if(!target||!sourceID||(names[@(target)]&&![names[@(target)]isEqual:name]))return nil;
        v[i].id=sourceID;v[i].target=target;v[i].teams=1;v[i].priority=(uint16_t)i;names[@(target)]=name;
    }
    NSMutableData *targets=[NSMutableData dataWithLength:names.count*sizeof(uint32_t)];uint32_t *ids=targets.mutableBytes;
    NSUInteger j=0;for(NSNumber *k in names)ids[j++]=k.unsignedIntValue;
    if(j)qsort(ids,j,sizeof(*ids),compareU32);
    _world=WTWorldCreateRegions(v,zones.count,ids,names.count);if(!_world)return nil;
    _names=names.copy;_entered=[entered copy];
    FSActionBindings *actions=[FSActionBindings new];
    [actions registerName:@"enter-room" handler:^(id name,id host){
        DStationRooms *rooms=host;rooms->_current=name;if(rooms->_entered)rooms->_entered(name);
    }];
    _enter=[actions handlerNamed:@"enter-room"];return self;
}
- (void)receive:(WTEvent)e { _enter(e.target?_names[@(e.target)]:nil,self); }
static void readTarget(void *result,WTEvent e){*(uint32_t*)result=e.target;}
- (NSString *)nameAtSole:(simd_float3)p {
    if(!isfinite(p.x)||!isfinite(p.y)||!isfinite(p.z))return nil;
    WTPoint q=pointKey(p);if(_sampled&&_last.x==q.x&&_last.y==q.y&&_last.z==q.z)return _current;
    uint32_t target=0;WTContact scratch={0};WTWorldTrackPoint(_world,&scratch,q,1,1,0,readTarget,&target);
    return target?_names[@(target)]:nil;
}
- (void)sampleSole:(simd_float3)p {
    if(!isfinite(p.x)||!isfinite(p.y)||!isfinite(p.z))return;
    WTPoint q=pointKey(p);if(_sampled&&_last.x==q.x&&_last.y==q.y&&_last.z==q.z)return;
    _sampled=YES;_last=q;WTWorldTrackPoint(_world,&_contact,q,1,1,0,publishRoom,(__bridge void*)self);
}
@end
