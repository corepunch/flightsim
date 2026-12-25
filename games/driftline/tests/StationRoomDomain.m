#import "../cgame/DStationRooms.h"
#include <stdio.h>
#include <math.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
static simd_float3 point(NSArray *v){return (simd_float3){[v[0]floatValue],[v[1]floatValue],[v[2]floatValue]};}
// Independent copy of the pre-plugin authored inclusive, first-wins zone test.
static NSString *original(NSArray *zones,simd_float3 feet) {
    for(NSDictionary *row in zones){simd_float3 lo=point(row[@"min"]),hi=point(row[@"max"]);
        if(simd_all(feet>=lo)&&simd_all(feet<=hi)){
            NSString *s=row[@"name"];return [s hasPrefix:@"{#"]?[s substringWithRange:NSMakeRange(2,s.length-3)]:s;}}
    return nil;
}
static BOOL same(NSString *a,NSString *b){return a==b||[a isEqual:b];}
int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc==2);NSUInteger samples=0,transitions=0,volumeCount=0;
    for(NSString *level in @[@"drift",@"ship",@"helix",@"freeport",@"cinder",@"sluice"]){@autoreleasepool{
        NSString *file=[[@(argv[1]) stringByAppendingPathComponent:level] stringByAppendingPathExtension:@"json"];
        NSDictionary *map=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file] options:0 error:NULL];
        NSArray *zones=map[@"zones"];CHECK(zones.count);volumeCount+=zones.count;
        __block NSUInteger callbacks=0;__block NSString *received=nil;
        DStationRooms *rooms=[[DStationRooms alloc]initWithZones:zones entered:^(NSString *name){++callbacks;received=name;}];CHECK(rooms);
        __block NSString *last=nil;__block NSUInteger checked=0;
        void (^probe)(simd_float3)=^(simd_float3 at){
            NSString *want=original(zones,at);NSUInteger count=callbacks;
            CHECK(same([rooms nameAtSole:at],want)&&count==callbacks);
            [rooms sampleSole:at];[rooms sampleSole:at];
            CHECK(same(rooms.current,want)&&same(received,want)&&callbacks==count+!same(want,last));
            last=want;++checked;
        };
        for(NSDictionary *row in zones){
            simd_float3 a=point(row[@"min"]),b=point(row[@"max"]);
            float axis[3][7];for(int i=0;i<3;i++){float k[]={nextafterf(a[i],-INFINITY),a[i],nextafterf(a[i],INFINITY),
                (a[i]+b[i])*.5f,nextafterf(b[i],-INFINITY),b[i],nextafterf(b[i],INFINITY)};
                memcpy(axis[i],k,sizeof k);}
            for(int x=0;x<7;x++)for(int y=0;y<7;y++)for(int z=0;z<7;z++)
                probe((simd_float3){axis[0][x],axis[1][y],axis[2][z]});
        }
        samples+=checked;transitions+=callbacks;
    }}
    CHECK(volumeCount==38&&samples==38*343&&transitions>1000);
    printf("PASS Driftline: six real maps, %lu authored regions, %lu exact points, %lu actual entry/exit actions; zero differences at faces, seams, overlaps, one-ULP neighbours and signed zero.\n",(unsigned long)volumeCount,(unsigned long)samples,(unsigned long)transitions);return 0;
}}
