#import "../src/City.h"

static NSUInteger Triangles(LCMesh *mesh) {
    NSUInteger count=0;
    for (LCMeshGroup *g in mesh.groups) count+=g.indexCount/3;
    return count;
}

static simd_float3 Vertex(LCMesh *mesh,uint32_t index,int component) {
    float v[3];memcpy(v,(const uint8_t *)mesh.vertices.bytes+index*LCMeshStride+component*12,sizeof(v));
    return (simd_float3){v[0],v[1],v[2]};
}

static void Bounds(LCMesh *mesh,simd_float3 *low,simd_float3 *high) {
    *low=(simd_float3){INFINITY,INFINITY,INFINITY};*high=-*low;
    for (uint32_t i=0;i<mesh.vertices.length/LCMeshStride;i++) {
        simd_float3 p=Vertex(mesh,i,0);*low=simd_min(*low,p);*high=simd_max(*high,p);
    }
}

static void CheckMesh(LCMesh *mesh) {
    NSCAssert(mesh.vertices.length>0 && mesh.vertices.length%LCMeshStride==0,@"Empty bridge mesh");
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    NSCAssert(mesh.colors.length==count*16,@"Missing visibility");
    for (uint32_t i=0;i<count;i++) {
        simd_float3 p=Vertex(mesh,i,0),n=Vertex(mesh,i,1);
        float uv[2];memcpy(uv,(const uint8_t *)mesh.vertices.bytes+i*LCMeshStride+24,sizeof(uv));
        NSCAssert(isfinite(p.x)&&isfinite(p.y)&&isfinite(p.z)&&isfinite(uv[0])&&isfinite(uv[1])&&
                  fabsf(simd_length(n)-1)<.01f,@"Invalid vertex or photo coordinates");
    }
    NSMutableIndexSet *finishes=[NSMutableIndexSet indexSet];
    for (LCMeshGroup *g in mesh.groups) {
        NSCAssert(g.indexCount%3==0 && g.slot>=0 && g.slot<LCMeshMaterialCount(),@"Invalid finish/index stream");
        [finishes addIndex:g.slot];
        MeshIndexSpan indices=g.indexSpan;
        for (NSUInteger i=0;i<indices.count;i+=3) {
            uint32_t a=MeshIndexAt(indices,i),b=MeshIndexAt(indices,i+1),c=MeshIndexAt(indices,i+2);
            NSCAssert(a<count&&b<count&&c<count,@"Bridge index out of bounds");
            simd_float3 p=Vertex(mesh,a,0),q=Vertex(mesh,b,0),r=Vertex(mesh,c,0);
            simd_float3 face=simd_cross(q-p,r-p),normal=Vertex(mesh,a,1)+Vertex(mesh,b,1)+Vertex(mesh,c,1);
            NSCAssert(simd_length_squared(face)>1e-8f && simd_dot(face,normal)>0,@"Degenerate/inverted bridge triangle");
        }
    }
    NSCAssert(finishes.count>=4,@"Missing steel/stone photo finishes");
}

