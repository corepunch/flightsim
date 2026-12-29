#import "BSPGridLight.h"
#import <math.h>
#include <stdio.h>
#define CHECK(...) do { if(!( __VA_ARGS__)){fprintf(stderr,"grid test failed line %d: %s\n",__LINE__,#__VA_ARGS__);return 1;} } while(0)

// A minimal independent disk fixture for the grid ABI. No render geometry or
// synthetic lighting is ever added to the authored station packs.
static NSMutableData *Fixture(BOOL missing,BOOL custom){
    NSMutableData *b=[NSMutableData dataWithLength:144];
    const char magic[]="IBSP";memcpy(b.mutableBytes,magic,4);int32_t version=46;memcpy((uint8_t*)b.mutableBytes+4,&version,4);
    NSData *e=[(custom?@"{ \"classname\" \"worldspawn\" \"gridsize\" \"32 96 64\" }":@"{ \"classname\" \"worldspawn\" }") dataUsingEncoding:NSASCIIStringEncoding];
    int32_t lumps[17][2]={0};lumps[0][0]=(int)b.length;lumps[0][1]=(int)e.length;[b appendData:e];
    float model[10]={0,0,0,custom?32:64,custom?96:64,custom?64:128,0,0,0,0};lumps[7][0]=(int)b.length;lumps[7][1]=sizeof(model);[b appendBytes:model length:sizeof(model)];
    uint8_t probes[8][8];for(int i=0;i<8;i++){probes[i][0]=probes[i][1]=probes[i][2]=10+i*10;probes[i][3]=probes[i][4]=probes[i][5]=60;probes[i][6]=0;probes[i][7]=0;}
    if(missing)memset(probes[0],0,8);
    lumps[15][0]=(int)b.length;lumps[15][1]=sizeof(probes);[b appendBytes:probes length:sizeof(probes)];memcpy((uint8_t*)b.mutableBytes+8,lumps,sizeof(lumps));return b;
}
static BOOL Close(float a,float b){return fabsf(a-b)<.0002f;}
int main(int argc,char **argv){@autoreleasepool{
    WorldLightSample s;
    for(int custom=0;custom<2;custom++)for(int missing=0;missing<2;missing++){
        BSPGridLight *g=[[BSPGridLight alloc]initWithFile:Fixture(missing,custom) scale:32];CHECK(g);
        simd_float3 mid=custom?(simd_float3){.5,1,-1.5}:(simd_float3){1,2,-1};
        CHECK([g sampleLightAt:mid result:&s]);CHECK(Close(s.ambient.x,(missing?50:45)/255.f)&&Close(s.directed.x,60/255.f));CHECK(Close(s.direction.y,1));
        simd_float3 far=custom?(simd_float3){1,2,-3}:(simd_float3){2,4,-2};
        CHECK([g sampleLightAt:far result:&s]&&Close(s.ambient.x,80/255.f));
        CHECK(![g sampleLightAt:(simd_float3){100,100,100} result:&s]);
        CHECK(![g sampleLightAt:(simd_float3){NAN,0,0} result:&s]);
        CHECK(missing?![g sampleLightAt:(simd_float3){0,0,0} result:&s]:[g sampleLightAt:(simd_float3){0,0,0} result:&s]);
    }
    NSMutableData *axis=Fixture(NO,NO);uint8_t *raw=axis.mutableBytes;int32_t gridOffset;memcpy(&gridOffset,raw+8+15*8,4);
    // Polar quarter-turn and azimuth quarter-turn: map +Y is world -Z.
    for(int i=0;i<8;i++){raw[gridOffset+i*8+6]=64;raw[gridOffset+i*8+7]=64;}
    BSPGridLight *rotated=[[BSPGridLight alloc]initWithFile:axis scale:32];CHECK([rotated sampleLightAt:(simd_float3){1,2,-1} result:&s]&&Close(s.direction.z,-1)&&Close(s.direction.y,0));
    NSMutableData *bad=Fixture(NO,NO);int32_t n=56;memcpy((uint8_t*)bad.mutableBytes+8+15*8+4,&n,4);CHECK(![[BSPGridLight alloc]initWithFile:bad scale:32]);
    // Live final packed station probes, not our little parser fixture. The
    // two positions per map must be finite and reflect spatial change.
    if(argc==2){NSString *dir=[NSString stringWithUTF8String:argv[1]];
        NSArray *ids=@[@"drift",@"ship",@"freeport",@"helix",@"sluice",@"cinder"];
        simd_float3 a[]={{0,1,38},{0,1.60,9.87},{-3.55,.95,30.49},{-22,.95,18.9},{0,.95,12},{-18,.95,37.25}};
        simd_float3 b[]={{24,2.1,64},{0,1.60,26.29},{4.02,.95,31.9},{1.9,1.95,39.7},{-6,.95,34.8},{0,.95,8}};
        for(NSUInteger i=0;i<ids.count;i++){
            NSString *p=[dir stringByAppendingPathComponent:[ids[i] stringByAppendingPathExtension:@"bsp"]];NSData *d=[NSData dataWithContentsOfFile:p];BSPGridLight *g=[[BSPGridLight alloc]initWithFile:d scale:32];CHECK(g);WorldLightSample sa,sb;CHECK([g sampleLightAt:a[i] result:&sa]&&[g sampleLightAt:b[i] result:&sb]);CHECK(simd_length(sa.ambient-sb.ambient)+simd_length(sa.directed-sb.directed)>.001);
            CHECK(simd_length(sa.direction)>.99&&simd_length(sb.direction)>.99);
            printf("%s ambient %.4f/%.4f direct %.4f/%.4f spatial variation verified\n",[ids[i] UTF8String],simd_reduce_max(sa.ambient),simd_reduce_max(sb.ambient),simd_reduce_max(sa.directed),simd_reduce_max(sb.directed));
        }
    }
    puts("PASS custom and standard grid spacing, actual axis conversion, interpolation, invalid probes/bounds, malformed counts and six real station files");return 0;
}}
