#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import "../../../plugins/city/render/CityPropFile.h"
#import "../../../plugins/mesh/packed/SceneStatic.h"
#import "../../../plugins/buildings/src/LCBuilding.h"
#define CHECK(v) do{if(!(v)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#v);exit(1);}}while(0)
enum{W=384,H=256};static uint64_t vertices,groups,indices,rawBytes,bufferBytes,allocBytes,peakError,shots,edgeChanges;static unsigned failedViews;static double maxPosition,maxUV,totalMSE;
static uint32_t U(const uint8_t **p){uint32_t x;memcpy(&x,*p,4);*p+=4;return x;}
static NSArray<SCNGeometry*> *Control(NSURL *url,NSDictionary *finishes,NSArray *comp){
    NSData *file=[NSData dataWithContentsOfURL:url];CHECK(file.length);
    const uint8_t *p=file.bytes,*end=p+file.length;CHECK(U(&p)==0x35525048);
    NSMutableArray *out=[NSMutableArray array];
    id<MTLBuffer> lodBuffer=nil;NSUInteger offset=0;
    while(p<end){uint32_t n=U(&p),ng=U(&p),sum=0;NSMutableArray *m=[NSMutableArray array],*counts=[NSMutableArray array];
        for(uint32_t j=0;j<ng;j++){id mat=finishes[@(U(&p))];CHECK(mat);[m addObject:mat];unsigned ns=U(&p);sum+=ns;[counts addObject:@(ns)];}
        SCNGeometry *packed=comp[out.count];
        SCNGeometrySource *pos=[packed geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        MeshStaticPropStream *ps=MeshStaticPropData(packed);
        if(!ps||ps.count!=n||ps.byteLength!=16*n||ps.byteOffset!=offset)
            fprintf(stderr,"schema %s expected_n=%u stream=%p count=%lu logical=%lu offset=%lu actual-buffer=%lu scene-count=%ld\n",url.lastPathComponent.UTF8String,n,(__bridge void*)ps,(unsigned long)ps.count,(unsigned long)ps.byteLength,(unsigned long)ps.byteOffset,(unsigned long)ps.buffer.length,(long)pos.vectorCount);
        CHECK(ps&&ps.count==n&&ps.byteLength==16*n&&ps.byteOffset==offset);
        CHECK(MeshStaticPropData(MeshStaticPropCopy(packed))==ps);
        if(!lodBuffer){lodBuffer=ps.buffer;allocBytes+=ps.buffer.allocatedSize;}else CHECK(lodBuffer==ps.buffer);
        offset+=ps.byteLength;
        const uint8_t *v=p;p+=32*n;NSMutableArray *elems=[NSMutableArray array];NSUInteger j=0;
        for(NSNumber *c in counts){NSUInteger k=c.unsignedIntegerValue;NSData *idat=[NSData dataWithBytes:p length:2*k];p+=2*k;
            CHECK([[packed geometryElementAtIndex:j++].data isEqual:idat]);[elems addObject:[SCNGeometryElement geometryElementWithData:idat primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:k/3 bytesPerIndex:2]];}
        NSData *auth=[NSData dataWithBytes:v length:32*n];NSMutableData *color=[NSMutableData dataWithLength:16*n];simd_float4 *co=color.mutableBytes;
        for(unsigned i=0;i<n;++i){float f[8];memcpy(f,v+32*i,32);uint8_t ao=*p++;float g=ao/255.f;co[i]=(simd_float4){g,g,g,1};CHECK([ps visibility:i]==g);
            simd_float3 op={f[0],f[1],f[2]},on={f[3],f[4],f[5]};simd_float2 uv={f[6],f[7]};
            double pe=simd_reduce_max(simd_abs([ps point:i]-op));maxPosition=fmax(maxPosition,pe);
            CHECK(pe<=.500001/ps.positionTicks+FLT_EPSILON*fmaxf(1,simd_reduce_max(simd_abs(op))));CHECK(simd_reduce_max(simd_abs([ps normal:i]-on))<=.5001/127);
            double ue=simd_reduce_max(simd_abs([ps uv:i]-uv));maxUV=fmax(maxUV,ue); CHECK(ue<=.5001/MeshPropUVTicks);}
        while(((uintptr_t)(p-(const uint8_t*)file.bytes))%4)p++;
        NSArray *mean=@[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord];
        NSMutableArray *src=[NSMutableArray array];for(int i=0;i<3;i++)[src addObject:[SCNGeometrySource geometrySourceWithData:auth semantic:mean[i] vectorCount:n floatComponents:YES componentsPerVector:i==2?2:3 bytesPerComponent:4 dataOffset:12*i dataStride:32]];
        [src addObject:[SCNGeometrySource geometrySourceWithData:color semantic:SCNGeometrySourceSemanticColor vectorCount:n floatComponents:YES componentsPerVector:4 bytesPerComponent:4 dataOffset:0 dataStride:16]];
        SCNGeometry *g=[SCNGeometry geometryWithSources:src elements:elems];g.materials=m;[out addObject:g];
        CHECK(g.geometryElementCount==packed.geometryElementCount);vertices+=n;groups+=ng;indices+=sum;rawBytes+=(uint64_t)n*48;bufferBytes+=ps.byteLength;
    }CHECK(p==end&&out.count==comp.count&&offset<=lodBuffer.length);return out;
}
static NSDictionary *Mats(NSURL *data){
    NSArray *names=@[@"wood1",@"wood2",@"steel",@"fabric",@"steel",@"iron",@"steel",@"black",@"brass",@"post",@"cream",@"green",@"red",@"blue",@"iron",@"steel"];
    NSMutableDictionary *r=[NSMutableDictionary dictionary];
    for(int i=0;i<19;i++){NSString *n=names[i%names.count];SCNMaterial *m=[SCNMaterial material];m.name=n;m.lightingModelName=SCNLightingModelLambert;
        NSURL *url=[data URLByAppendingPathComponent:[NSString stringWithFormat:@"street-props/%@.jpg",n]];
        if(![[NSFileManager defaultManager]fileExistsAtPath:url.path])url=[data URLByAppendingPathComponent:@"street-props/steel.jpg"];
        m.diffuse.contents=url;m.diffuse.wrapS=m.diffuse.wrapT=SCNWrapModeRepeat;m.diffuse.mipFilter=SCNFilterModeLinear;m.doubleSided=YES;
        LCUseVertexVisibility(m,NO);r[@(i)]=m;
    }return r;
}
static NSData *Render(id<MTLDevice>device,SCNGeometry *mesh,BOOL packed,BOOL shadows,float angle,SCNVector3 lo,SCNVector3 hi,BOOL show){
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];SCNScene *scene=[SCNScene scene];r.scene=scene;scene.background.contents=[NSColor colorWithRed:.03 green:.04 blue:.08 alpha:1];
    SCNNode *obj=packed?MeshStaticPropNode(mesh):[SCNNode nodeWithGeometry:mesh];if(show)[scene.rootNode addChildNode:obj];
    simd_float3 mn=SCNVector3ToFloat3(lo),mx=SCNVector3ToFloat3(hi),extent=mx-mn,ctr=(mn+mx)*.5f;float size=fmaxf(.07f,simd_reduce_max(extent));
    SCNFloor *floor=[SCNFloor floor];floor.reflectivity=0;SCNMaterial *floorMat=[SCNMaterial material];floorMat.diffuse.contents=NSColor.grayColor;floor.materials=@[floorMat];
    SCNNode *ground=[SCNNode nodeWithGeometry:floor];ground.position=SCNVector3Make(0,mn.y-.002,0);[scene.rootNode addChildNode:ground];
    SCNNode *cam=[SCNNode node];cam.camera=[SCNCamera camera];cam.camera.fieldOfView=36;cam.camera.zNear=.01;cam.camera.zFar=size*20+5;
    cam.simdPosition=ctr+size*(simd_float3){1.8f*sinf(angle),.65f,1.8f*cosf(angle)};[cam lookAt:SCNVector3FromFloat3(ctr)];[scene.rootNode addChildNode:cam];r.pointOfView=cam;
    SCNNode *sun=[SCNNode node];sun.light=[SCNLight light];sun.light.type=SCNLightTypeDirectional;sun.light.intensity=850;sun.light.castsShadow=shadows;sun.light.shadowMapSize=CGSizeMake(1024,1024);sun.light.automaticallyAdjustsShadowProjection=NO;sun.light.orthographicScale=size*2.5;
    sun.light.zNear=.01;sun.light.zFar=size*10+5;sun.light.shadowMode=SCNShadowModeForward;sun.simdPosition=ctr+size*(simd_float3){-1.6f,2.1f,1.4f};[sun lookAt:SCNVector3FromFloat3(ctr)];[scene.rootNode addChildNode:sun];
    SCNNode *sky=[SCNNode node];sky.light=[SCNLight light];sky.light.type=SCNLightTypeAmbient;sky.light.intensity=350;[scene.rootNode addChildNode:sky];
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;id<MTLTexture> tex=[device newTextureWithDescriptor:d];id<MTLCommandQueue> queue=[device newCommandQueue];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    for(int i=0;i<3;i++){id<MTLCommandBuffer> cb=[queue commandBuffer];[r renderAtTime:0 viewport:CGRectMake(0,0,W,H) commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];CHECK(cb.status==MTLCommandBufferStatusCompleted);}
    NSMutableData *out=[NSMutableData dataWithLength:W*H*4];[tex getBytes:out.mutableBytes bytesPerRow:4*W fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];return out;
}
// Fix limits before looking at compact frames. The no-object capture supplies
// real object and shadow coverage; the floor/background must not dilute it.
static void Compare(NSData *a,NSData *b,NSData *empty,NSString *path,int lod,int shot){
    const uint8_t *x=a.bytes,*y=b.bytes,*z=empty.bytes;unsigned hist[256]={0};
    double ss=0;unsigned touched=0,maxd=0,large=0,covered=0,unionN=0,swaps=0,over8=0;
    for(int i=0;i<W*H;i++){
        unsigned largest=0,ac=0,bc=0;double err=0;
        for(int k=0;k<3;k++){
            unsigned e=abs((int)x[i*4+k]-(int)y[i*4+k]);err+=e*e;largest=MAX(largest,e);
            ac+=abs((int)x[i*4+k]-(int)z[i*4+k]);bc+=abs((int)y[i*4+k]-(int)z[i*4+k]);
        }
        BOOL ca=ac>15,cb=bc>15;
        if(ca||cb){unionN++;swaps+=ca!=cb;}
        if(!ca||!cb)continue;
        covered++;ss+=err;hist[largest]++;maxd=MAX(maxd,largest);touched+=largest!=0;
        over8+=largest>8;large+=largest>50;
    }
    CHECK(covered>100&&unionN>=covered);
    double mse=ss/(covered*3.);unsigned pc=0,j=0;for(;j<256&&pc+hist[j]<.99*covered;j++)pc+=hist[j];
    printf("view %s lod=%d pose=%d covered=%u union=%u swaps=%u changed=%u over8=%u over50=%u p99=%u max=%u rgba-rms=%.3f\n",path.UTF8String,lod,shot,covered,unionN,swaps,touched,over8,large,j,maxd,sqrt(mse));
    totalMSE+=mse;shots++;peakError=MAX(peakError,maxd);edgeChanges+=large;
    NSString *root=NSProcessInfo.processInfo.environment[@"OUTPUT_DIR"];if(root){for(int side=0;side<3;side++){NSString *name=[NSString stringWithFormat:@"%@-%d-%d-%@.bgra",path.lastPathComponent,lod,shot,side==2?@"empty":side?@"packed":@"source"];
        [(side==2?empty:side?b:a)writeToFile:[root stringByAppendingPathComponent:name] atomically:YES];}}
    // Enforce these consistently across both LODs, both angles and all assets;
    // a large difference on an edge remains visible in the receipts and PNGs.
    if(swaps>MAX(1,.0015*unionN)||j>3||over8>MAX(1,.005*covered)) {
        ++failedViews;fprintf(stderr,"REJECT %s lod=%d pose=%d (unaltered gates)\n",path.UTF8String,lod,shot);
    }
}
int main(int argc,char **argv){@autoreleasepool{
    setvbuf(stdout,NULL,_IOLBF,0);CHECK(argc==2);NSURL *root=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];id<MTLDevice>d=MTLCreateSystemDefaultDevice();CHECK(d);
    NSSet *selected=[NSSet setWithArray:@[@"street-props/hydrant",@"street-props/lampCobra",@"street-props/bench",@"industrial/industrialSilo",@"waterfront/linerPier",@"foliage/tree0"]];
    NSDirectoryEnumerator *en=[NSFileManager.defaultManager enumeratorAtPath:root.path];unsigned files=0;
    for(NSString *file in en)if([file.pathExtension isEqual:@"hprop"])@autoreleasepool{
        NSString *path=file.stringByDeletingPathExtension;NSDictionary *new=Mats(root),*old=Mats(root);
        NSArray *candidate=LCPackedPropFile(@[root],path,new,d),*control=Control([root URLByAppendingPathComponent:file],old,candidate);files++;
        if([selected containsObject:path])for(NSUInteger k=0;k<control.count;k++)for(int cam=0;cam<2;cam++)@autoreleasepool{
          SCNVector3 lo,hi;CHECK(MeshStaticPropBounds(control[k],&lo,&hi));float angle=.45f+2.25f*cam;
          NSData *a=Render(d,control[k],NO,YES,angle,lo,hi,YES),*b=Render(d,candidate[k],YES,YES,angle,lo,hi,YES);
          NSData *repeat=Render(d,control[k],NO,YES,angle,lo,hi,YES);CHECK([repeat isEqual:a]);
          NSData *absent=Render(d,control[k],NO,YES,angle,lo,hi,NO);const uint8_t *aa=a.bytes,*bb=absent.bytes;NSUInteger silhouette=0;
          for(NSUInteger i=0;i<W*H;i++)if(abs(aa[i*4]-bb[i*4])+abs(aa[i*4+1]-bb[i*4+1])+abs(aa[i*4+2]-bb[i*4+2])>15)silhouette++;
          CHECK(silhouette>100);Compare(a,b,absent,path,(int)k,cam);
        }
    }
    printf("source=%u files / %llu real vertices %llu groups %llu indices. Authored+oldAO %llu bytes; compact %llu bytes, measured MTL allocatedSize %llu. XYZ max %.8fm; UV %.8f; views=%llu rms=%.3f altered-by-50=%llu max=%llu\n",files,vertices,groups,indices,rawBytes,bufferBytes,allocBytes,maxPosition,maxUV,shots,sqrt(totalMSE/shots),edgeChanges,peakError);
    CHECK(files==72 && vertices==79674 && groups==455 && shots>=20 && failedViews==0);return 0;
}}
