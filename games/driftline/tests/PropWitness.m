// Real production OBJ bake, native SceneKit material/normal/AO readback,
// actual DWorld station entry and normal-input walking. Never uses owner save.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "World.h"
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
@interface PropSaveWorld:DWorld @end
@implementation PropSaveWorld
- (NSURL *)saveURL {static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
#include "StationWalkWitness.h"

// QA-only observation of the actual dynamic material KVC calls. Attach the
// shim only to SCNMaterial (not NSObject), preserving its real implementation.
// The production module and shader do not contain this diagnostic hook.
static _Atomic(uint64_t) ProbeWrites;
static void (*OriginalMaterialSetValue)(id,SEL,id,NSString *);
static void CountProbeWrite(id object,SEL sel,id value,NSString *key){
    if([key isEqualToString:@"driftProbeAmbient"]||[key isEqualToString:@"driftProbeDirected"]||
       [key isEqualToString:@"driftProbeDirection"]||[key isEqualToString:@"driftProbeWrap"])
        atomic_fetch_add_explicit(&ProbeWrites,1,memory_order_relaxed);
    OriginalMaterialSetValue(object,sel,value,key);
}
static uint64_t ProbeCount(void){return atomic_load_explicit(&ProbeWrites,memory_order_relaxed);}
static void ObserveProbeWrites(void){
    Class cls=[SCNMaterial class];SEL sel=@selector(setValue:forKey:);
    Method method=class_getInstanceMethod(cls,sel);CHECK(method);
    OriginalMaterialSetValue=(void(*)(id,SEL,id,NSString *))method_getImplementation(method);CHECK(OriginalMaterialSetValue);
    if(!class_addMethod(cls,sel,(IMP)CountProbeWrite,method_getTypeEncoding(method)))
        method_setImplementation(class_getInstanceMethod(cls,sel),(IMP)CountProbeWrite);
}
static uint64_t ProbeMix(uint64_t h,const void *bytes,NSUInteger length){
    const uint8_t*p=bytes;for(NSUInteger i=0;i<length;++i){h^=p[i];h*=UINT64_C(1099511628211);}return h;
}
static void ProbeTrace(SCNScene *scene,NSString*label,NSUInteger tick){
    NSMutableArray<NSNumber*> *rows=[NSMutableArray array];
    __block NSUInteger actor=0,cargo=0;
    [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
        for(SCNMaterial *material in n.geometry.materials){
            if(![material.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"driftProbeAmbient"])continue;
            const NSArray *keys=@[@"driftProbeAmbient",@"driftProbeDirected",@"driftProbeDirection"];
            float values[10];for(NSUInteger k=0;k<keys.count;++k){
                NSValue*v=[material valueForKey:keys[k]];CHECK([v isKindOfClass:NSValue.class]);
                SCNVector3 vec=v.SCNVector3Value;values[k*3]=vec.x;values[k*3+1]=vec.y;values[k*3+2]=vec.z;
            }
            NSNumber *wrap=[material valueForKey:@"driftProbeWrap"];CHECK([wrap isKindOfClass:NSNumber.class]);values[9]=wrap.floatValue;
            uint64_t h=UINT64_C(14695981039346656037);h=ProbeMix(h,values,sizeof(values));
            simd_float3 p=n.simdWorldPosition;h=ProbeMix(h,&p,3*sizeof(float));
            const char *name=material.name.UTF8String?:"";h=ProbeMix(h,name,strlen(name)+1);
            // Actor and runtime cargo bindings are counted separately.
            BOOL isCargo=NO;for(SCNNode*ancestor=n;ancestor;ancestor=ancestor.parentNode)
                if([ancestor.name isEqual:@"StationProps"]){isCargo=YES;break;}
            if(isCargo)cargo++;else actor++;
            [rows addObject:@(h)];
        }
    }];
    uint64_t h=UINT64_C(14695981039346656037);
    for(NSNumber*row in [rows sortedArrayUsingSelector:@selector(compare:)]){uint64_t x=row.unsignedLongLongValue;h=ProbeMix(h,&x,sizeof(x));}
    CHECK(rows.count>0);
    printf("PROBE-TRACE %s %lu actors=%lu cargo=%lu digest=%016llx\n",label.UTF8String,(unsigned long)tick,(unsigned long)actor,(unsigned long)cargo,(unsigned long long)h);
}
static void ObservedSync(DRenderer*r,SCNScene*s,CGSize size,NSString*label){
    uint64_t beforeCount=ProbeCount();[r sync:0 viewport:size];[SCNTransaction flush];
    printf("PROBE-WRITES %s %llu\n",label.UTF8String,(unsigned long long)(ProbeCount()-beforeCount));
    ProbeTrace(s,label,0);
}

