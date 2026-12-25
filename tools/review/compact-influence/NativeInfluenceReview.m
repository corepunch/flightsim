#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <QuartzCore/QuartzCore.h>
#import "SkeletalCharacterMotion.h"
#define CHECK(v) do { if(!(v)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#v);exit(1);} } while(0)
enum { Bones=48,Rings=72,Sides=32,V=Rings*Sides,W=384,H=320 };
typedef struct {uint32_t bone;float weight,p[3],n[3];} Source;
static double CPU(void){return (double)clock()/CLOCKS_PER_SEC;}

static NSData *Pose(double phase,BOOL bind) {
    NSMutableData *ret=[NSMutableData dataWithLength:Bones*sizeof(simd_double4x4)];
    simd_double4x4 *m=ret.mutableBytes;
    for(unsigned b=0;b<Bones;b++){
        double t=(double)b/(Bones-1),a=bind?0:.013*sin(phase*2*M_PI+.8*t);
        m[b]=simd_matrix4x4(simd_quaternion(a,simd_normalize((simd_double3){.5,.1,1})));
        m[b].columns[3]=(simd_double4){0,b?1.8/(Bones-1):0,0,1};
        if(b)m[b]=simd_mul(m[b-1],m[b]);
    }
    return ret;
}
static SCNGeometry *Geometry(NSData *p,NSData *n,NSData *ix,BOOL flat){
    NSMutableArray *src=[NSMutableArray array];
    for(NSString *semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal]){
        NSData *bytes=[semantic isEqual:SCNGeometrySourceSemanticVertex]?p:n;
        [src addObject:[SCNGeometrySource geometrySourceWithData:bytes semantic:semantic vectorCount:V
            floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:0 dataStride:12]];
    }
    SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:ix primitiveType:SCNGeometryPrimitiveTypeTriangles
        primitiveCount:ix.length/6 bytesPerIndex:2];
    SCNMaterial *m=[SCNMaterial material];m.doubleSided=YES;m.lightingModelName=flat?SCNLightingModelConstant:SCNLightingModelLambert;
    m.diffuse.contents=flat?NSColor.whiteColor:[NSColor colorWithRed:.68 green:.53 blue:.33 alpha:1];
    SCNGeometry *g=[SCNGeometry geometryWithSources:src elements:@[e]];g.materials=@[m];return g;
}
static NSData *Render(id<MTLDevice>d,SCNGeometry *g,unsigned view){
    SCNRenderer *r=[SCNRenderer rendererWithDevice:d options:nil];SCNScene *scene=[SCNScene scene];scene.background.contents=NSColor.blackColor;r.scene=scene;
    SCNNode*obj=[SCNNode nodeWithGeometry:g];[scene.rootNode addChildNode:obj];
    SCNNode *cam=[SCNNode node];cam.camera=[SCNCamera camera];cam.camera.usesOrthographicProjection=YES;cam.camera.orthographicScale=1.13;
    cam.simdPosition=view?(simd_float3){1.25,1.4,-3.3}:(simd_float3){.8,1.2,3.3};
    [cam lookAt:SCNVector3Make(0,.85,0)];[scene.rootNode addChildNode:cam];r.pointOfView=cam;
    SCNNode*sun=[SCNNode node];sun.light=[SCNLight light];sun.light.type=SCNLightTypeDirectional;sun.light.intensity=850;
    sun.simdPosition=(simd_float3){-.8,1.6,1.4};[sun lookAt:SCNVector3Make(0,.7,0)];[scene.rootNode addChildNode:sun];
    SCNNode*ambient=[SCNNode node];ambient.light=[SCNLight light];ambient.light.type=SCNLightTypeAmbient;ambient.light.intensity=180;[scene.rootNode addChildNode:ambient];
    MTLTextureDescriptor*desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
    desc.storageMode=MTLStorageModeShared;desc.usage=MTLTextureUsageRenderTarget;id<MTLTexture> tex=[d newTextureWithDescriptor:desc];
    id<MTLCommandQueue> cq=[d newCommandQueue];id<MTLCommandBuffer> cb=[cq commandBuffer];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=tex;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    [r renderAtTime:0 viewport:CGRectMake(0,0,W,H) commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];
    CHECK(cb.status==MTLCommandBufferStatusCompleted);NSMutableData *bytes=[NSMutableData dataWithLength:W*H*4];
    [tex getBytes:bytes.mutableBytes bytesPerRow:W*4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];return bytes;
}
static void SaveInfluenceFrame(NSString*name,NSData*data){
    NSBitmapImageRep*rep=[[NSBitmapImageRep alloc]initWithBitmapDataPlanes:NULL pixelsWide:W pixelsHigh:H bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:4*W bitsPerPixel:32];
    const uint8_t *in=data.bytes;uint8_t *out=rep.bitmapData;
    for(unsigned i=0;i<W*H;i++){out[4*i]=in[4*i+2];out[4*i+1]=in[4*i+1];out[4*i+2]=in[4*i];out[4*i+3]=255;}
    NSString*root=NSProcessInfo.processInfo.environment[@"OUTPUT_DIR"];CHECK(root&&[[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:[root stringByAppendingPathComponent:name]atomically:YES]);
}
static void Compare(NSData*a,NSData*b,unsigned ti,unsigned view,BOOL mask){
    const uint8_t*x=a.bytes,*y=b.bytes;unsigned swaps=0,cover=0,hist[256]={0};double s=0;
    for(unsigned i=0;i<W*H;i++,x+=4,y+=4){
        BOOL ca=x[0]+x[1]+x[2]>10,cb=y[0]+y[1]+y[2]>10;if(!ca&&!cb)continue;++cover;
        if(ca!=cb)++swaps;unsigned z=0;for(unsigned c=0;c<3;c++){int e=abs(x[c]-y[c]);z=MAX(z,(unsigned)e);s+=e*e;}hist[z]++;
    }
    unsigned p99=0,n=0;while(p99<255&&n+hist[p99]<.99*cover)n+=hist[p99++];
    double rms=sqrt(s/(3.*cover));printf("image key=%u view=%u mask=%d coverage=%u swaps=%u p99=%u rms=%.4f\n",ti,view,mask,cover,swaps,p99,rms);
    CHECK(cover>1000&&swaps<=MAX(1,.0005*cover)&&p99<=3&&rms<3);
    SaveInfluenceFrame([NSString stringWithFormat:@"key-%02u-view-%u-%@-source.png",ti,view,mask?@"mask":@"lit"],a);
    SaveInfluenceFrame([NSString stringWithFormat:@"key-%02u-view-%u-%@-compact.png",ti,view,mask?@"mask":@"lit"],b);
}
static double Bench(SkeletalOffsetSkin*skin,NSArray<NSData*>*poses){
    double t=CPU();for(unsigned k=0;k<256;k++)@autoreleasepool{NSData *p=nil,*n=nil;CHECK([skin evaluate:poses[k%poses.count]positions:&p normals:&n]);}
    return CPU()-t;
}
int main(void){@autoreleasepool{
    setvbuf(stdout,NULL,_IOLBF,0);NSMutableArray *names=[NSMutableArray array],*parents=[NSMutableArray array];
    for(unsigned b=0;b<Bones;b++){[names addObject:[NSString stringWithFormat:@"section-%u",b]];[parents addObject:@(b?(int)b-1:-1)];}
    NSData*bind=Pose(0,YES);SkeletalOffsetRig*rig=[[SkeletalOffsetRig alloc]initWithNames:names parents:parents bindWorld:bind];
    CHECK(rig);NSMutableData *starts=[NSMutableData dataWithLength:(V+1)*4],*rows=[NSMutableData dataWithCapacity:2*V*sizeof(Source)],*indices=[NSMutableData data];
    uint32_t*offsets=starts.mutableBytes;
    for(unsigned ring=0;ring<Rings;ring++)for(unsigned side=0;side<Sides;side++){
        double h=(double)ring/(Rings-1),a=2*M_PI*side/Sides,joint=h*(Bones-1);
        unsigned lo=(unsigned)floor(joint),hi=MIN(lo+1,Bones-1);double mix=joint-lo;
        double radius=.19+.041*cos(7*h)+.012*sin(3*a+5*h);unsigned v=ring*Sides+side;
        offsets[v]=(uint32_t)(rows.length/sizeof(Source));
        for(unsigned k=0;k<2;k++){
            if(k&&(lo==hi||mix==0))continue;unsigned b=k?hi:lo;
            // Deliberately independent local positions/normals: not a single
            // bind vertex. Normals are non-unit with unequal magnitudes.
            Source rec={.bone=b,.weight=k?mix:1-mix,
                .p={(float)(radius*cos(a)+(k?.009:-.004)*sin(a)),(float)(1.8*(h-(double)b/(Bones-1))),(float)(radius*sin(a))},
                .n={(float)((k?1.5:.85)*cos(a+.09*k)),(float)(.17*cos(5*h)),(float)((k?1.1:.7)*sin(a))}};
            [rows appendBytes:&rec length:sizeof(rec)];
        }
        if(ring+1<Rings){unsigned w=ring*Sides+(side+1)%Sides;uint16_t ix[]={v,v+Sides,w,w,v+Sides,w+Sides};[indices appendBytes:ix length:sizeof(ix)];}
    }offsets[V]=(uint32_t)(rows.length/sizeof(Source));
    simd_double4x4 basis=matrix_identity_double4x4;NSData *transform=[NSData dataWithBytes:&basis length:sizeof(basis)];
    SkeletalOffsetSkin*legacy=[[SkeletalOffsetSkin alloc]initWithRig:rig starts:starts records:rows basis:transform vertexCount:V];
    SkeletalOffsetSkin*packed=[[SkeletalOffsetSkin alloc]initCompactWithRig:rig starts:starts records:rows basis:transform vertexCount:V];
    CHECK(legacy&&packed&&legacy.retainedInfluenceBytes==starts.length+rows.length);
    CHECK(packed.retainedInfluenceBytes==starts.length+16*offsets[V]+28*Bones);
    NSMutableArray<NSData*>*poses=[NSMutableArray arrayWithObject:bind];for(unsigned k=0;k<64;k++)[poses addObject:Pose(k/64.,NO)];
    id<MTLDevice>d=MTLCreateSystemDefaultDevice();CHECK(d);double maxP=0,minFoot=0,maxA=0;
    for(unsigned ti=0;ti<poses.count;ti++)@autoreleasepool{
        NSData *p0=nil,*p1=nil,*n0=nil,*n1=nil;CHECK([legacy evaluate:poses[ti]positions:&p0 normals:&n0]&&[packed evaluate:poses[ti]positions:&p1 normals:&n1]);
        const float *ap=p0.bytes,*bp=p1.bytes,*an=n0.bytes,*bn=n1.bytes;double ground=INFINITY,other=INFINITY;
        for(unsigned i=0;i<V;i++,ap+=3,bp+=3,an+=3,bn+=3){
            simd_double3 a={ap[0],ap[1],ap[2]},b={bp[0],bp[1],bp[2]},na={an[0],an[1],an[2]},nb={bn[0],bn[1],bn[2]};
            maxP=fmax(maxP,simd_distance(a,b));ground=fmin(ground,a.y);other=fmin(other,b.y);
            maxA=fmax(maxA,atan2(simd_length(simd_cross(na,nb)),simd_dot(na,nb))*180/M_PI);
        }minFoot=fmax(minFoot,fabs(ground-other));
        if(ti==0||ti==16||ti==32||ti==48)for(unsigned view=0;view<2;view++)for(unsigned mask=0;mask<2;mask++)@autoreleasepool{
            SCNGeometry*g=Geometry(p0,n0,indices,mask);NSData *a=Render(d,g,view),*again=Render(d,g,view);CHECK([a isEqual:again]);
            Compare(a,Render(d,Geometry(p1,n1,indices,mask),view),ti,view,mask);
        }
    }
    CHECK(maxP<.0001&&minFoot<.00004&&maxA<1.0);printf("poses=%lu mesh-vertices=%u local-influences=%u source-bytes=%lu packed-bytes=%lu max-position-mm=%.6f ground-min-mm=%.6f max-normal-deg=%.6f\n",(unsigned long)poses.count,V,offsets[V],(unsigned long)legacy.retainedInfluenceBytes,(unsigned long)packed.retainedInfluenceBytes,maxP*1000,minFoot*1000,maxA);
    (void)Bench(legacy,poses);(void)Bench(packed,poses);
    NSMutableArray *aa=[NSMutableArray array],*bb=[NSMutableArray array];for(unsigned k=0;k<5;k++){double a,b;if(k&1){b=Bench(packed,poses);a=Bench(legacy,poses);}else{a=Bench(legacy,poses);b=Bench(packed,poses);}[aa addObject:@(a)];[bb addObject:@(b)];}
    double a=[[aa sortedArrayUsingSelector:@selector(compare:)][2] doubleValue],b=[[bb sortedArrayUsingSelector:@selector(compare:)][2] doubleValue];
    printf("skin CPU: five alternated 256-pose batches, median source=%.5fs packed=%.5fs ratio=%.4f\n",a,b,b/a);
    CHECK(b<=a*1.10);puts("PASS: actual CPU skinning and native lit/mask frame parity");return 0;
}}