int main(void) {
    @autoreleasepool {
        // The rotated fixture matters: the construction must follow its
        // local axis and not rely on the current Smena X/Z coordinates.
        LCSuspensionBridge b={{37,-93},{207,62},10.5f,18,.15f,.85f,-2.f};
        NSCAssert(LCSuspensionValid(b),@"Valid bridge rejected");
        float height=LCSuspensionHeight(b);
        NSCAssert(height>23 && height<34,@"Implausible tower proportion");
        __block NSUInteger solids=0,overhead=0;
        LCSuspensionSolids(b,^(LCSuspensionSolid s) {
            ++solids;
            simd_float2 relative=s.center-b.start;
            float cross=fabsf(simd_dot(relative,s.right));
            NSCAssert(s.bottom<s.top && fabsf(simd_dot(s.along,s.right))<.001f,@"Invalid bridge solid");
            if (s.bottom<=b.deckLevel+4.5f && s.top>=b.deckLevel-.35f)
                NSCAssert(cross-s.halfAcross>=b.width*.5f-.015f,@"Blocked carriageway");
            if (s.bottom>=b.deckLevel+5.79f) ++overhead;
        });
        NSCAssert(solids==60 && overhead==48,@"Incomplete foundations/shafts/arch collision");

        NSUInteger budgets[2]={0};simd_float3 bounds[2][2];
        NSInteger (^keyAt)(simd_float2)=^NSInteger(simd_float2 p) {
            return ((NSInteger)floorf(p.x/50)+100)*1000+(NSInteger)floorf(p.y/50)+100;
        };
        for (int detail=0;detail<=1;detail++) {
            LCMeshBatch *full=[LCMeshBatch new];LCSuspensionDraw(full,b,-1,nil,detail);
            LCMesh *mesh=[full mesh];CheckMesh(mesh);budgets[detail]=Triangles(mesh);
            Bounds(mesh,&bounds[detail][0],&bounds[detail][1]);
            NSUInteger partitioned=0,cells=0;
            for (float x=0;x<=250;x+=50) for (float z=-150;z<=100;z+=50) {
                LCMeshBatch *part=[LCMeshBatch new];
                LCSuspensionDraw(part,b,keyAt((simd_float2){x+1,z+1}),keyAt,detail);
                if (!part.vertexCount) continue;
                partitioned+=Triangles(part.mesh);++cells;
            }
            NSCAssert(partitioned==budgets[detail] && cells>=5,@"Bridge cell duplication/missing parts");
            printf("Suspension %s: %lu triangles, %u vertices, %lu owned cells.\n",detail?"near":"far",
                   (unsigned long)budgets[detail],full.vertexCount,(unsigned long)cells);
        }
        NSCAssert(budgets[1]<14000 && budgets[0]<budgets[1]*.83f,@"High bridge budget or ineffective LOD");
        for (int i=0;i<2;i++) NSCAssert(simd_distance(bounds[0][i],bounds[1][i])<.15f,@"LOD silhouette jumps");
        printf("PASS: %lu solids (%lu overhead); bridge height %.2f m above deck, unobstructed carriageway, valid normals/UVs, matching LOD bounds.\n",
               (unsigned long)solids,(unsigned long)overhead,height);

        // Portal collar, trim, lamps and title must not intrude below the
        // clear 5.3 m rectangle on either direction of a rotated road.
        for (int end=-1;end<=1;end+=2) {
            simd_float3 mouth={14,11,-36};simd_float2 inward=simd_normalize((simd_float2){3.f*end,2.f*end});
            simd_float2 right={-inward.y,inward.x};
            LCMeshBatch *portal=[LCMeshBatch new];LCTunnelPortalDraw(portal,mouth,inward,18,5.3f,@"NORTH TUNNEL");
            LCMesh *mesh=portal.mesh;CheckMesh(mesh);
            for (uint32_t i=0;i<mesh.vertices.length/LCMeshStride;i++) {
                simd_float3 p=Vertex(mesh,i,0)-mouth;
                NSCAssert(fabsf(simd_dot(p.xz,right))>=8.995f || p.y>=5.299f,@"Portal trim intrudes into road clearance");
            }
            NSCAssert(Triangles(mesh)<200,@"Excessive portal trim geometry");
            printf("Portal %s: %lu triangles; entire vehicle throat clear.\n",end<0?"reverse":"forward",(unsigned long)Triangles(mesh));
        }
        // Check a long sloping tunnel split into small streamed spans. Trim
        // must never reach the lane markings (0.20 m from the wall) and
        // service equipment must stay within the physical ceiling.
        LCMeshBatch *details=[LCMeshBatch new];
        simd_float2 along=simd_normalize((simd_float2){3,-2}),right={-along.y,along.x};
        float run=860.f;
        for (float s=0;s<run;s+=5.f) {
            float t=fminf(s+5.f,run);simd_float2 a=along*s,b=along*t;
            LCTunnelWallDetails(details,(simd_float3){a.x,16-3.5f*s/run,a.y},(simd_float3){b.x,16-3.5f*t/run,b.y},
                                right,right,18,5.3f,s);
        }
        LCMesh *trim=details.mesh;CheckMesh(trim);
        for (uint32_t i=0;i<trim.vertices.length/LCMeshStride;i++) {
            simd_float3 p=Vertex(trim,i,0);float s=simd_dot(p.xz,along),y=p.y-(16-3.5f*s/run);
            NSCAssert(fabsf(simd_dot(p.xz,right))>=8.944f && y>=0 && y<=5.301f,
                      @"Tunnel service detail intrudes into lane/soffit");
        }
        NSCAssert(Triangles(trim)<3600,@"Tunnel trim exceeds low-poly budget");
        printf("Tunnel 860m service details: %lu triangles, <=56 mm wall inset, all lanes clear.\n",(unsigned long)Triangles(trim));
    }
}