static BOOL before,bakedScene,checkedBakedMaterials;static NSString *output;
static CGSize vp={1280,720};
static SCNNode *props(SCNScene *s){return [s.rootNode childNodeWithName:@"StationProps" recursively:YES];}
static SCNNode *named(SCNScene *s,NSString *name){for(SCNNode *n in props(s).childNodes)if([n.name isEqual:name])return n;return nil;}
static float component(SCNGeometrySource *s,NSUInteger i,int c){
    float f;const uint8_t *p=s.data.bytes;memcpy(&f,p+s.dataOffset+i*s.dataStride+c*sizeof(float),sizeof f);return f;
}
// Every authored location label must be actual wall ink, not a station
// prop or billboard. Native geometry is clipped to the underlying lightmap
// batch, with real alpha mask, no backing plate, no shadows and no depth write.
static void CheckWallInk(SCNScene *s,NSString *station) {
    NSDictionary *map=FSJSON(FSURL(@"maps",station,@"json"));NSUInteger signs=0,triangles=0;
    for(NSDictionary *row in map[@"props"]){
        NSString *label=row[@"sign"];if(!label.length)continue;
        CHECK([row[@"mesh"] isEqual:@"WallInk"]);NSArray *size=row[@"inkSize"];CHECK(size.count==2);
        simd_float3 center=JSONVec3(row,@"pos",0);float yaw=JSONFloat(row,@"yaw",0);
        simd_float3 normal={sinf(yaw),0,cosf(yaw)},right={cosf(yaw),0,-sinf(yaw)};
        float halfU=[size[0] floatValue]*.5f,halfV=[size[1] floatValue]*.5f;
        NSString *name=[@"wall-ink:" stringByAppendingString:label];__block NSUInteger found=0;
        [s.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            if(![n.name isEqual:name]||!n.geometry) return;
            SCNGeometry *g=n.geometry;SCNMaterial *m=g.firstMaterial;
            SCNGeometrySource *pos=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
            if(!pos||!pos.vectorCount)return;
            for(NSUInteger i=0;i<pos.vectorCount;i++){
                simd_float3 p={component(pos,i,0),component(pos,i,1),component(pos,i,2)};p-=center;
                if(fabsf(simd_dot(p,normal)-.003f)>.001f||fabsf(simd_dot(p,right))>halfU+.001f||fabsf(p.y)>halfV+.001f)return;
            }
            CHECK(n.parentNode.geometry&&m.multiply.mappingChannel==1&&m.multiply.contents==n.parentNode.geometry.firstMaterial.multiply.contents);
            CHECK(m.blendMode==SCNBlendModeAlpha&&!m.writesToDepthBuffer&&!n.castsShadow);
            CHECK([g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count==2);
            CHECK([m.diffuse.contents isKindOfClass:NSImage.class]);NSImage *im=m.diffuse.contents;
            NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation];CHECK(bmp&&bmp.hasAlpha);
            CHECK([bmp colorAtX:0 y:0].alphaComponent<.08f);
            BOOL glyph=NO;
            for(NSInteger y=0;y<bmp.pixelsHigh&&!glyph;y+=3)for(NSInteger x=0;x<bmp.pixelsWide;x+=3)
                if([bmp colorAtX:x y:y].alphaComponent>.92f){glyph=YES;break;}
            CHECK(glyph);
            for(SCNGeometryElement *e in g.geometryElements)found+=e.primitiveCount;
        }];
        CHECK(found>0);triangles+=found;signs++;
    }
    CHECK(signs>0&&![[props(s) childNodeWithName:@"Sign" recursively:YES] geometry]&&![[props(s) childNodeWithName:@"WallSign" recursively:YES] geometry]);
    printf("PASS %s: %zu actual transparent wall-ink location instances, %zu clipped BSP lightmap triangles, no signboard fallback\n",station.UTF8String,signs,triangles);
}
// Compare actual SceneKit color-stream byte values against the independent
// IBSP v46 draw-vertex lump, including every dark/shadowed authored corner.
// Join the original material, transformed position, native UV bit patterns
// and actual RGB, not just independent color/chart histograms. The separate corner oracle independently
// matches these Q3 top-origin coordinates to (source U, 1-source V), exactly
// as the production ObjLoader has always supplied them to SceneKit.
static NSString *CornerKey(NSString *role,simd_float3 position,float u,float v,unsigned rgb) {
    float a[5]={position.x,position.y,position.z,u,v};uint32_t bits[5];memcpy(bits,a,sizeof bits);
    // Canonicalize signed zero only. The Q3→SceneKit scale is exactly a
    // power of two, so all other finite source coordinate bits are retained.
    for(int i=0;i<5;i++)if(!(bits[i]&0x7fffffffU))bits[i]=0;
    return [NSString stringWithFormat:@"%@/%08x%08x%08x/%08x%08x/%06x",role,bits[0],bits[1],bits[2],bits[3],bits[4],rgb];
}
static NSUInteger StaticBSPColors(NSString *station,NSCountedSet *colors,NSCountedSet *charts) {
    NSData *data=[NSData dataWithContentsOfURL:FSURL(@"maps",station,@"bsp")];CHECK(data.length>144);
    const uint8_t *b=data.bytes;CHECK(!memcmp(b,"IBSP",4));
    const int32_t *l=(const int32_t *)(b+8);NSUInteger tris=0;
    for(int f=0;f<l[27]/104;f++){
        const int32_t *face=(const int32_t *)(b+l[26]+f*104);
        const char *shader=(const char *)(b+l[2]+face[0]*72);
        if(strncmp(shader,"textures/drift-props/",strlen("textures/drift-props/")))continue;
        CHECK(face[2]==3&&face[7]<0);tris+=face[6]/3;
        NSString *role=[NSString stringWithUTF8String:shader];
        for(int i=face[3];i<face[3]+face[4];i++){
            const uint8_t *vertex=b+l[20]+i*44,*v=vertex+40;float uv[2],q[3];memcpy(uv,vertex+12,sizeof uv);memcpy(q,vertex,sizeof q);
            unsigned rgb=((unsigned)v[0]<<16)|((unsigned)v[1]<<8)|v[2];
            [charts addObject:CornerKey(role,(simd_float3){q[0]/32.f,q[2]/32.f,-q[1]/32.f},uv[0],uv[1],rgb)];
            [colors addObject:@(rgb)];
        }
    }
    return tris;
}
static void CheckBakedScene(SCNScene *s,NSString *station,NSDictionary *map,NSDictionary *catalog) {
    NSUInteger expected=0,instances=0,slots=0;NSMutableSet *dynamic=[NSMutableSet set];
    for(NSDictionary *p in map[@"props"]){
        BOOL cargo=JSONBool(p,@"cargo",NO),sign=JSONString(p,@"sign").length>0;
        BOOL baked=JSONBool(p,@"baked",NO);CHECK(baked==(!sign&&!cargo));
        if(baked){NSDictionary *model=catalog[p[@"mesh"]];CHECK(model);expected+=[model[@"triangles"] unsignedIntegerValue];instances++;}
        else if(cargo){slots++;[dynamic addObject:p[@"mesh"]];}
    }
    SCNNode *runtime=props(s);CHECK(runtime&&runtime.childNodes.count<=slots);
    for(SCNNode *n in runtime.childNodes){
        CHECK([dynamic containsObject:n.name]&&!n.geometry&&n.childNodes.count);
        [n enumerateHierarchyUsingBlock:^(SCNNode *child,BOOL *stop){
            SCNGeometry *g=child.geometry;if(!g)return;
            CHECK([g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].count&&
                  [g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].count&&
                  [g geometrySourcesForSemantic:SCNGeometrySourceSemanticTangent].count);
            for(SCNMaterial *m in g.materials)
                CHECK([m.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"driftProbeAmbient"]);
        }];
    }
    CHECK((runtime.childNodes.count>0)==([s.rootNode childNodeWithName:@"StationPropContacts" recursively:YES]!=nil));
    NSCountedSet *raw=[NSCountedSet set],*native=[NSCountedSet set],*rawCharts=[NSCountedSet set],*nativeCharts=[NSCountedSet set];
    CHECK(StaticBSPColors(station,raw,rawCharts)==expected);
    __block NSUInteger tris=0,batches=0;__block float lo=1,hi=0;
    [s.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if(![n.name hasPrefix:@"textures/drift-props/"])return;
        SCNGeometry *g=n.geometry;CHECK(g&&[g.firstMaterial.lightingModelName isEqual:SCNLightingModelConstant]);
        CHECK([g.firstMaterial.diffuse.contents isKindOfClass:NSImage.class]);
        SCNGeometrySource *normal=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
        SCNGeometrySource *color=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
        SCNGeometrySource *position=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        NSArray *uv=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord];
        CHECK(normal&&color&&position&&uv.count==2&&normal.floatComponents&&color.floatComponents);
        CHECK(normal.vectorCount==color.vectorCount&&position.vectorCount==color.vectorCount&&[uv[0] vectorCount]==color.vectorCount&&[uv[1] vectorCount]==color.vectorCount);
        for(NSUInteger i=0;i<color.vectorCount;i++){
            simd_float3 nn={component(normal,i,0),component(normal,i,1),component(normal,i,2)};
            CHECK(fabsf(simd_length_squared(nn)-1)<.001f);
            float r=component(color,i,0),g=component(color,i,1),b=component(color,i,2);
            CHECK(r>=0&&g>=0&&b>=0&&r<=1&&g<=1&&b<=1);
            lo=fminf(lo,fminf(r,fminf(g,b)));hi=fmaxf(hi,fmaxf(r,fmaxf(g,b)));
            unsigned rgb=((unsigned)lrintf(r*255)<<16)|((unsigned)lrintf(g*255)<<8)|(unsigned)lrintf(b*255);
            [native addObject:@(rgb)];
            simd_float3 p={component(position,i,0),component(position,i,1),component(position,i,2)};
            [nativeCharts addObject:CornerKey(n.name,p,component(uv[0],i,0),component(uv[0],i,1),rgb)];
        }
        for(SCNGeometryElement *e in g.geometryElements)tris+=e.primitiveCount;
        batches++;
    }];
    CHECK(tris==expected&&instances>0&&batches>0&&lo<hi&&raw.count==native.count);
    for(NSNumber *c in raw) CHECK([raw countForObject:c]==[native countForObject:c]);
    CHECK(rawCharts.count==nativeCharts.count);
    for(NSString *key in rawCharts)CHECK([rawCharts countForObject:key]==[nativeCharts countForObject:key]);
    printf("PASS %s: %zu distinct native (material, position, UV0, RGB) corner keys exactly match compiled source attributes\n",station.UTF8String,nativeCharts.count);
    printf("PASS %s: %zu static instances / %zu exact BSP triangles / %zu SceneKit batches, %zu distinct compiled RGB values preserved byte for byte, range %.3f…%.3f; %zu actual movable props, no duplicate runtime static nodes\n",
           station.UTF8String,instances,tris,batches,native.count,lo,hi,runtime.childNodes.count);
}

