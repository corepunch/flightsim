#import "BSPGridLight.h"
#import "BSPFormat.h"
#import <math.h>
#import <float.h>

// Quake III v46: world model bounds (lump 7), entity text (0) and RGB
// ambient[3] / RGB directional[3] / two quantized spherical angles (15).
// All decoding and interpolation is independent of the BSP render atlas.
static simd_float3 GridSpacing(NSData *file, Lump entities) {
    simd_float3 spacing={64,64,128};
    if (!BSPRange(entities.offset, entities.length, file.length)) return (simd_float3){0};
    NSData *text=[file subdataWithRange:NSMakeRange(entities.offset, entities.length)];
    NSString *source=[[NSString alloc] initWithData:text encoding:NSISOLatin1StringEncoding];
    NSRange end=[source rangeOfString:@"}"];
    if (end.location==NSNotFound) return (simd_float3){0};
    NSString *world=[source substringToIndex:end.location];
    NSRange key=[world rangeOfString:@"\"gridsize\"" options:NSCaseInsensitiveSearch];
    if (key.location==NSNotFound) return spacing;
    NSScanner *scanner=[NSScanner scannerWithString:[world substringFromIndex:NSMaxRange(key)]];
    if (![scanner scanString:@"\"" intoString:NULL]) return (simd_float3){0};
    float component[3];
    for (int i=0;i<3;i++) if (![scanner scanFloat:&component[i]] || !isfinite(component[i]) || component[i]<1 || component[i]>65536) return (simd_float3){0};
    if (![scanner scanString:@"\"" intoString:NULL]) return (simd_float3){0};
    return (simd_float3){component[0],component[1],component[2]};
}

@implementation BSPGridLight {
    NSData *_file;
    NSUInteger _offset;
    float _scale;
    simd_float3 _origin, _spacing;
    simd_int3 _counts;
}

- (instancetype)initWithFile:(NSData *)file scale:(float)scale {
    if (!(self=[super init])) return nil;
    if (!isfinite(scale)||scale<=0||file.length<8+17*sizeof(Lump)) return nil;
    const uint8_t *bytes=file.bytes;
    int32_t version; memcpy(&version,bytes+4,4);
    if (memcmp(bytes,"IBSP",4)||version!=46) return nil;
    Lump lumps[17];memcpy(lumps,bytes+8,sizeof(lumps));
    for (int i=0;i<17;i++) if (!BSPRange(lumps[i].offset,lumps[i].length,file.length)) return nil;
    if (lumps[7].length<40 || !lumps[15].length || lumps[15].length%8) return nil;
    float bounds[6];memcpy(bounds,bytes+lumps[7].offset,sizeof(bounds));
    for (int i=0;i<3;i++) if (!isfinite(bounds[i])||!isfinite(bounds[i+3])||bounds[i]>bounds[i+3]) return nil;
    simd_float3 step=GridSpacing(file,lumps[0]);
    if (simd_reduce_min(step)<=0) return nil;
    NSUInteger total=1,available=(NSUInteger)lumps[15].length/8;
    for (int i=0;i<3;i++) {
        double first=ceil((double)bounds[i]/step[i]),last=floor((double)bounds[i+3]/step[i]);
        double count=last-first+1;
        if (count<1 || count>INT32_MAX || count>available || total>available/(NSUInteger)count || fabsl(first*step[i])>FLT_MAX) return nil;
        _counts[i]=(int)count;total*=(NSUInteger)count;_origin[i]=(float)(first*step[i]);
    }
    if (total!=available) return nil;
    _file=file;_offset=lumps[15].offset;_spacing=step;_scale=scale;
    return self;
}

- (BOOL)sampleLightAt:(simd_float3)point result:(WorldLightSample *)result {
    if (!result||!isfinite(point.x)||!isfinite(point.y)||!isfinite(point.z)) return NO;
    *result=(WorldLightSample){0};
    simd_float3 q=((simd_float3){point.x,-point.z,point.y}*_scale-_origin)/_spacing;
    simd_float3 end=simd_make_float3(_counts.x-1,_counts.y-1,_counts.z-1);
    // Do not leak the edge of a station into unrelated sector-space positions.
    if (simd_reduce_min(q)<-1 || simd_reduce_max(q-end)>1) return NO;
    q=simd_clamp(q,(simd_float3){0},end);
    simd_int3 a=(simd_int3){(int)floorf(q.x),(int)floorf(q.y),(int)floorf(q.z)};
    simd_float3 fraction=q-simd_make_float3(a.x,a.y,a.z);
    float total=0,rayTotal=0;
    simd_float3 ambient={0},direct={0},ray={0};
    const uint8_t *grid=(const uint8_t *)_file.bytes+_offset;
    for (int corner=0;corner<8;corner++) {
        simd_int3 index=a;float weight=1;
        for (int i=0;i<3;i++) {
            BOOL upper=(corner&(1<<i))!=0;
            if (upper && index[i]+1<_counts[i]) index[i]++;
            weight*=upper?fraction[i]:1-fraction[i];
        }
        if (weight<=0) continue;
        NSUInteger address=((NSUInteger)index.z*_counts.y+index.y)*_counts.x+index.x;
        const uint8_t *p=grid+8*address;
        if (!(p[0]||p[1]||p[2])) continue; // invalid/embedded probes are not darkness
        simd_float3 a=(simd_float3){p[0],p[1],p[2]}/255.f,d=(simd_float3){p[3],p[4],p[5]}/255.f;
        ambient+=a*weight;direct+=d*weight;total+=weight;
        float polar=p[6]*(2*M_PI/256),azimuth=p[7]*(2*M_PI/256);
        simd_float3 direction={sinf(polar)*cosf(azimuth),cosf(polar),-sinf(polar)*sinf(azimuth)};
        float energy=weight*simd_reduce_max(d);ray+=direction*energy;rayTotal+=energy;
    }
    if (total<1.e-6f) return NO;
    float len=simd_length(ray),coherence=rayTotal>1.e-6f?fminf(1,len/rayTotal):0;
    // At opposing-light transitions the average direction may cancel. Return
    // its noncoherent component as diffuse ambient instead of a flipping ray.
    result->ambient=ambient/total+direct/total*((1-coherence)*.25f);
    result->directed=direct/total*coherence;
    result->direction=len>1.e-6f?ray/len:(simd_float3){0,1,0};
    return YES;
}
@end
