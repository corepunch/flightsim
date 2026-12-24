#import "DWallInk.h"

typedef struct { simd_float2 xy, light; } InkCorner;
typedef struct { float p[3], uv[2], light[2]; } InkVertex;

static BOOL ReadFloats(SCNGeometrySource *stream, NSUInteger idx, size_t count, float *to) {
    if (!stream.floatComponents || stream.bytesPerComponent!=4 || stream.componentsPerVector<(NSInteger)count ||
        idx>=(NSUInteger)stream.vectorCount) return NO;
    size_t off=stream.dataOffset+idx*stream.dataStride;
    if(off>stream.data.length || stream.data.length-off<count*4) return NO;
    memcpy(to,(const uint8_t *)stream.data.bytes+off,count*4);
    return YES;
}
static int ClipEdge(const InkCorner *in,int n,InkCorner *out,int axis,float side,float bound) {
    int m=0;
    for(int i=0;i<n;++i) {
        const InkCorner a=in[(i+n-1)%n],b=in[i];
        float pa=bound-side*a.xy[axis],pb=bound-side*b.xy[axis];
        if((pa>=0)!=(pb>=0)) {
            const float t=pa/(pa-pb);
            out[m++]=(InkCorner){a.xy+t*(b.xy-a.xy),a.light+t*(b.light-a.light)};
        }
        if(pb>=0)out[m++]=b;
    }
    return m;
}
NSUInteger DPaintWall(SCNNode *bsp, id diffuseImage, NSString *label,
                      simd_float3 center, float yaw, simd_float2 extent) {
    if(!bsp || !diffuseImage || !(extent.x>0 && extent.y>0))return 0;
    const simd_float3 normal={sinf(yaw),0,cosf(yaw)},right={cosf(yaw),0,-sinf(yaw)};
    const simd_float3 up={0,1,0};
    const simd_float2 halfExtent=extent*.5f;
    // At most a few sign projections per station load; never per frame. Only
    // use source BSP batches, not already-projected ink nodes or movers.
    NSMutableArray<SCNNode *> *backings=[NSMutableArray array];
    [bsp enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if(n.geometry && ![n.name hasPrefix:@"wall-ink:"] && ![n.name hasPrefix:@"textures/drift-props/"] &&
           n.geometry.firstMaterial.multiply.mappingChannel==1 &&
           n.geometry.firstMaterial.multiply.contents) [backings addObject:n];
    }];
    NSUInteger total=0;
    for(SCNNode *node in backings) {
        SCNVector3 lo,hi;
        if ([node getBoundingBoxMin:&lo max:&hi]) {
            const simd_float3 e=simd_abs(right)*halfExtent.x+up*halfExtent.y+(simd_float3){.014f,.014f,.014f};
            if (hi.x<center.x-e.x||lo.x>center.x+e.x||hi.y<center.y-e.y||lo.y>center.y+e.y||
                hi.z<center.z-e.z||lo.z>center.z+e.z) continue;
        }
        SCNGeometry *g=node.geometry;
        SCNGeometrySource *p=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        SCNGeometrySource *ns=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
        NSArray *tex=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord];
        if(!p||!ns||tex.count<2)continue;
        // Station BSP batches are static in local station space; the root
        // itself can subsequently be transformed (for docking in space).
        NSMutableData *verts=[NSMutableData data];NSMutableData *indices=[NSMutableData data];
        for(SCNGeometryElement *elem in g.geometryElements) {
            if(elem.primitiveType!=SCNGeometryPrimitiveTypeTriangles || elem.bytesPerIndex!=4 ||
                !elem.data || elem.data.length<(NSUInteger)elem.primitiveCount*12)continue;
            const uint32_t *idcs=elem.data.bytes;
            for(NSInteger t=0;t<elem.primitiveCount;++t) {
                InkCorner a[12],b[12];
                BOOL ok=YES;
                for(int j=0;j<3;++j) {
                    const uint32_t i=idcs[t*3+j];float xyz[3],nor[3],uv[2];
                    if(!ReadFloats(p,i,3,xyz)||!ReadFloats(ns,i,3,nor)||
                       !ReadFloats(tex[1],i,2,uv)){ok=NO;break;}
                    simd_float3 q={xyz[0],xyz[1],xyz[2]},n={nor[0],nor[1],nor[2]};
                    q-=center;
                    if(simd_dot(n,normal)<.997f||fabsf(simd_dot(q,normal))>.012f){ok=NO;break;}
                    a[j]=(InkCorner){{simd_dot(q,right),q.y},{uv[0],uv[1]}};
                }
                if(!ok)continue;
                int count=ClipEdge(a,3,b,0,1,halfExtent.x);
                count=ClipEdge(b,count,a,0,-1,halfExtent.x);
                count=ClipEdge(a,count,b,1,1,halfExtent.y);
                count=ClipEdge(b,count,a,1,-1,halfExtent.y);
                if(count<3)continue;
                uint32_t start=(uint32_t)(verts.length/sizeof(InkVertex));
                for(int j=0;j<count;++j) {
                    const simd_float3 q=center+.003f*normal+right*a[j].xy.x+up*a[j].xy.y;
                    InkVertex v={{q.x,q.y,q.z},{.5f+a[j].xy.x/extent.x,.5f-a[j].xy.y/extent.y},{a[j].light.x,a[j].light.y}};
                    [verts appendBytes:&v length:sizeof(v)];
                }
                for(int j=1;j<count-1;j++){
                    simd_float2 s=a[j].xy-a[0].xy,u=a[j+1].xy-a[0].xy;
                    if(fabsf(s.x*u.y-u.x*s.y)<1e-6f)continue;
                    uint32_t tri[]={start,start+(uint32_t)j,start+(uint32_t)j+1};[indices appendBytes:tri length:sizeof(tri)];
                }
            }
        }
        if(!indices.length)continue;
        SCNGeometrySource *(^stream)(SCNGeometrySourceSemantic, NSUInteger,NSInteger)=^SCNGeometrySource *(SCNGeometrySourceSemantic semantic,NSUInteger offset,NSInteger components) {
            return [SCNGeometrySource geometrySourceWithData:verts semantic:semantic vectorCount:verts.length/sizeof(InkVertex)
                floatComponents:YES componentsPerVector:components bytesPerComponent:4 dataOffset:offset dataStride:sizeof(InkVertex)];
        };
        SCNGeometryElement *triangles=[SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:indices.length/12 bytesPerIndex:4];
        SCNGeometry *decal=[SCNGeometry geometryWithSources:@[stream(SCNGeometrySourceSemanticVertex,offsetof(InkVertex,p),3),
            stream(SCNGeometrySourceSemanticTexcoord,offsetof(InkVertex,uv),2),stream(SCNGeometrySourceSemanticTexcoord,offsetof(InkVertex,light),2)] elements:@[triangles]];
        SCNMaterial *ink=[SCNMaterial material];ink.name=@"wall-ink";
        ink.lightingModelName=SCNLightingModelConstant;ink.diffuse.contents=diffuseImage;
        ink.diffuse.minificationFilter=ink.diffuse.magnificationFilter=ink.diffuse.mipFilter=SCNFilterModeLinear;
        ink.diffuse.maxAnisotropy=4;ink.diffuse.wrapS=ink.diffuse.wrapT=SCNWrapModeClamp;
        SCNMaterialProperty *back=g.firstMaterial.multiply;
        ink.multiply.contents=back.contents;ink.multiply.mappingChannel=1;
        ink.multiply.minificationFilter=back.minificationFilter;ink.multiply.magnificationFilter=back.magnificationFilter;ink.multiply.mipFilter=back.mipFilter;
        ink.multiply.wrapS=ink.multiply.wrapT=SCNWrapModeClamp;
        ink.blendMode=SCNBlendModeAlpha;ink.transparencyMode=SCNTransparencyModeAOne;
        ink.writesToDepthBuffer=NO;decal.firstMaterial=ink;
        SCNNode *paint=[SCNNode nodeWithGeometry:decal];paint.name=[@"wall-ink:" stringByAppendingString:label];
        paint.castsShadow=NO;paint.renderingOrder=2;[node addChildNode:paint];total+=indices.length/12;
    }
    return total;
}
