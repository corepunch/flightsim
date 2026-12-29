#import "Review.h"

// Evaluate a vertex bake against today's exact resident R8 volume on the
// actual indexed render triangles, including zero-at-corners/mid-face crowns.
// A collision box, a synthetic mesh and an aggregate all-zero percentile all
// conceal this class of regression. This is diagnostic only; no art is altered.
typedef struct {
    const uint8_t *bytes;
    int width,height,depth;
    simd_float2 low,scale;
} Field;
typedef struct {
    uint64_t triangles,probes,affected,aboveTwoPercent,aboveFivePercent,missedCrown;
    uint64_t noCanopy,certifiedActive,needsSurfaceSample;
    uint64_t errorBins[256];
    float worst;
    simd_float3 point;
    NSInteger slot,cell;
} Errors;

static float Texel(Field f,int x,int z,int y) {
    if((unsigned)x>=(unsigned)f.width || (unsigned)z>=(unsigned)f.height || (unsigned)y>=(unsigned)f.depth) return 0;
    return f.bytes[((size_t)y*f.height+z)*f.width+x]*(1.f/255.f);
}
static float Sample(Field f,simd_float3 p) {
    simd_float2 xz=(p.xz-f.low)*f.scale-.5f;
    // Original sampler coordinate: (worldY / 2 + .5) / 16; texel-center space below.
    simd_float3 c={xz.x,xz.y,p.y*.5f};
    simd_int3 i=simd_make_int3(floorf(c.x),floorf(c.y),floorf(c.z));
    simd_float3 t=c-__builtin_convertvector(i,simd_float3);
    float v=0;
    for(int y=0;y<2;++y) for(int z=0;z<2;++z) for(int x=0;x<2;++x)
        v+=Texel(f,i.x+x,i.y+z,i.z+y)*(x?t.x:1-t.x)*(z?t.y:1-t.y)*(y?t.z:1-t.z);
    return v;
}
// A sufficient bound over the *entire* triangle, not just seven probes.
// Each trilinear derivative lies between the neighboring voxel edge slopes.
// For barycentric weights and an axis range R, sum(w*abs(v_i-p)) <= R/2.
// R8 vertex rounding contributes at most half a byte of coverage.
static void Classify(Field f,simd_float3 a,simd_float3 b,simd_float3 c,Errors *s) {
    simd_float3 wmin=simd_min(a,simd_min(b,c)),wmax=simd_max(a,simd_max(b,c));
    simd_float3 mn={(wmin.x-f.low.x)*f.scale.x-.5f,(wmin.z-f.low.y)*f.scale.y-.5f,wmin.y*.5f};
    simd_float3 mx={(wmax.x-f.low.x)*f.scale.x-.5f,(wmax.z-f.low.y)*f.scale.y-.5f,wmax.y*.5f};
    const simd_int3 dims={f.width,f.height,f.depth};
    simd_int3 lo,hi;
    for(int k=0;k<3;++k) {
        if(mx[k]<=-1 || mn[k]>=dims[k]){s->noCanopy++;return;}
        lo[k]=MAX(-1,(int)floorf(mn[k]));hi[k]=MIN(dims[k],(int)ceilf(mx[k]));
    }
    float minValue=1,maxValue=0;
    simd_float3 slope={0,0,0};
    for(int y=lo.z;y<=hi.z;++y)for(int z=lo.y;z<=hi.y;++z)for(int x=lo.x;x<=hi.x;++x) {
        float v=Texel(f,x,z,y);minValue=fminf(minValue,v);maxValue=fmaxf(maxValue,v);
        if(x<hi.x)slope.x=fmaxf(slope.x,fabsf(v-Texel(f,x+1,z,y)));
        if(z<hi.y)slope.y=fmaxf(slope.y,fabsf(v-Texel(f,x,z+1,y)));
        if(y<hi.z)slope.z=fmaxf(slope.z,fabsf(v-Texel(f,x,z,y+1)));
    }
    if(maxValue==0){s->noCanopy++;return;}
    float bound=fminf(maxValue-minValue,.5f*simd_dot(mx-mn,slope))+.5f/255.f;
    if(bound<=.02f)s->certifiedActive++;else s->needsSurfaceSample++;
}
static simd_float3 Position(const float *vertices,uint32_t index) {
    const float *v=vertices+index*(LCMeshStride/sizeof(float));
    return simd_make_float3(v[0],v[1],v[2]);
}
static void CheckMesh(LCMesh *mesh, NSArray<SCNMaterial *> *palette,Field f,NSInteger cell,Errors *s) {
    if (!mesh) return;
    const float *vertices=mesh.vertices.bytes;
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    NSMutableData *storage=[NSMutableData dataWithLength:count];
    uint8_t *baked=storage.mutableBytes;
    for(NSUInteger i=0;i<count;++i) baked[i]=(uint8_t)lroundf(255*Sample(f,Position(vertices,(uint32_t)i)));
    // Include edge midpoints as well as interior sites; these are sampled
    // errors, not an assertion of an analytic worst-case bound.
    static const float pairs[][2]={{0,.5},{.5,0},{.5,.5},{1.f/3,1.f/3},{.125,.125},{.75,.125},{.125,.75}};
    for(LCMeshGroup *g in mesh.groups) {
        ReviewRequire(g.slot>=0 && (NSUInteger)g.slot<palette.count,@"Invalid material slot");
        if ([palette[g.slot].lightingModelName isEqual:SCNLightingModelConstant]) continue;
        const uint32_t *idx=g.indices.bytes;
        for(NSUInteger j=0;j<g.indices.length/sizeof(*idx);j+=3) {
            uint32_t a=idx[j],b=idx[j+1],c=idx[j+2];
            ReviewRequire(a<count && b<count && c<count,@"Invalid triangle");
            simd_float3 A=Position(vertices,a),B=Position(vertices,b),C=Position(vertices,c);
            s->triangles++;Classify(f,A,B,C,s);
            for(unsigned k=0;k<sizeof(pairs)/sizeof(*pairs);++k) {
                float u=pairs[k][0],v=pairs[k][1],q=1-u-v;
                simd_float3 p=A*q+B*u+C*v;
                float expected=Sample(f,p),actual=(baked[a]*q+baked[b]*u+baked[c]*v)/255.f;
                float e=fabsf(actual-expected);s->probes++;
                if (fmaxf(expected,actual)<.01f) continue;
                s->affected++;s->errorBins[MIN(255,(int)ceilf(255*e))]++;
                s->aboveTwoPercent+=e>.02f; s->aboveFivePercent+=e>.05f;
                s->missedCrown+=expected>.20f && actual<.02f;
                if(e>s->worst){s->worst=e;s->point=p;s->slot=g.slot;s->cell=cell;}
            }
        }
    }
}
static float Percentile(const Errors *s,double fraction) {
    if(!s->affected) return 0;
    uint64_t sum=0;
    for(int i=0;i<256;++i){sum+=s->errorBins[i];if(sum>=ceil(s->affected*fraction))return i/255.f;}
    return 1;
}
int main(int argc,const char *argv[]) { @autoreleasepool {
    if(argc!=2 && argc!=3) return 2;
    LCCityMap *city=(LCCityMap *)ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]).city;
    NSArray *palette=ReviewPalette(city);
    @autoreleasepool {
        NSArray *buildings=LCBuildingLightPalette(palette,city);
        SCNMaterial *concrete=buildings[8];
        for (NSNumber *slot in @[@48,@65,@79,@80,@88,@94,@96,@98,@99,@101,@102])
            ReviewRequire(buildings[slot.unsignedIntegerValue]==concrete,@"Reserved street slot must resolve to the concrete receiver");
        SCNMaterial *skyline;
        @autoreleasepool { skyline=buildings[12]; }
        NSUInteger fit=LCMeshFittedFacadeStart+LCFacadeChoices(12,0).firstObject.unsignedIntegerValue;
        ReviewRequire(skyline==buildings[fit] && skyline==buildings[20],@"Lighting copies must survive source retirement across aliases");
        ReviewRequire(buildings[7]==buildings[78] && buildings[7]!=buildings[8],@"Street trim aliases must preserve identity");
    }
    SCNMaterial *receiver=LCCityMaterial(0xffffff,NO);
    SCNMaterial *separate=[receiver copy],*flat=LCCityMaterial(0xffffff,YES);
    NSArray *lit=LCBuildingLightPalette(@[receiver,receiver,separate,flat],city);
    SCNMaterial *shaded=lit[0];
    ReviewRequire(shaded!=receiver && lit[1]==shaded && lit[2]!=shaded && lit[3]==flat,
                  @"Aliased palette slots should share one shaded copy, distinct inputs stay distinct, flat stays flat");
    SCNMaterialProperty *sampler=[shaded valueForKey:@"treeShade"];
    id<MTLTexture> tex=sampler.contents;
    ReviewRequire(tex && tex.pixelFormat==MTLPixelFormatR8Unorm && tex.depth==16,@"Existing canopy texture required as independent reference");
    size_t row=tex.width,plane=row*tex.height,length=plane*tex.depth;
    __attribute__((objc_precise_lifetime)) id<MTLBuffer> data=[tex.device newBufferWithLength:length options:MTLResourceStorageModeShared];
    id<MTLCommandQueue> queue=[tex.device newCommandQueue];
    id<MTLCommandBuffer> copy=[queue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[copy blitCommandEncoder];
    ReviewRequire(data && blit,@"Cannot read back actual canopy");
    [blit copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(tex.width,tex.height,tex.depth) toBuffer:data
        destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:plane];
    [blit endEncoding];[copy commit];[copy waitUntilCompleted];
    ReviewRequire(copy.status==MTLCommandBufferStatusCompleted,copy.error.localizedDescription ?: @"Canopy readback failed");
    Field field={data.contents,(int)tex.width,(int)tex.height,(int)tex.depth,city.low,
        (simd_float2){tex.width,tex.height}/(city.high-city.low)};
    const uint8_t *raw=data.contents;NSUInteger nonzero=0;
    for(NSUInteger j=0;j<length;++j)nonzero+=raw[j]!=0;
    ReviewRequire(nonzero>0,@"No reference canopy on real map");
    NSInteger first=0,end=LCSurveyGridCount(city.grid);
    if(argc==3){first=[@(argv[2]) integerValue];ReviewRequire(first>=0 && first<end,@"Invalid cell");end=first+1;}
    printf("reference: %zux%zux%zu, %zu bytes, %zu occupied texels\n",(size_t)tex.width,(size_t)tex.height,(size_t)tex.depth,length,(size_t)nonzero);
    for(LCBuildingDetail level=LCBuildingDetailSkyline;level<=LCBuildingDetailClose;++level) {
        Errors s={0};
        for(NSInteger cell=first;cell<end;++cell) @autoreleasepool {
            NSError *err=nil;NSArray *plans=[city.architecture plansForKey:cell error:&err];
            ReviewRequire(plans!=nil,err.localizedDescription ?: @"Could not open plans");
            LCBuildingOutput *out=LCBuildingGenerateAtDetail(plans,level);
            CheckMesh(out.shell,palette,field,cell,&s);CheckMesh(out.upper,palette,field,cell,&s);CheckMesh(out.street,palette,field,cell,&s);
            // Balconies use their own palette, not the current canopy receiver.
        }
        printf("LOD %ld: %llu triangles, %llu probes, %llu canopy-relevant; coverage-error p95<=%.4f p99<=%.4f max=%.4f; >.02=%llu >.05=%llu missed-crowns=%llu; worst cell=%ld slot=%ld at (%.2f,%.2f,%.2f)\n",
            (long)level,s.triangles,s.probes,s.affected,Percentile(&s,.95),Percentile(&s,.99),s.worst,s.aboveTwoPercent,s.aboveFivePercent,s.missedCrown,(long)s.cell,(long)s.slot,s.point.x,s.point.y,s.point.z);
        printf("whole-triangle classification: %llu definitely empty, %llu potentially shaded certified <=.02, %llu require per-surface fallback or a tighter certificate; extra vertices: 0\n",
            s.noCanopy,s.certifiedActive,s.needsSurfaceSample);
        ReviewRequire(s.noCanopy+s.certifiedActive+s.needsSurfaceSample==s.triangles,@"Unaccounted triangles");
        fflush(stdout);
    }
    return 0;
} }