static void CheckScene(SCNScene *s,NSString *station) {
    if(before)return;
    CheckWallInk(s,station);
    NSDictionary *map=FSJSON(FSURL(@"maps",station,@"json"));
    NSDictionary *catalog=FSJSON(FSURL(@"data",@"station-props",@"json"))[@"models"];CHECK(catalog.count>0);
    bakedScene=NO;
    for(NSDictionary *p in map[@"props"])bakedScene|=JSONBool(p,@"baked",NO);
    if(bakedScene){CheckBakedScene(s,station,map,catalog);return;}
    SCNNode *root=props(s);CHECK(root && root.childNodes.count>0);
    NSUInteger total=0,groups=0,instanceCount=0;
    for(SCNNode *prop in root.childNodes){
        // A genuine cooked template has an enclosing node and actual
        // imported children. The zinc fallback is a single root geometry.
        CHECK(!prop.geometry&&prop.childNodes.count>0);NSDictionary *row=catalog[prop.name];CHECK(row);
        __block NSUInteger tris=0;__block BOOL side=NO;__block float lo=1,hi=0;
        [prop enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            SCNGeometry *g=n.geometry;if(!g)return;
            SCNGeometrySource *normal=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
            SCNGeometrySource *color=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
            SCNGeometrySource *uv=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
            SCNGeometrySource *tangent=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTangent].firstObject;
            if(!(normal&&color&&uv&&tangent&&normal.floatComponents&&color.floatComponents)){
                fprintf(stderr,"native prop %s missing semantics; normal=%d color=%d uv=%d tangent=%d float-normal=%d float-color=%d\n",
                  prop.name.UTF8String,normal!=nil,color!=nil,uv!=nil,tangent!=nil,normal.floatComponents,color.floatComponents);
            }
            CHECK(normal&&color&&uv&&tangent&&normal.floatComponents&&color.floatComponents);
            CHECK(color.vectorCount==normal.vectorCount&&uv.vectorCount==normal.vectorCount&&tangent.vectorCount==normal.vectorCount);
            for(NSUInteger i=0;i<normal.vectorCount;i++){
                float x=component(normal,i,0),y=component(normal,i,1),z=component(normal,i,2),c=component(color,i,0);
                CHECK(fabsf(x*x+y*y+z*z-1)<.001f&&c>=.4199f&&c<=1.0001f);
                side|=fabsf(y)<.2f;lo=fminf(lo,c);hi=fmaxf(hi,c);
            }
            for(SCNGeometryElement *e in g.geometryElements)tris+=e.primitiveCount;
            for(SCNMaterial *m in g.materials) CHECK([m.diffuse.contents isKindOfClass:NSImage.class]);
            CHECK(n.castsShadow);
        }];
        CHECK(side&&lo<.98f&&hi>lo&&tris==[row[@"triangles"] unsignedIntegerValue]);
        total+=tris;groups+=[row[@"materials"] count];++instanceCount;
    }
    SCNNode *contacts=[s.rootNode childNodeWithName:@"StationPropContacts" recursively:YES];
    CHECK(contacts&&contacts.geometry.geometryElementCount==1&&!contacts.castsShadow);
    CHECK(contacts.geometry.firstMaterial.writesToDepthBuffer==NO);
    printf("PASS %s: %zu real art instances, %zu actual triangles and %zu material groups (not hardware draw calls), normal/color/UV/tangent sources, one contact batch\n",station.UTF8String,instanceCount,total,groups);
}
static NSUInteger InkNodeCount(SCNScene *s) {
    __block NSUInteger count=0;
    [s.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){count+=[n.name hasPrefix:@"wall-ink:"];}];
    return count;
}
static float StaticScannerGreen(SCNScene *s) {
    __block float green=0;__block NSUInteger count=0;
    [s.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if(![n.name hasPrefix:@"textures/drift-props/"])return;
        for(SCNMaterial *m in n.geometry.materials)if([m.name isEqual:@"PropScanStatus"]){
            CHECK([m.emission.contents isKindOfClass:NSColor.class]&&fabs(m.emission.intensity-1.5)<.001);
            green+=[[(NSColor *)m.emission.contents colorUsingColorSpace:NSColorSpace.sRGBColorSpace] greenComponent];count++;
        }
    }];CHECK(count>0);return green/count;
}
static NSData *Snapshot(SCNScene *s,SCNNode *cam,NSString *file,CGSize size) {
    SCNRenderer *r=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];CHECK(r);
    r.scene=s;r.pointOfView=cam;r.autoenablesDefaultLighting=NO;
    [SCNTransaction flush];NSImage *img=[r snapshotAtTime:1 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
    CHECK(img);NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];CHECK(bmp);
    NSData *png=[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}];CHECK(png.length>1000);
    CHECK([png writeToFile:[output stringByAppendingPathComponent:file] atomically:YES]);return png;
}
static float ScreenColorWitness(SCNNode *source,BOOL white,BOOL emit,BOOL neutralTint,NSString *file) {
    SCNScene *scene=[SCNScene scene];scene.background.contents=NSColor.blackColor;
    SCNMaterial *material=[source.geometry.firstMaterial copy];
    if(emit)CHECK([material.emission.contents isKindOfClass:NSImage.class]);
    else material.emission.contents=NSColor.blackColor;
    if(neutralTint)material.shaderModifiers=nil;
    SCNGeometrySource *atlas=[source.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord][1];
    float pos[]={-1,-1,0,1,-1,0,1,1,0,-1,1,0};
    float normal[]={0,0,1,0,0,1,0,0,1,0,0,1};
    float uv[]={0,1,1,1,1,0,0,0},light[8],color[16];
    for(int i=0;i<4;i++){light[2*i]=component(atlas,0,0);light[2*i+1]=component(atlas,0,1);
        for(int c=0;c<4;c++)color[4*i+c]=c==3?1:(white?1:0);}
    SCNGeometrySource *(^stream)(SCNGeometrySourceSemantic,float *,int)=^SCNGeometrySource *(SCNGeometrySourceSemantic semantic,float *values,int n){
        return [SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:values length:4*n*sizeof(float)]
          semantic:semantic vectorCount:4 floatComponents:YES componentsPerVector:n bytesPerComponent:4 dataOffset:0 dataStride:n*4];
    };
    uint32_t ids[]={0,1,2,0,2,3};
    SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:ids length:sizeof ids]
      primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:2 bytesPerIndex:4];
    SCNGeometry *g=[SCNGeometry geometryWithSources:@[stream(SCNGeometrySourceSemanticVertex,pos,3),stream(SCNGeometrySourceSemanticNormal,normal,3),
      stream(SCNGeometrySourceSemanticTexcoord,uv,2),stream(SCNGeometrySourceSemanticTexcoord,light,2),stream(SCNGeometrySourceSemanticColor,color,4)] elements:@[e]];
    material.doubleSided=YES;g.firstMaterial=material;[scene.rootNode addChildNode:[SCNNode nodeWithGeometry:g]];
    SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];camera.camera.usesOrthographicProjection=YES;camera.camera.orthographicScale=1.05;
    camera.simdPosition=(simd_float3){0,0,3};[camera simdLookAt:(simd_float3){0,0,0}];[scene.rootNode addChildNode:camera];
    NSBitmapImageRep *im=[NSBitmapImageRep imageRepWithData:Snapshot(scene,camera,file,CGSizeMake(320,320))];
    float sum=0;int samples=0;
    for(int y=40;y<280;y+=3)for(int x=40;x<280;x+=3){
        NSColor *c=[[im colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        sum+=.2126*c.redComponent+.7152*c.greenComponent+.0722*c.blueComponent;samples++;
    }
    return sum/samples;
}
static void CheckBakedEmission(SCNScene *s) {
    __block SCNNode *screen=nil;
    [s.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if([n.name hasPrefix:@"textures/drift-props/propscreen"]){screen=n;*stop=YES;}
    }];CHECK(screen);
    float black=ScreenColorWitness(screen,NO,NO,NO,@"static-prop-matte-black.png"),white=ScreenColorWitness(screen,YES,NO,NO,@"static-prop-matte-white.png");
    float glow=ScreenColorWitness(screen,NO,YES,NO,@"static-prop-emission-black.png"),both=ScreenColorWitness(screen,YES,YES,NO,@"static-prop-emission-white.png");
    printf("Actual Metal static color/emission: matte %.4f/%.4f, emitted %.4f/%.4f\n",black,white,glow,both);
    CHECK(white>black+.035f&&black<white*.35f&&glow>black+.035f&&both>=glow-.005f);
}
static float LinearChannel(float s) {
    return s<=.04045f?s/12.92f:powf((s+.055f)/1.055f,2.4f);
}
static simd_float3 NativeLinearColorMean(NSString *file) {
    NSBitmapImageRep *im=[NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:[output stringByAppendingPathComponent:file]]];CHECK(im);
    simd_float3 sum=0;int samples=0;
    for(int y=40;y<280;y+=3)for(int x=40;x<280;x+=3){
        NSColor *c=[[im colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        sum+=(simd_float3){LinearChannel(c.redComponent),LinearChannel(c.greenComponent),LinearChannel(c.blueComponent)};samples++;
    }
    return sum/samples;
}
static void CheckBakedTints(SCNScene *s) {
    for(NSString *name in @[@"PropVent",@"PropHazard"]){
        __block SCNNode *fixture=nil;
        [s.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            if([n.name hasPrefix:@"textures/drift-props/"]&&[n.geometry.firstMaterial.name isEqual:name]){
                fixture=n;*stop=YES;
            }
        }];CHECK(fixture);
        SCNMaterial *m=fixture.geometry.firstMaterial;
        CHECK(m.multiply.mappingChannel==1&&m.multiply.contents&&m.shaderModifiers[SCNShaderModifierEntryPointSurface]);
        NSString *tinted=[name stringByAppendingString:@"-baked-tint.png"],*plain=[name stringByAppendingString:@"-neutral-tint.png"];
        ScreenColorWitness(fixture,YES,NO,NO,tinted);
        ScreenColorWitness(fixture,YES,NO,YES,plain);
        simd_float3 ref=NativeLinearColorMean(plain);CHECK(simd_reduce_min(ref)>.005f);
        simd_float3 observed=NativeLinearColorMean(tinted)/ref;
        simd_float3 expected=[name isEqual:@"PropVent"]?(simd_float3){.56f,.60f,.63f}:(simd_float3){.94f,.74f,.22f};
        printf("Native %s baked model original tint linear ratio %.3f/%.3f/%.3f (expected %.2f/%.2f/%.2f), atlas unchanged\n",name.UTF8String,observed.x,observed.y,observed.z,expected.x,expected.y,expected.z);
        CHECK(simd_reduce_max(simd_abs(observed-expected))<.10f);
    }
}
static void Closeup(SCNScene *game,NSString *name) {
    SCNNode *original=named(game,name);CHECK(original);
    SCNNode *n=original.clone;n.simdPosition=(simd_float3){0};n.simdOrientation=simd_quaternion(0,(simd_float3){0,1,0});
    SCNScene *scene=[SCNScene scene];scene.background.contents=[NSColor colorWithRed:.09 green:.11 blue:.13 alpha:1];
    [scene.rootNode addChildNode:n];
    SCNVector3 lo,hi;CHECK([n getBoundingBoxMin:&lo max:&hi]);
    simd_float3 a={lo.x,lo.y,lo.z},b={hi.x,hi.y,hi.z},focus=(a+b)*.5f;
    float extent=simd_reduce_max(b-a);SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];
    camera.camera.usesOrthographicProjection=YES;camera.camera.orthographicScale=extent*.70f;camera.camera.zNear=.01;camera.camera.zFar=100;
    camera.simdPosition=focus+(simd_float3){extent*1.1f,extent*.85f,extent*2.7f};[camera simdLookAt:focus];[scene.rootNode addChildNode:camera];
    NSData *ao=Snapshot(scene,camera,[name stringByAppendingString:@"-close.png"],CGSizeMake(600,600));
    if([name isEqual:@"CryoCanister"]&&!before){
        // Isolate actual vertex AO. Same production materials, normals, UVs,
        // projection and all geometry; strip only the optional color source.
        [n enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop){
            SCNGeometry *geometry=node.geometry;if(!geometry)return;
            NSMutableArray *sources=[NSMutableArray array];
            for(SCNGeometrySource *source in geometry.geometrySources)
                if(![source.semantic isEqual:SCNGeometrySourceSemanticColor])[sources addObject:source];
            SCNGeometry *without=[SCNGeometry geometryWithSources:sources elements:geometry.geometryElements];
            without.materials=geometry.materials;node.geometry=without;
        }];
        NSData *plain=Snapshot(scene,camera,@"CryoCanister-no-vertex-ao.png",CGSizeMake(600,600));
        NSBitmapImageRep *a=[NSBitmapImageRep imageRepWithData:ao],*b=[NSBitmapImageRep imageRepWithData:plain];
        CHECK(a.pixelsWide==b.pixelsWide&&a.pixelsHigh==b.pixelsHigh);
        NSUInteger changed=0,brighter=0;
        for(NSInteger y=0;y<a.pixelsHigh;y+=2)for(NSInteger x=0;x<a.pixelsWide;x+=2){
            NSColor *u=[[a colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace],*v=[[b colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            float delta=(v.redComponent-u.redComponent)*.2126f+(v.greenComponent-u.greenComponent)*.7152f+(v.blueComponent-u.blueComponent)*.0722f;
            if(fabsf(delta)>.012f)changed++;if(delta>.012f)brighter++;
        }
        printf("PASS real Metal vertex AO readback: %zu sampled pixels differ, %zu brighter without AO\n",changed,brighter);
        CHECK(changed>25&&brighter>changed/2);
    }
}
// Same actual playable scene, camera and already baked room shadows.
// Disable only the BSP model per-vertex irradiance; default white is the
// neutral SceneKit geometry color. Restore exact geometry immediately.
static void NeutralBakedColors(SCNScene *s,SCNNode *cam,NSString *file,NSData *lit) {
    NSMutableArray *nodes=[NSMutableArray array],*geometry=[NSMutableArray array];
    [s.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if(!n.geometry||![n.name hasPrefix:@"textures/drift-props/"])return;
        SCNGeometry *g=n.geometry;NSMutableArray *sources=[NSMutableArray array];
        for(SCNGeometrySource *source in g.geometrySources)
            if(![source.semantic isEqual:SCNGeometrySourceSemanticColor])[sources addObject:source];
        CHECK(sources.count+1==g.geometrySources.count);
        SCNGeometry *without=[SCNGeometry geometryWithSources:sources elements:g.geometryElements];without.materials=g.materials;
        [nodes addObject:n];[geometry addObject:g];n.geometry=without;
    }];
    CHECK(nodes.count>0);
    NSString *control=[@"neutral-vertex-colors-" stringByAppendingString:file];
    NSData *neutral=Snapshot(s,cam,control,vp);
    for(NSUInteger i=0;i<nodes.count;i++)[(SCNNode *)nodes[i] setGeometry:geometry[i]];
    NSBitmapImageRep *a=[NSBitmapImageRep imageRepWithData:lit],*b=[NSBitmapImageRep imageRepWithData:neutral];
    CHECK(a.pixelsWide==b.pixelsWide&&a.pixelsHigh==b.pixelsHigh);
    NSUInteger brighter=0,darker=0;float maxDelta=0;
    for(NSInteger y=0;y<a.pixelsHigh;y+=2)for(NSInteger x=0;x<a.pixelsWide;x+=2){
        NSColor *u=[[a colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace],*v=[[b colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        float delta=(v.redComponent-u.redComponent)*.2126f+(v.greenComponent-u.greenComponent)*.7152f+(v.blueComponent-u.blueComponent)*.0722f;
        brighter+=delta>.02f;darker+=delta<-.02f;maxDelta=fmaxf(maxDelta,delta);
    }
    printf("PASS %s actual static vertex-lighting-only neutral control: %zu brighter vs %zu darker sampled pixels, max delta %.3f; room atlas and geometry unchanged\n",file.UTF8String,brighter,darker,maxDelta);
    CHECK(brighter>50&&brighter>darker*3&&maxDelta>.04f);
}
static void FramePitch(DWorld *w,DRenderer *r,SCNScene *s,SCNNode *cam,simd_float3 target,float pitch,NSString *file) {
    simd_float3 d=target-w.player.position;
    [w step:1.f/60 input:(DInput){.lookDelta=(simd_float2){atan2f(d.x,d.z)-w.lookYaw,pitch-w.lookPitch}}];
    uint64_t writes=ProbeCount();
    for(int i=0;i<120;i++){[w step:1.f/60 input:(DInput){0}];[r sync:1.f/60 viewport:vp];
        if((i+1)%30==0){[SCNTransaction flush];ProbeTrace(s,file,i+1);}
    }
    printf("PROBE-WRITES motion-%s %llu\n",file.UTF8String,(unsigned long long)(ProbeCount()-writes));
    NSData *lit=Snapshot(s,cam,file,vp);
    if(!before&&bakedScene&&[@[@"clinical-bed.png",@"galley-entry.png",@"loader-game.png"] containsObject:file])
        NeutralBakedColors(s,cam,file,lit);
}
static void Frame(DWorld *w,DRenderer *r,SCNScene *s,SCNNode *cam,simd_float3 target,NSString *file) {
    FramePitch(w,r,s,cam,target,-.03f,file);
}
static void Steward(DWorld *w){
    DPerson *steward=nil;
    for(DPerson *p in w.crew)if([p.identifier isEqualToString:@"freeport-duty-steward"])steward=p;
    CHECK(steward&&[steward.role isEqual:@"mess"]);
    NSArray *assigned=FSJSON(FSURL(@"maps",@"crew-shifts",@"json"))[@"interiors"][@"freeport"][@"crew"];
    CHECK(assigned.count==13&&w.crew.count==assigned.count);
    NSMutableSet *expected=[NSMutableSet set];for(NSDictionary *row in assigned)[expected addObject:[@"freeport-duty-" stringByAppendingString:row[@"id"]]];
    CHECK(expected.count==assigned.count);for(DPerson *p in w.crew){CHECK([expected containsObject:p.identifier]);[expected removeObject:p.identifier];}CHECK(!expected.count);
    BOOL mess=NO,galley=NO;float travel=0;simd_float3 last=steward.position;
    for(int tick=0;tick<3600;tick++){
        [w step:1.f/30 input:(DInput){0}];
        float step=simd_distance(steward.position,last);CHECK(isfinite(step)&&step<.15f);
        travel+=step;last=steward.position;
        if(![steward.dutyState isEqual:@"working"])continue;
        if([steward.dutyDestination isEqual:@"mess-floor"]){
            CHECK(hypotf(last.x+3.55f,last.z-30.60f)<.03f);mess=YES;
        }else if([steward.dutyDestination isEqual:@"galley-work"]){
            CHECK(hypotf(last.x-4.f,last.z-32.f)<.03f);galley=YES;
        }
    }
    CHECK(mess&&galley&&steward.dutyVisits>=3&&travel>20.f);
    printf("PASS physical Freeport steward: %lu actual duty visits, %.2fm on real floor, both designed work posts\n",(unsigned long)steward.dutyVisits,travel);
}
static void ClinicDuty(DWorld *w) {
    DPerson *med=nil;
    for(DPerson *p in w.crew)if([p.identifier isEqualToString:@"helix-duty-med-tech"])med=p;
    CHECK(med&&[med.role isEqual:@"medical"]);
    NSMutableSet *visits=[NSMutableSet set];
    NSDictionary *posts=FSJSON(FSURL(@"maps",@"crew-shifts",@"json"))[@"interiors"][@"helix"][@"posts"];
    float travel=0;simd_float3 last=med.position;
    for(int tick=0;tick<5400;tick++){
        [w step:1.f/30 input:(DInput){0}];
        float step=simd_distance(med.position,last);CHECK(isfinite(step)&&step<.15f);
        travel+=step;last=med.position;
        if(![med.dutyState isEqual:@"working"])continue;
        NSString *destination=med.dutyDestination;
        if(![@[@"check-bed",@"check-bed2",@"sample-receive"] containsObject:destination])continue;
        simd_float3 p=JSONVec3(posts[destination],@"pos",0);
        CHECK(hypotf(last.x-p.x,last.z-p.z)<.04f);
        [visits addObject:destination];
    }
    CHECK(visits.count==3&&med.dutyVisits>=3&&travel>20.f);
    printf("PASS physical Helix medical duty: %lu genuine visits, %.2fm on real floor, all three original care posts\n",(unsigned long)med.dutyVisits,travel);
}
int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc>=2);output=[NSString stringWithUTF8String:argv[1]];
    BOOL expectMismatch=argc>2&&!strcmp(argv[2],"--expect-mismatch");before=argc>2&&!expectMismatch;
    CHECK([[NSFileManager defaultManager] createDirectoryAtPath:output withIntermediateDirectories:YES attributes:nil error:NULL]);
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);CHECK(MTLCreateSystemDefaultDevice());
    DWorld *w=[[PropSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    SCNScene *scene=[SCNScene scene];SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];[scene.rootNode addChildNode:camera];
    WorldScene *sw=[[WorldScene alloc]initWithParent:scene.rootNode];
    ObserveProbeWrites();
    DRenderer *r=[[DRenderer alloc]initWithWorld:w scene:scene camera:camera parent:scene.rootNode worldScene:sw];
    ObservedSync(r,scene,vp,@"initial-new-bindings");ObservedSync(r,scene,vp,@"initial-repeat");
    if(expectMismatch){
        CHECK(w&&!sw.renderer&&r.stationLoadError.length>0&&!props(scene));
        printf("PASS actual native mismatched station resource pair fails closed: %s\n",r.stationLoadError.UTF8String);return 0;
    }
    CHECK(w&&sw.renderer&&!r.stationLoadError);CheckScene(scene,@"drift");
    if(!before&&bakedScene){CheckBakedEmission(scene);CheckBakedTints(scene);checkedBakedMaterials=YES;}
    if(!before&&!bakedScene){Closeup(scene,@"CargoLoader");Closeup(scene,@"Crane");Closeup(scene,@"CryoCanister");Closeup(scene,@"ReceivingDeskControls");}
    const simd_float3 receiving[]={{0,0,45},{0,0,54},{-12.5,0,54},{-13.5,0,55.25},{-16,0,55.25},{-16,0,53.42},{-15,0,53.42}};
    Walk(w,receiving,sizeof(receiving)/sizeof(*receiving));
    Frame(w,r,scene,camera,(simd_float3){-22.74,1.49,51.62},@"receiving-game.png");
    const simd_float3 loaderView[]={{-16,0,53.42},{-16,0,55.25},{-15,0,55.25}};
    Walk(w,loaderView,sizeof(loaderView)/sizeof(*loaderView));
    Frame(w,r,scene,camera,(simd_float3){-14.8,.65,58.4},@"loader-game.png");
    const simd_float3 back[]={{-13.5,0,55.25},{-12.5,0,54},{0,0,54},{0,0,45}};
    Walk(w,back,sizeof(back)/sizeof(*back));
    // Actual normal-input walk to the original market, two ordinary buys,
    // then the same original walk back. The cargo revision must not reload
    // any static BSP, its genuine lightmap, or duplicate wall lettering.
    const simd_float3 marketApproach[]={{0,0,54},{0,0,61},{0,0,70},{0,0,75.2}};
    Walk(w,marketApproach,sizeof(marketApproach)/sizeof(*marketApproach));[r sync:0 viewport:vp];
    id oldWorld=sw.renderer;CHECK(oldWorld);NSUInteger inkCount=InkNodeCount(scene);CHECK(inkCount>0);
    float normalAmber=!before&&bakedScene?StaticScannerGreen(scene):0;
    [w step:1.f/60 input:(DInput){.market=true}];CHECK(w.marketOpen);
    for(NSUInteger k=0;k<w.trade.commodities.count && ![w.trade.commodities[w.marketIndex].identifier isEqual:@"food"];k++){
        [w step:1.f/60 input:(DInput){.move={0,-1}}];[w step:1.f/60 input:(DInput){0}];
    }
    CHECK([w.trade.commodities[w.marketIndex].identifier isEqual:@"food"]);
    for(int k=0;k<2;k++){
        [w step:1.f/60 input:(DInput){.confirm=true}];
        ObservedSync(r,scene,vp,[NSString stringWithFormat:@"cargo-new-%d",k]);
        ObservedSync(r,scene,vp,[NSString stringWithFormat:@"cargo-repeat-%d",k]);CHECK(sw.renderer==oldWorld&&InkNodeCount(scene)==inkCount);
    }
    CHECK([w.trade.ledger quantityOf:@"food" onShip:w.trade.ledger.ship]==2);
    {
        // The real published restricted trade goods drive the unchanged
        // scanner alert response, even though its geometry is only in BSP.
        for(NSUInteger k=0;k<w.trade.commodities.count && ![w.trade.commodities[w.marketIndex].identifier isEqual:@"radioactives"];k++){
            [w step:1.f/60 input:(DInput){.move={0,-1}}];[w step:1.f/60 input:(DInput){0}];
        }
        CHECK([w.trade.commodities[w.marketIndex].identifier isEqual:@"radioactives"]);
        [w step:1.f/60 input:(DInput){.confirm=true}];[r sync:0 viewport:vp];
        CHECK([w.trade contrabandTonnes]>0&&sw.renderer==oldWorld&&InkNodeCount(scene)==inkCount);
        float alertRed=!before&&bakedScene?StaticScannerGreen(scene):0;
        if(!before&&bakedScene)CHECK(alertRed<normalAmber*.65f);
        [w step:1.f/60 input:(DInput){.sell=true}];[r sync:0 viewport:vp];
        CHECK([w.trade contrabandTonnes]==0&&sw.renderer==oldWorld&&InkNodeCount(scene)==inkCount);
        float restored=!before&&bakedScene?StaticScannerGreen(scene):0;
        if(!before&&bakedScene){CHECK(fabsf(restored-normalAmber)<.01f);
        printf("PASS real baked scanner emission after ordinary restricted buy/sell: green %.3f -> %.3f -> %.3f, same BSP\n",normalAmber,alertRed,restored);}
    }
    [w step:1.f/60 input:(DInput){.back=true}];CHECK(!w.marketOpen);
    if(!before)CheckWallInk(scene,@"drift");
    printf("PASS real market cargo revisions preserve the existing BSP renderer and exact wall mounts\n");
    const simd_float3 marketReturn[]={{0,0,61},{0,0,54},{0,0,45}};
    Walk(w,marketReturn,sizeof(marketReturn)/sizeof(*marketReturn));
    DCraft *ship=[w craftNamed:w.trade.ledger.ship];CHECK(ship);
    w.player.position=ship.position+(simd_float3){0,0,4};[w step:1.f/60 input:(DInput){.confirm=true}];
    CHECK(w.aboard&&[w.interior isEqual:@"ship"]);ObservedSync(r,scene,vp,@"ship-provider");ObservedSync(r,scene,vp,@"ship-repeat");
    CheckScene(scene,@"ship");
    if(!before&&bakedScene&&!checkedBakedMaterials){CheckBakedEmission(scene);CheckBakedTints(scene);checkedBakedMaterials=YES;}
    if(!before&&!bakedScene)Closeup(scene,@"BridgeConsole");
    int tonnes=[w.trade.ledger tonnageOnShip:w.trade.ledger.ship],capacity=[w.trade cargoCapacityForShip:w.trade.ledger.ship];
    int visible=[w.trade cargoSlotsForTonnage:tonnes capacity:capacity slots:10];
    NSUInteger actual=0;for(SCNNode *n in props(scene).childNodes)if([n.name isEqual:@"Crate"])actual++;
    CHECK(visible>0&&actual==(NSUInteger)visible);
    printf("PASS real inventory cargo retains %zu independently rendered crates (%d tonnes), no cargo in the baked model set\n",actual,tonnes);
    const simd_float3 cargoEntry[]={{0,.65,7},{0,.65,10}};
    Walk(w,cargoEntry,sizeof(cargoEntry)/sizeof(*cargoEntry));
    FramePitch(w,r,scene,camera,(simd_float3){-3.2,1.1,8},-.12f,@"cargo-runtime.png");
    const simd_float3 cabin[]={{0,.65,15},{0,.65,21},{0,.65,24.4}};
    Walk(w,cabin,sizeof(cabin)/sizeof(*cabin));Frame(w,r,scene,camera,(simd_float3){-2.8,1.75,24.4},@"bridge-game.png");
    if(!before){
        // Same shipping renderer enters each real station and loads all
        // placements, including the unchanged Freeport sidecar.
        for(NSString *sid in @[@"sluice",@"cinder",@"helix"]){
            NSMutableDictionary *st=[[w careerState] mutableCopy];[st removeObjectForKey:@"fleetWorld"];st[@"dock"]=sid;st[@"lastDock"]=sid;
            CHECK([w loadCareer:st]&&[w.interior isEqual:sid]);
            ObservedSync(r,scene,vp,[sid stringByAppendingString:@"-provider"]);ObservedSync(r,scene,vp,[sid stringByAppendingString:@"-repeat"]);CHECK(sw.renderer);CheckScene(scene,sid);
        }
        NSURL *legacy=[[NSBundle mainBundle].resourceURL URLByAppendingPathComponent:@"legacy-no-color.scn"];
        SCNScene *old=[SCNScene sceneWithURL:legacy options:nil error:NULL];CHECK(old);
        __block BOOL seen=NO;[old.rootNode enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop){
            if(!node.geometry)return;seen=YES;CHECK(![node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].count);
            // Deliberately asymmetric original source chart through the real
            // production default BakeModels/ObjLoader path. This independent
            // native readback guards the Q3 compiler's same V convention.
            SCNGeometrySource *uv=[node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
            const float expected[]={.125f,.8f,.875f,.6f,.25f,.1f};CHECK(uv&&uv.vectorCount==3);
            for(int i=0;i<3;i++)for(int j=0;j<2;j++)CHECK(fabsf(component(uv,i,j)-expected[i*2+j])<1e-6f);
        }];CHECK(seen);printf("PASS real native independent OBJ baker uses (source U, 1-source V); historical no-color contract unchanged\n");
    }
    // Actual same entry, inputs and orbit camera both before and after the
    // galley fit-out. A staged baseline is current shipped PR art, not a
    // replacement map or artist screenshot. No private actor pack needed.
    NSMutableDictionary *freeport=[[w careerState] mutableCopy];[freeport removeObjectForKey:@"fleetWorld"];freeport[@"dock"]=@"freeport";freeport[@"lastDock"]=@"freeport";
    CHECK([w loadCareer:freeport]&&[w.interior isEqual:@"freeport"]);ObservedSync(r,scene,vp,@"freeport-provider");ObservedSync(r,scene,vp,@"freeport-repeat");CHECK(sw.renderer);
    CheckScene(scene,@"freeport");Steward(w);
    if(!before&&!bakedScene){Closeup(scene,@"GalleyWashKit");Closeup(scene,@"GalleyDishRack");Closeup(scene,@"GalleyHotLine");Closeup(scene,@"GalleyCookware");Closeup(scene,@"GalleyChiller");Closeup(scene,@"GalleyMealTray");Closeup(scene,@"MessTable");Closeup(scene,@"MessBench");Closeup(scene,@"MessNotice");Closeup(scene,@"MessWasteSort");}
    const simd_float3 messApproach[]={{0,0,9},{3.5,0,11.8}};
    Walk(w,messApproach,sizeof(messApproach)/sizeof(*messApproach));
    FramePitch(w,r,scene,camera,(simd_float3){0,3.8,23.8},.12f,@"freeport-wall-wayfinding.png");
    const simd_float3 messEntry[]={{4.4,0,20.8},{5.7,0,23.1},{5.7,0,26.2},{4,0,26.6}};
    Walk(w,messEntry,sizeof(messEntry)/sizeof(*messEntry));
    FramePitch(w,r,scene,camera,(simd_float3){6.35,1.3,31.25},-.10f,@"galley-entry.png");
    const simd_float3 washView[]={{3.7,0,28.25}};
    Walk(w,washView,sizeof(washView)/sizeof(*washView));FramePitch(w,r,scene,camera,(simd_float3){6.1,1.1,28.0},-.16f,@"galley-wash.png");
    const simd_float3 cookView[]={{3.7,0,30.25}};
    Walk(w,cookView,sizeof(cookView)/sizeof(*cookView));FramePitch(w,r,scene,camera,(simd_float3){6.3,1.15,31.25},-.12f,@"galley-hot.png");
    const simd_float3 serveView[]={{3.5,0,33.2}};
    Walk(w,serveView,sizeof(serveView)/sizeof(*serveView));FramePitch(w,r,scene,camera,(simd_float3){6.7,1.2,34.4},-.08f,@"galley-serving.png");
    const simd_float3 dining[]={{3.6,0,26.5},{-3.55,0,26.5},{-3.55,0,30.6}};
    Walk(w,dining,sizeof(dining)/sizeof(*dining));FramePitch(w,r,scene,camera,(simd_float3){-5.65,1.0,32.8},-.15f,@"mess-dining.png");
    const simd_float3 nearerTable[]={{-3.55,0,31.8}};
    Walk(w,nearerTable,sizeof(nearerTable)/sizeof(*nearerTable));
    FramePitch(w,r,scene,camera,(simd_float3){-5.65,.85f,32.8},-.20f,@"mess-table-close.png");
    FramePitch(w,r,scene,camera,(simd_float3){-4.4,1.8f,35.8},-.02f,@"mess-notice.png");
    FramePitch(w,r,scene,camera,(simd_float3){-7.75,1.1f,35.27},-.09f,@"mess-recycling.png");
    const simd_float3 depart[]={{-3.55,0,26.5},{-5.7,0,25.1},{-5.7,0,23.0},{-4.4,0,20.8},{-3.5,0,11.8},{0,0,9}};
    Walk(w,depart,sizeof(depart)/sizeof(*depart));
    // Actual Helix normal-input route from the authored start to both beds
    // and sample-prep worktop, then the same original isolation exit.
    NSMutableDictionary *helix=[[w careerState] mutableCopy];[helix removeObjectForKey:@"fleetWorld"];helix[@"dock"]=@"helix";helix[@"lastDock"]=@"helix";
    CHECK([w loadCareer:helix]&&[w.interior isEqual:@"helix"]);ObservedSync(r,scene,vp,@"helix-provider");ObservedSync(r,scene,vp,@"helix-repeat");CheckScene(scene,@"helix");
    ClinicDuty(w);
    if(!before&&!bakedScene){Closeup(scene,@"ClinicalBed");Closeup(scene,@"ClinicalHeadwall");Closeup(scene,@"ClinicalPrepCabinet");Closeup(scene,@"ClinicalAnalyzer");}
    const simd_float3 clinicEntry[]={{0,0,9},{0,0,11.3},{0,0,17},{-7,0,17},{-15.9,0,16.75},{-16.5,0,18.9}};
    Walk(w,clinicEntry,sizeof(clinicEntry)/sizeof(*clinicEntry));
    FramePitch(w,r,scene,camera,(simd_float3){-17.8,3.68,19.0},.20f,@"clinical-wall-wayfinding.png");
    const simd_float3 clinicInside[]={{-22,0,18.9}};
    Walk(w,clinicInside,sizeof(clinicInside)/sizeof(*clinicInside));
    FramePitch(w,r,scene,camera,(simd_float3){-24.25,1.3,15.25},-.07f,@"clinical-entry.png");
    const simd_float3 firstBed[]={{-22,0,16.0}};
    Walk(w,firstBed,sizeof(firstBed)/sizeof(*firstBed));
    FramePitch(w,r,scene,camera,(simd_float3){-24.55,.9,15.25},-.15f,@"clinical-bed.png");
    const simd_float3 prep[]={{-20.1,0,16.2}};
    Walk(w,prep,sizeof(prep)/sizeof(*prep));
    FramePitch(w,r,scene,camera,(simd_float3){-19.85,.95,13.84},-.18f,@"clinical-worktop.png");
    const simd_float3 secondBed[]={{-22,0,16.0},{-22,0,18.9},{-22,0,21.5}};
    Walk(w,secondBed,sizeof(secondBed)/sizeof(*secondBed));
    FramePitch(w,r,scene,camera,(simd_float3){-24.55,1.0,22.0},-.13f,@"clinical-bed2.png");
    const simd_float3 clinicExit[]={{-22,0,18.9},{-16.5,0,18.9},{-15.9,0,16.75},{-7,0,17},{0,0,17},{0,0,9}};
    Walk(w,clinicExit,sizeof(clinicExit)/sizeof(*clinicExit));
    return 0;
}}
