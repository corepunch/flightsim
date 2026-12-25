#import "BSPGeometry.h"
#import "BSPAuthoredVertices.h"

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

// A sparse direct-only texel must belong to a declared physical receiving
// face, and cannot be shared with another face through Q3's collapsed atlas.
// Reject ambiguous or stale channels rather than paint an unrelated surface.
static BOOL Q3DirectCharts(BSPDirectFixture *direct,const Q3Face *faces,int first,int count,
                           const Q3Vertex *vertices,int vertexCount,int lightCount,float scale) {
    if (!direct) return NO;
    NSMutableSet *facesSeen=[NSMutableSet set];
    NSMutableDictionary<NSNumber *,NSMutableIndexSet *> *used=[NSMutableDictionary dictionary];
    for (int i=first;i<first+count;i++) {
        Q3Face f=faces[i];
        BOOL receiver=[direct.faces containsObject:@(i)];
        NSArray *rows=direct.texels[@(f.lightmap)];
        if (!rows) { if (receiver) return NO; continue; }
        if (f.lightmap<0 || f.lightmap>=lightCount || !BSPRange(f.firstVertex,f.vertexCount,vertexCount) ||
            !f.vertexCount || (receiver && f.type!=1 && f.type!=2 && f.type!=3)) return NO;
        simd_float2 lo={FLT_MAX,FLT_MAX},hi={-FLT_MAX,-FLT_MAX};
        for (int j=0;j<f.vertexCount;j++) {
            Q3Vertex v=vertices[f.firstVertex+j];
            if (!Q3Finite(v)) return NO;
            if (receiver) {
                simd_float3 toLight=direct.source.origin-Q3Scene(Q3Vector(v.position))/scale;
                simd_float3 normal=Q3Scene(Q3Vector(v.normal));
                float distance=simd_length(toLight);
                // V1 uses standard Lambert reconstruction: its actual
                // receiving geometric normal must face the real source.
                if (distance<.01f || distance>direct.source.rangeMetres+.001f ||
                    simd_length_squared(normal)<.0001f ||
                    simd_dot(simd_normalize(normal),toLight/distance)<.01f) return NO;
            }
            simd_float2 p=simd_make_float2(v.light[0],v.light[1])*128.f-.5f;
            lo=simd_min(lo,p); hi=simd_max(hi,p);
        }
        BOOL touches=NO;
        for (NSArray *row in rows) {
            NSUInteger x=[row[0] unsignedIntegerValue], y=[row[1] unsignedIntegerValue];
            if (x<floorf(lo.x) || x>ceilf(hi.x) || y<floorf(lo.y) || y>ceilf(hi.y)) continue;
            if (!receiver) return NO;
            touches=YES;
            NSMutableIndexSet *seen=used[@(f.lightmap)];
            if (!seen) used[@(f.lightmap)]=seen=[NSMutableIndexSet indexSet];
            [seen addIndex:y*128+x];
        }
        if (receiver) {
            if (!touches) return NO;
            [facesSeen addObject:@(i)];
        }
    }
    if (![facesSeen isEqualToSet:direct.faces]) return NO;
    for (NSNumber *tile in direct.texels) if (used[tile].count!=direct.texels[tile].count) return NO;
    return YES;
}

static NSDictionary<NSNumber *,SCNMaterialProperty *> *Q3DirectAtlas(BSPDirectFixture *direct,
    NSArray *pages,NSDictionary *placements,NSArray *baseImages) {
    if (!direct) return nil;
    NSMutableDictionary<NSNumber *,NSMutableData *> *pixels=[NSMutableDictionary dictionary];
    for (NSNumber *lightmap in direct.texels) {
        NSArray *placement=placements[lightmap];
        if (!placement) return nil;
        NSNumber *page=placement[0];
        NSUInteger i=page.unsignedIntegerValue;
        if (i>=pages.count) return nil;
        CGImageRef image=(__bridge CGImageRef)baseImages[i];
        NSUInteger w=CGImageGetWidth(image),h=CGImageGetHeight(image);
        CGPoint origin; [placement[1] getValue:&origin size:sizeof origin];
        NSInteger ox=(NSInteger)floor(origin.x),oy=(NSInteger)floor(origin.y);
        if (ox<1 || oy<1 || ox+128>=w || oy+128>=h) return nil;
        NSMutableData *rgba=pixels[page];
        if (!rgba) pixels[page]=rgba=[NSMutableData dataWithLength:w*h*4];
        uint8_t *dst=rgba.mutableBytes;
        for (NSArray *row in direct.texels[lightmap]) {
            int u=[row[0] intValue],v=[row[1] intValue];
            // Reproduce the original page's one-luxel bilinear gutter.
            for (int dy=v==0?-1:0;dy<=(v==127?1:0);dy++)
                for (int dx=u==0?-1:0;dx<=(u==127?1:0);dx++) {
                    uint8_t *p=dst+4*((oy+v+dy)*w+ox+u+dx);
                    for (int k=0;k<3;k++) p[k]=[row[k+2] unsignedCharValue];
                    p[3]=255;
                }
        }
    }
    NSMutableDictionary *textures=[NSMutableDictionary dictionary];
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);
    for (NSNumber *page in pixels) {
        CGImageRef baseImage=(__bridge CGImageRef)baseImages[page.unsignedIntegerValue];
        NSUInteger w=CGImageGetWidth(baseImage),h=CGImageGetHeight(baseImage);
        CGDataProviderRef data=CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels[page]);
        CGImageRef image=CGImageCreate(w,h,8,32,w*4,space,(CGBitmapInfo)kCGImageAlphaNoneSkipLast,data,NULL,false,kCGRenderingIntentDefault);
        CGDataProviderRelease(data);
        if (!image) { CGColorSpaceRelease(space); return nil; }
        SCNMaterialProperty *directMap=[SCNMaterialProperty materialPropertyWithContents:(__bridge id)image];
        CGImageRelease(image);
        directMap.wrapS=directMap.wrapT=SCNWrapModeClamp;
        directMap.minificationFilter=directMap.magnificationFilter=SCNFilterModeLinear;
        directMap.mipFilter=SCNFilterModeNone;
        textures[page]=directMap;
    }
    CGColorSpaceRelease(space);
    return textures.copy;
}

