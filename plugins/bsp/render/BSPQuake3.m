#import "BSPGeometry.h"

static const float Q3DrawCellMeters=16.f; // Shared Q2/Q3 spatial grouping scale.

// Quake III's disk records are little-endian and aligned to four bytes.
typedef struct { char magic[4]; int32_t version; Lump lumps[17]; } Q3Header;
typedef struct { char name[64]; int32_t flags,contents; } Q3Shader;
typedef struct { float bounds[6]; int32_t first,count,brush,brushCount; } Q3Model;
typedef struct { float position[3],uv[2],light[2],normal[3]; uint8_t color[4]; } Q3Vertex;
typedef struct {
    int32_t shader,effect,type,firstVertex,vertexCount,firstIndex,indexCount,lightmap;
    int32_t lightStart[2],lightSize[2]; float origin[3],vectors[2][3],normal[3]; int32_t patch[2];
} Q3Face;

static simd_float3 Q3Vector(const float *v) { return simd_make_float3(v[0],v[1],v[2]); }
static simd_float3 Q3Scene(simd_float3 p) { return simd_make_float3(p.x,p.z,-p.y); }
static BOOL Q3Finite(Q3Vertex v) {
    for (int i=0;i<3;i++) if (!isfinite(v.position[i]) || !isfinite(v.normal[i]) || fabsf(v.position[i])>1.e7f) return NO;
    for (int i=0;i<2;i++) if (!isfinite(v.uv[i]) || !isfinite(v.light[i])) return NO;
    return YES;
}
static BSPVertex Q3Convert(Q3Vertex v,float scale,simd_float2 origin,BOOL lit) {
    simd_float3 normal=Q3Scene(Q3Vector(v.normal));
    if (simd_length_squared(normal)>0) normal=simd_normalize(normal);
    simd_float2 light=lit ? origin+simd_make_float2(v.light[0],v.light[1])*128.f-.5f : origin;
    simd_float4 color=lit ? simd_make_float4(1,1,1,1) :
        simd_make_float4(v.color[0],v.color[1],v.color[2],v.color[3])/255.f;
    return (BSPVertex){Q3Scene(Q3Vector(v.position))/scale,normal,simd_make_float2(v.uv[0],v.uv[1]),light,0,color};
}
static BSPVertex Q3Blend(BSPVertex a,BSPVertex b,BSPVertex c,float t) {
    float x=(1-t)*(1-t),y=2*t*(1-t),z=t*t;
    return (BSPVertex){a.position*x+b.position*y+c.position*z,a.normal*x+b.normal*y+c.normal*z,
        a.diffuse*x+b.diffuse*y+c.diffuse*z,a.light*x+b.light*y+c.light*z,0,
        a.color*x+b.color*y+c.color*z};
}

