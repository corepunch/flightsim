#import "Review.h"
#import <math.h>

typedef struct {float x,y,z,nx,ny,nz,u,v;} DV;
_Static_assert(sizeof(DV)==LCMeshStride,"must inspect the authored city mesh format");
static simd_float3 pos(DV v){return (simd_float3){v.x,v.y,v.z};}
static NSArray *arr(simd_float3 v){return @[@(v.x),@(v.y),@(v.z)];}
static BOOL clear(LCCityMap *city,simd_float3 eye,simd_float3 to){
    if(![city contains:eye.xz margin:.45f] || [city blocks:eye.xz radius:.35 altitude:eye.y travelHeight:nil])return NO;
    for(int s=1;s<7;s++){simd_float3 q=eye+(to-eye)*(s/8.f);if([city blocks:q.xz radius:.08 altitude:q.y travelHeight:nil])return NO;}
    return YES;
}
int main(int argc,char **argv){@autoreleasepool{
    ReviewRequire(argc==4,@"map, target sizes json, output json");LCCityMap *city=(id)ReviewWorld([NSURL fileURLWithPath:@(argv[1])]).city;
    NSDictionary *sources=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[2])] options:0 error:nil];
    NSArray *palette=ReviewPalette(city);NSMutableDictionary *found=[NSMutableDictionary dictionary];
    for(NSInteger cell=0;cell<LCSurveyGridCount(city.grid);cell++)@autoreleasepool{
        NSArray *plans=[city.architecture plansForKey:cell error:NULL];
        for(LCRegionalBuilding *plan in plans)@autoreleasepool{
            LCBuildingOutput *geometry=LCBuildingGenerateAtDetail(@[plan],LCBuildingDetailClose);
            for(id layer in @[geometry.shell?:NSNull.null,geometry.street?:NSNull.null,geometry.upper?:NSNull.null,geometry.balconies?:NSNull.null]){
                if(layer==NSNull.null)continue;LCMesh *mesh=layer;const DV *v=mesh.vertices.bytes;
                for(LCMeshGroup *g in mesh.groups){
                    if(g.slot<0 || g.slot>=palette.count)continue;SCNMaterial *material=palette[g.slot];NSString *name=material.name.lastPathComponent;
                    if(!name||!sources[name])continue; NSArray *record=sources[name]; float w=[record[0] floatValue],h=[record[1] floatValue];const uint32_t *idx=g.indices.bytes;
                    for(NSUInteger t=0;t<g.indices.length/sizeof(*idx);t+=3){
                        DV a=v[idx[t]],b=v[idx[t+1]],c=v[idx[t+2]];simd_float3 e1=pos(b)-pos(a),e2=pos(c)-pos(a);
                        simd_float3 n=simd_cross(e1,e2);float worldArea2=simd_length(n);if(worldArea2<.15f)continue;
                        // Actual UV-to-world area; skip repeating projections with no usable UV area.
                        float uvArea2=fabsf((b.u-a.u)*(c.v-a.v)-(b.v-a.v)*(c.u-a.u));if(uvArea2<.00001f)continue;
                        simd_float3 normal={a.nx,a.ny,a.nz};float xz=simd_length(normal.xz);if(xz<.4f)continue;
                        simd_float3 center=(pos(a)+pos(b)+pos(c))/3.f;simd_float2 dir=normal.xz/xz;
                        simd_float2 xp=center.xz+3.0f*dir;float bed=[city bed:xp];if(!isfinite(bed)||bed<-.2f)continue;
                        simd_float3 eye=LCAtHeight(xp,bed+1.65f);simd_float3 delta=eye-center;float distance=simd_length(delta);
                        if(distance<1 || distance>15 || simd_dot(delta/distance,normal)<.3f)continue;
                        // At 480px vertical ×60deg FOV; world surface and oblique projection measured independently.
                        float texelDensity=sqrtf(w*h*uvArea2/worldArea2);
                        float pxM=480.f/(2*tanf(M_PI/6)*distance);
                        float projectedRatio=pxM*sqrtf(fmaxf(.01f,simd_dot(delta/distance,normal)))/texelDensity;
                        NSDictionary *old=found[name]; if(old && [old[@"projectedPixelsPerTexel"] floatValue]>=projectedRatio)continue;
                        if(!clear(city,eye,center))continue;
                        found[name]=@{@"eye":arr(eye),@"aim":arr(center),@"texelsPerMetre":@(texelDensity),@"distanceMetres":@(distance),@"projectedPixelsPerTexel":@(projectedRatio),@"doubleTriangleAreaM2":@(worldArea2),@"class":record[2],@"dims":@[record[0],record[1]]};
                    }
                }
            }
        }
    }
    NSData *report=[NSJSONSerialization dataWithJSONObject:found options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
    ReviewRequire([report writeToFile:@(argv[3]) atomically:YES],@"cannot save measured density");
    ReviewRequire(found.count>12,@"insufficient real street level matches");
    printf("DENSITY %lu / %lu exact target source materials with unobstructed actual walk-height views; roof/nonvertical never fabricated\n",(unsigned long)found.count,(unsigned long)sources.count);
}return 0;}