// The worldspawn marker is written by the ordinary Q3Map2 map cook, not
// patched into a compiled file. A missing companion can never silently
// render an authored-float section using its compiler-preview byte colors.
static BOOL Q3AuthoredFormatMatches(NSData *file,Lump entities,WorldRenderLighting lighting) {
    BOOL needsFloat=lighting==WorldRenderLightingAuthoredFloatVertex;
    if(!entities.length)return !needsFloat;
    const uint8_t *start=(const uint8_t*)file.bytes+entities.offset;
    const uint8_t *end=memchr(start,'}',entities.length);
    if(!end)end=start+entities.length;
    const char key[]="\"_corepunch_authored_vertex_format\"";
    const char value[]="\"float4-v1\"";
    const size_t keyLength=sizeof(key)-1,valueLength=sizeof(value)-1;
    BOOL found=NO;
    // The usual baked path scans only worldspawn, with no text allocation.
    for(const uint8_t*p=start;(size_t)(end-p)>=keyLength;p++) {
        if(memcmp(p,key,keyLength))continue;
        if(found)return NO;
        found=YES;
        p+=keyLength;
        while(p<end && (*p==' '||*p=='\t'||*p=='\r'||*p=='\n'))p++;
        if((size_t)(end-p)<valueLength || memcmp(p,value,valueLength))return NO;
        p+=valueLength-1;
    }
    return found==needsFloat;
}