SCNNode *BSPQuake3World(NSData *file,float scale,BSPTextureMaterial resolve,BSPVisibility **visibility) {
    if (file.length<sizeof(Q3Header)) return nil;
    const uint8_t *base=file.bytes;
    const Q3Header *header=file.bytes;
    if (memcmp(header->magic,"IBSP",4) || header->version!=46) return nil;
    const Lump *l=header->lumps;
    for (int i=0;i<17;i++) if (!BSPRange(l[i].offset,l[i].length,file.length) || l[i].offset%4) return nil;
#define Q3RECORDS(name,type,index) \
    if (l[index].length%sizeof(type)) return nil; \
    const type *name=(const type *)(base+l[index].offset); \
    int name##Count=(int)(l[index].length/sizeof(type))
    Q3RECORDS(shaders,Q3Shader,1); Q3RECORDS(models,Q3Model,7); Q3RECORDS(vertices,Q3Vertex,10);
    Q3RECORDS(indices,int32_t,11); Q3RECORDS(faces,Q3Face,13);
#undef Q3RECORDS
    const int lightBytes=128*128*3;
    if (l[14].length%lightBytes || !modelsCount || !BSPRange(models[0].first,models[0].count,facesCount)) return nil;
    int lightCount=l[14].length/lightBytes;
    BSPVisibility *vis=[[BSPQuake3Visibility alloc] initWithFile:file];
    if (!vis) return nil;
    NSMutableArray<BSPLightmapPage *> *pages=[NSMutableArray arrayWithObject:[BSPLightmapPage new]];
    NSMutableDictionary<NSNumber *,NSArray *> *placements=[NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *,SCNMaterial *> *materials=[NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *omitted=[NSMutableSet set];
    NSMutableDictionary<NSString *,BSPDrawBatch *> *batches=[NSMutableDictionary dictionary];
    for (int i=models[0].first;i<models[0].first+models[0].count;i++) {
        Q3Face f=faces[i];
        if (!BSPRange(f.shader,1,shadersCount) || !BSPRange(f.firstVertex,f.vertexCount,verticesCount) ||
            !BSPRange(f.firstIndex,f.indexCount,indicesCount) || f.lightmap>=lightCount) return nil;
        if (f.type!=1 && f.type!=2 && f.type!=3) continue;
        if (f.type==2 && (f.patch[0]<3 || f.patch[1]<3 || !(f.patch[0]&1) || !(f.patch[1]&1) ||
            (int64_t)f.patch[0]*f.patch[1]!=f.vertexCount)) return nil;
        if (f.type!=2 && (f.indexCount%3 || !f.indexCount)) return nil;
        for (int j=0;j<f.vertexCount;j++) if (!Q3Finite(vertices[f.firstVertex+j])) return nil;
        for (int j=0;j<f.indexCount;j++) if (!BSPRange(indices[f.firstIndex+j],1,f.vertexCount)) return nil;
        Q3Shader shader=shaders[f.shader];
        if (shader.flags & (4|128)) continue;
        NSString *name=[[NSString alloc] initWithBytes:shader.name length:strnlen(shader.name,sizeof shader.name) encoding:NSASCIIStringEncoding];
        if (!name.length || name.isAbsolutePath || [name.pathComponents containsObject:@".."]) return nil;
        if ([omitted containsObject:name]) continue;
        SCNMaterial *material=materials[name];
        if (!material) {
            CGSize size=CGSizeZero;
            material=resolve(name,&size);
            if (!material) { [omitted addObject:name]; continue; }
            materials[name]=material;
        }
        NSNumber *lightKey=@(MAX(-1,f.lightmap));
        NSArray *placement=placements[lightKey];
        if (!placement) {
            simd_float2 origin;
            const uint8_t *rgb=f.lightmap<0 ? NULL : base+l[14].offset+(NSUInteger)f.lightmap*lightBytes;
            if (![pages.lastObject placeRGB:rgb width:128 height:128 origin:&origin]) {
                [pages addObject:[BSPLightmapPage new]];
                if (![pages.lastObject placeRGB:rgb width:128 height:128 origin:&origin]) return nil;
            }
            CGPoint point=CGPointMake(origin.x,origin.y);
            placement=@[@(pages.count-1),[NSValue valueWithBytes:&point objCType:@encode(CGPoint)]];
            placements[lightKey]=placement;
        }
        NSUInteger page=[placement[0] unsignedIntegerValue]; CGPoint point;
        [placement[1] getValue:&point size:sizeof point];
        simd_float2 origin=simd_make_float2(point.x,point.y);
        NSIndexSet *clusters=[vis clustersForFace:i];
        // A single face may touch many leaves. Grouping by the exact leaf set
        // produced thousands of SceneKit geometry batches in detailed maps. Use spatial cells
        // like the Quake II loader; the union can overdraw, never hide a face
        // belonging to a visible cluster. Faces outside clustered leaves stay visible.
        simd_float3 center=0;
        for (int j=0;j<f.vertexCount;j++) center+=Q3Vector(vertices[f.firstVertex+j].position);
        simd_float3 cell=center/(f.vertexCount*scale*Q3DrawCellMeters);
        NSString *key=[NSString stringWithFormat:@"%@/%lu/%.0f/%.0f/%.0f",name,(unsigned long)page,
                       floorf(cell.x),floorf(cell.y),floorf(cell.z)];
        BSPDrawBatch *batch=batches[key];
        if (!batch) { batch=[BSPDrawBatch new]; batch.name=name; batch.material=material; batch.page=page;
                      batch.vertexColors=YES; batches[key]=batch; }
        if (clusters.count) [batch.clusters addIndexes:clusters];
        else batch.alwaysVisible=YES;
        if (f.type==2) {
            enum { Steps=8 };
            for (int y=0;y<f.patch[1]-2;y+=2) for (int x=0;x<f.patch[0]-2;x+=2) {
                BSPVertex control[3][3];
                for (int v=0;v<3;v++) for (int u=0;u<3;u++)
                    control[v][u]=Q3Convert(vertices[f.firstVertex+(y+v)*f.patch[0]+x+u],scale,origin,f.lightmap>=0);
                if (batch.vertices.length/sizeof(BSPVertex)>UINT32_MAX-(Steps+1)*(Steps+1)) return nil;
                uint32_t first=(uint32_t)(batch.vertices.length/sizeof(BSPVertex));
                for (int v=0;v<=Steps;v++) for (int u=0;u<=Steps;u++) {
                    BSPVertex rows[3];
                    for (int j=0;j<3;j++) rows[j]=Q3Blend(control[j][0],control[j][1],control[j][2],(float)u/Steps);
                    BSPVertex out=Q3Blend(rows[0],rows[1],rows[2],(float)v/Steps);
                    if (simd_length_squared(out.normal)>0) out.normal=simd_normalize(out.normal);
                    [batch.vertices appendBytes:&out length:sizeof out];
                }
                for (int v=0;v<Steps;v++) for (int u=0;u<Steps;u++) {
                    uint32_t a=first+v*(Steps+1)+u,b=a+1,c=a+Steps+1,d=c+1;
                    uint32_t tri[]={a,c,b,b,c,d}; [batch.indices appendBytes:tri length:sizeof tri];
                }
            }
        } else {
            if (batch.vertices.length/sizeof(BSPVertex)>UINT32_MAX-(uint32_t)f.vertexCount) return nil;
            uint32_t first=(uint32_t)(batch.vertices.length/sizeof(BSPVertex));
            for (int j=0;j<f.vertexCount;j++) {
                BSPVertex out=Q3Convert(vertices[f.firstVertex+j],scale,origin,f.lightmap>=0);
                [batch.vertices appendBytes:&out length:sizeof out];
            }
            for (int j=0;j<f.indexCount;j++) { uint32_t index=first+indices[f.firstIndex+j]; [batch.indices appendBytes:&index length:sizeof index]; }
        }
    }
    NSMutableArray *images=[NSMutableArray arrayWithCapacity:pages.count];
    CGColorSpaceRef linearRGB=CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);
    for (BSPLightmapPage *page in pages) {
        id image=CFBridgingRelease([page newImageWithColorSpace:linearRGB]);
        if (!image) { CGColorSpaceRelease(linearRGB); return nil; }
        [images addObject:image];
    }
    CGColorSpaceRelease(linearRGB);
    SCNNode *node=[SCNNode node];
    for (NSString *key in [batches.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        BSPDrawBatch *batch=batches[key];
        BSPVertex *verts=batch.vertices.mutableBytes;
        uint32_t *tri=batch.indices.mutableBytes;
        NSUInteger count=batch.indices.length/sizeof(uint32_t);
        for (NSUInteger j=0;j<count;j+=3) {
            BSPVertex a=verts[tri[j]],b=verts[tri[j+1]],c=verts[tri[j+2]];
            simd_float3 normal=a.normal+b.normal+c.normal;
            if (simd_dot(simd_cross(b.position-a.position,c.position-a.position),normal)<0) {
                uint32_t swap=tri[j+1]; tri[j+1]=tri[j+2]; tri[j+2]=swap;
            }
        }
        SCNNode *mesh=[batch nodeWithImage:(__bridge CGImageRef)images[batch.page] authoredUVs:NO];
        [node addChildNode:mesh];
        if (!batch.alwaysVisible) [vis registerNode:mesh clusters:batch.clusters];
    }
    *visibility=vis;
    return node;
}