SCNNode *BSPQuake3World(NSData *file,float scale,BSPTextureMaterial resolve,BSPVisibility **visibility,BSPDirectFixture *direct,BSPMaterialBindings *bindings,WorldRenderLighting lighting,NSData *authoredVertexDocument) {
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
    BOOL lightmapped=lighting==WorldRenderLightingBaked;
    BOOL authoredFloat=lighting==WorldRenderLightingAuthoredFloatVertex;
    if (!lightmapped && ((lighting!=WorldRenderLightingAuthoredVertex && !authoredFloat) || lightCount || direct)) return nil;
    if (!Q3AuthoredFormatMatches(file,l[0],lighting)) return nil;
    const float *authored=authoredFloat?BSPReadAuthoredVertices(file,authoredVertexDocument,(NSUInteger)verticesCount):NULL;
    if (authoredFloat && !authored) return nil;
    if (direct && !Q3DirectCharts(direct,faces,models[0].first,models[0].count,vertices,verticesCount,lightCount,scale)) {
        NSLog(@"Ignored ambiguous optional BSP direct fixture charts");
        direct=nil;
    }
    NSMutableSet *renderedDirectFaces=[NSMutableSet set];
    // Live authored sections do not apply camera-only PVS to shadow casters.
    // Do not allocate an unused leaf membership tree or retain its mapped
    // source. The cooker still emits real Q3 VIS for future safe use.
    BSPVisibility *vis=lightmapped?[[BSPQuake3Visibility alloc] initWithFile:file]:nil;
    if (lightmapped && !vis) return nil;
    NSMutableArray<BSPLightmapPage *> *pages=lightmapped?[NSMutableArray arrayWithObject:[BSPLightmapPage new]]:nil;
    NSMutableDictionary<NSNumber *,NSArray *> *placements=lightmapped?[NSMutableDictionary dictionary]:nil;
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
        // The authored policy is specifically compiled model triangles,
        // never a baked brush/patch surface with inferred attributes.
        if (!lightmapped && (f.lightmap>=0 || f.type!=3)) return nil;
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
        NSUInteger page=0;
        simd_float2 origin=0;
        if (lightmapped) {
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
            page=[placement[0] unsignedIntegerValue]; CGPoint point;
            [placement[1] getValue:&point size:sizeof point];
            origin=simd_make_float2(point.x,point.y);
        }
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
        if (!batch) { batch=[[BSPDrawBatch alloc] initWithAuthoredUVs:NO vertexColors:YES lightmapped:lightmapped]; batch.name=name; batch.material=material; batch.page=page;
                      batches[key]=batch; }
        if (clusters.count) [batch.clusters addIndexes:clusters];
        else batch.alwaysVisible=YES;
        if ([direct.faces containsObject:@(i)]) {
            batch.receivesDirectFixture=YES;
            [renderedDirectFaces addObject:@(i)];
        }
        if (f.type==2) {
            enum { Steps=8 };
            for (int y=0;y<f.patch[1]-2;y+=2) for (int x=0;x<f.patch[0]-2;x+=2) {
                BSPVertex control[3][3];
                for (int v=0;v<3;v++) for (int u=0;u<3;u++)
                    control[v][u]=Q3Convert(vertices[f.firstVertex+(y+v)*f.patch[0]+x+u],scale,origin,f.lightmap>=0);
                if (batch.vertexCount>UINT32_MAX-(Steps+1)*(Steps+1)) return nil;
                uint32_t first=(uint32_t)(batch.vertexCount);
                for (int v=0;v<=Steps;v++) for (int u=0;u<=Steps;u++) {
                    BSPVertex rows[3];
                    for (int j=0;j<3;j++) rows[j]=Q3Blend(control[j][0],control[j][1],control[j][2],(float)u/Steps);
                    BSPVertex out=Q3Blend(rows[0],rows[1],rows[2],(float)v/Steps);
                    if (simd_length_squared(out.normal)>0) out.normal=simd_normalize(out.normal);
                    [batch appendVertex:out];
                }
                for (int v=0;v<Steps;v++) for (int u=0;u<Steps;u++) {
                    uint32_t a=first+v*(Steps+1)+u,b=a+1,c=a+Steps+1,d=c+1;
                    uint32_t tri[]={a,c,b,b,c,d}; [batch.indices appendBytes:tri length:sizeof tri];
                }
            }
        } else {
            if (batch.vertexCount>UINT32_MAX-(uint32_t)f.vertexCount) return nil;
            uint32_t first=(uint32_t)(batch.vertexCount);
            for (int j=0;j<f.vertexCount;j++) {
                BSPVertex out=Q3Convert(vertices[f.firstVertex+j],scale,origin,f.lightmap>=0);
                if(authored)memcpy(&out.color,authored+(NSUInteger)(f.firstVertex+j)*4,4*sizeof(float));
                [batch appendVertex:out];
            }
            if (lightmapped) {
                for (int j=0;j<f.indexCount;j++) {
                    uint32_t index=first+indices[f.firstIndex+j];[batch.indices appendBytes:&index length:sizeof index];
                }
            } else {
                // Q3 model input has opposite winding to the renderer's
                // original authored scene triangles. Reverse the compiled
                // order, not the artist's possibly independent shading
                // normal. The cooker verifies oriented source triangles.
                for (int j=0;j<f.indexCount;j+=3) {
                    const int32_t *source=indices+f.firstIndex+j;
                    uint32_t tri[]={first+source[0],first+source[2],first+source[1]};
                    [batch.indices appendBytes:tri length:sizeof tri];
                }
            }
        }
    }
    NSMutableArray *images=lightmapped?[NSMutableArray arrayWithCapacity:pages.count]:nil;
    if (lightmapped) {
        CGColorSpaceRef linearRGB=CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);
        for (BSPLightmapPage *page in pages) {
            id image=CFBridgingRelease([page newImageWithColorSpace:linearRGB]);
            if (!image) { CGColorSpaceRelease(linearRGB); return nil; }
            [images addObject:image];
        }
        CGColorSpaceRelease(linearRGB);
    }
    NSDictionary *directTextures=nil;
    if (direct && [renderedDirectFaces isEqualToSet:direct.faces])
        directTextures=Q3DirectAtlas(direct,pages,placements,images);
    SCNNode *node=[SCNNode node];
    for (NSString *key in [batches.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        BSPDrawBatch *batch=batches[key];
        if (lightmapped) [batch orientTrianglesToNormals];
        CGImageRef image=lightmapped?(__bridge CGImageRef)images[batch.page]:NULL;
        SCNNode *mesh=[batch nodeWithImage:image bindings:bindings];
        if (!mesh) return nil;
        [node addChildNode:mesh];
        if (batch.receivesDirectFixture)
            [direct registerReceiver:mesh irradiance:directTextures[@(batch.page)]];
        if (!batch.alwaysVisible) [vis registerNode:mesh clusters:batch.clusters];
    }
    [vis finishRegistration];
    *visibility=lightmapped?vis:nil;
    return node;
}
