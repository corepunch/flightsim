// QA-only: inspect frozen, already-rendered scene; never rerun simulation or alter geometry.
static unsigned long long RPBytes(unsigned long long h,const void *bytes,NSUInteger len){
 const unsigned char *p=bytes;for(NSUInteger i=0;i<len;i++){h^=p[i];h*=1099511628211ULL;}return h;
}
static unsigned long long RPString(unsigned long long h,NSString *s){const char *v=s.UTF8String?:"";return RPBytes(h,v,strlen(v)+1);}
static unsigned long long RPData(NSMapTable *cache,NSData *d){
 if(!d)return 0;NSNumber *it=[cache objectForKey:d];if(it)return it.unsignedLongLongValue;
 unsigned long long h=RPBytes(14695981039346656037ULL,d.bytes,d.length);[cache setObject:@(h) forKey:d];return h;
}
static NSNumber *RPNode(SCNNode *n,NSMapTable *cache){
 unsigned long long h=RPString(14695981039346656037ULL,n.name);simd_float4x4 mat=n.simdWorldTransform;h=RPBytes(h,&mat,sizeof mat);
 NSInteger p[]={n.isHidden,n.castsShadow,n.renderingOrder,(NSInteger)n.categoryBitMask};h=RPBytes(h,p,sizeof p);
 for(SCNGeometrySource *gs in n.geometry.geometrySources){
  NSUInteger a[]={gs.vectorCount,gs.componentsPerVector,gs.bytesPerComponent,gs.dataOffset,gs.dataStride,gs.floatComponents};h=RPString(h,gs.semantic);h=RPBytes(h,a,sizeof a);unsigned long long d=RPData(cache,gs.data);h=RPBytes(h,&d,sizeof d);
 }
 for(SCNGeometryElement *e in n.geometry.geometryElements){NSUInteger a[]={e.primitiveType,e.primitiveCount,e.bytesPerIndex};h=RPBytes(h,a,sizeof a);unsigned long long d=RPData(cache,e.data);h=RPBytes(h,&d,sizeof d);}
 for(SCNMaterial *m in n.geometry.materials){h=RPString(h,m.name);h=RPString(h,m.lightingModelName);NSInteger a[]={m.doubleSided,m.writesToDepthBuffer,m.readsFromDepthBuffer,m.blendMode,m.cullMode};h=RPBytes(h,a,sizeof a);
 for(SCNMaterialProperty *v in @[m.diffuse,m.emission,m.multiply,m.transparent]){h=RPString(h,NSStringFromClass([v.contents class]));double x=v.intensity;h=RPBytes(h,&x,sizeof x);}}
 return @(h);
}
static NSArray *RPState(SCNScene *s,SCNNode *cam){
 NSMapTable *cache=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory];
 NSMutableArray *nodes=[NSMutableArray array];[s.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){[nodes addObject:RPNode(n,cache)];}];
 long long unsigned order=14695981039346656037ULL,set=order;
 for(NSNumber *v in nodes){uint64_t x=v.unsignedLongLongValue;order=RPBytes(order,&x,sizeof x);}
 for(NSNumber *v in [nodes sortedArrayUsingSelector:@selector(compare:)]){uint64_t x=v.unsignedLongLongValue;set=RPBytes(set,&x,sizeof x);}
 return @[@(nodes.count),@(order),@(set),RPNode(cam,cache)];
}
static NSData *RPShot(SCNRenderer *r,CGSize size){NSImage *im=[r snapshotAtTime:1 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];CHECK(im);
 NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation];CHECK(bmp);return [bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}];}
// Scratch-only controlled differential. Full game images and all original tests are separate from these probes.
static void RFStore(NSData *d,NSString *p,NSString *key){CHECK([d writeToFile:[p stringByAppendingPathComponent:[key stringByAppendingString:@".png"]] atomically:YES]);}
// Diagnostic generic opaque queues only; never change authored/translucent ordering.
// Missing or unproved opacity excludes a batch instead of making it opaque.
static BOOL RQSourceOpaque(id value) {
    if (!value) return YES;
    if ([value isKindOfClass:NSColor.class]) return [(NSColor*)value alphaComponent]>=1;
    if ([value isKindOfClass:NSImage.class] || [value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class]) return NO;
    if(CFGetTypeID((__bridge CFTypeRef)value)!=CGImageGetTypeID())return NO;
    CGImageAlphaInfo a=CGImageGetAlphaInfo((__bridge CGImageRef)value);
    return a==kCGImageAlphaNone||a==kCGImageAlphaNoneSkipFirst||a==kCGImageAlphaNoneSkipLast;
}
static BOOL RQOpaque(SCNNode *n) {
    if (!n.geometry || ![n.name hasPrefix:@"textures/"] || n.renderingOrder!=0) return NO;
    for(SCNNode*p=n;p;p=p.parentNode)if(p.opacity!=1)return NO;
    for(SCNMaterial *m in n.geometry.materials){
        if(!m.readsFromDepthBuffer||!m.writesToDepthBuffer||m.transparency!=1||m.program||m.shaderModifiers.count) return NO;
        if(m.transparent.contents) {
          if(![m.transparent.contents isKindOfClass:NSColor.class])return NO;
          NSColor *c=[(NSColor*)m.transparent.contents colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
          if(!c||c.redComponent!=1||c.greenComponent!=1||c.blueComponent!=1||c.alphaComponent!=1||m.transparent.intensity!=1)return NO;
        }
        if(m.blendMode!=SCNBlendModeAlpha && m.blendMode!=SCNBlendModeReplace)return NO;
        if(!RQSourceOpaque(m.diffuse.contents)) return NO;
    }
    // Existing static geometry can carry vertex alpha. Certify the REAL bytes,
    // respecting each interleaved stream's offsets and strides.
    for(SCNGeometrySource *c in [n.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticColor]){
        if(c.componentsPerVector==3)continue;
        if(c.componentsPerVector!=4||!c.data||!c.vectorCount)return NO;
        NSUInteger stride=c.dataStride?:c.bytesPerComponent*4,off=c.dataOffset,bpc=c.bytesPerComponent;
        if(!bpc||stride<4*bpc||off>c.data.length||4*bpc>c.data.length-off||(c.vectorCount-1)>(c.data.length-off-4*bpc)/stride)return NO;
        const uint8_t*p=c.data.bytes;
        for(NSUInteger i=0;i<c.vectorCount;i++){
           const uint8_t *a=p+off+i*stride+bpc*3;
           if(c.floatComponents&&bpc==4){float v;memcpy(&v,a,4);if(v!=1.f)return NO;}
           else if(!c.floatComponents&&bpc==1){if(*a!=255)return NO;}else return NO;
        }
    }
    return n.geometry.materials.count>0;
}
static NSNumber *RQDepth(SCNNode *n,SCNNode*camera){
    SCNVector3 lo,hi;if(![n getBoundingBoxMin:&lo max:&hi])return @(0);
    simd_float4x4 toEye=simd_mul(simd_inverse(camera.simdWorldTransform),n.simdWorldTransform);
    float nearest=INFINITY;
    for(unsigned b=0;b<8;b++){simd_float4 p={(b&1)?hi.x:lo.x,(b&2)?hi.y:lo.y,(b&4)?hi.z:lo.z,1.f};nearest=fminf(nearest,-simd_mul(toEye,p).z);}
    return @(nearest);
}
static NSDictionary *RQQueues(SCNRenderer*r,SCNNode*camera,NSArray<SCNNode*>*geometry,CGSize size,NSString*dir){
    NSMutableArray *entries=[NSMutableArray array],*audit=[NSMutableArray array];NSUInteger rejected=0;
    for(SCNNode*n in geometry){
        if(!RQOpaque(n)){if([n.name hasPrefix:@"textures/"])rejected++; continue;}
        NSNumber *index=@(entries.count);NSNumber *depth=RQDepth(n,camera);
        [entries addObject:@[n,index,depth]];[audit addObject:@[n.name,index,depth]];
    }
    // The Q3 loader already attaches semantic material / atlas / spatial cells in
    // deterministic key order, so its established traversal IS a stable tie breaker.
    NSArray *front=[entries sortedArrayUsingComparator:^NSComparisonResult(NSArray *a,NSArray*b){
         NSComparisonResult d=[a[2] compare:b[2]];return d!=NSOrderedSame?d:[a[1] compare:b[1]];}];
    for(NSArray *queue in @[entries,front]){
       NSInteger order=-(NSInteger)queue.count;
       for(NSArray *entry in queue){SCNNode *n=entry[0];CHECK(!n.renderingOrder);n.renderingOrder=order++;}
       [SCNTransaction flush];RFStore(RPShot(r,size),dir,queue==(id)entries?@"canonical-opaque-queue":@"front-to-back-opaque-queue");
       for(NSArray *entry in queue){SCNNode *n=entry[0];n.renderingOrder=0;}
       [SCNTransaction flush];
    }
    return @{@"certified":audit,@"unprovenOrAuthored":@(rejected)};
}

static void RPRepeat(SCNRenderer *r,SCNScene *scene,SCNNode *cam,NSString *file,CGSize size,NSData *original){
 const char *path=getenv("DRIFT_PRISTINE_PROBE");if(!path||![file isEqual:@"freeport-wall-wayfinding.png"])return;
 @autoreleasepool{
 NSString *dir=@(path);RFStore(original,dir,@"real");NSMutableArray<SCNNode*> *kit=[NSMutableArray array],*geometry=[NSMutableArray array];
 [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){if(!n.geometry)return;
 if([n.name isEqual:@"textures/drift-props/propherogalleywashkit0"])[kit addObject:n];
 [geometry addObject:n];}];CHECK(kit.count>0);
 NSMutableArray *hashes=[NSMutableArray array],*visibility=[NSMutableArray array],*lights=[NSMutableArray array];
 NSMapTable *cache=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory];
 for(SCNNode *n in kit){[hashes addObject:RPNode(n,cache)];[visibility addObject:@(n.hidden)];}
 [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *st){if(n.light){simd_float4x4 mat=n.simdWorldTransform;[lights addObject:@[n.name?:@"",n.light.type?:@"",@(n.light.intensity),@(n.hidden),@(n.light.castsShadow),@(RPBytes(14695981039346656037ULL,&mat,sizeof mat))]];}}];

 NSDictionary *opaqueQueues=RQQueues(r,cam,geometry,size,dir);
 RFStore(RPShot(r,size),dir,@"queue-restored");
 // Duplicate only this static BSP copy in an otherwise empty control. It receives
 // the exact gameplay material and transform, not recreated Quake triangles.
 SCNScene *solo=[SCNScene scene];solo.background.contents=NSColor.blackColor;
 SCNNode *camera=[SCNNode node];camera.camera=[cam.camera copy];[solo.rootNode addChildNode:camera];camera.simdWorldTransform=cam.simdWorldTransform;
 NSMutableArray<SCNNode*> *parts=[NSMutableArray array];for(SCNNode *src in kit){SCNNode *p=[SCNNode nodeWithGeometry:src.geometry];p.hidden=src.hidden;p.castsShadow=src.castsShadow;p.categoryBitMask=src.categoryBitMask;
 [solo.rootNode addChildNode:p];p.simdWorldTransform=src.simdWorldTransform;[parts addObject:p];}
 SCNRenderer *sr=[SCNRenderer rendererWithDevice:r.device options:nil];sr.scene=solo;sr.pointOfView=camera;sr.autoenablesDefaultLighting=NO;
 [SCNTransaction flush];RFStore(RPShot(sr,size),dir,@"isolated-real-material");
 for(SCNNode *p in parts){
 SCNGeometry *copy=[p.geometry copy];NSMutableArray *m=[NSMutableArray array];for(SCNMaterial *ref in p.geometry.materials){SCNMaterial *plain=[SCNMaterial material];plain.lightingModelName=SCNLightingModelConstant;plain.diffuse.contents=NSColor.whiteColor;plain.doubleSided=ref.doubleSided;plain.cullMode=ref.cullMode;[m addObject:plain];}copy.materials=m;p.geometry=copy;
 }
 [SCNTransaction flush];RFStore(RPShot(sr,size),dir,@"isolated-matte");
 // Diagnostic visibility counterfactual only AFTER untouched normal image. No
 // mutation to gameplay: restore every original state and recapture before returning.
 for(SCNNode *n in kit)n.hidden=YES;[SCNTransaction flush];RFStore(RPShot(r,size),dir,@"without-wash");
 for(NSUInteger i=0;i<kit.count;i++)kit[i].hidden=[visibility[i] boolValue];
 [SCNTransaction flush];RFStore(RPShot(r,size),dir,@"restored");
 // Record all genuine BSP batch digests and names separately from dynamic nodes.
 NSMutableArray *worldRows=[NSMutableArray array];for(SCNNode *n in geometry){if(![n.name hasPrefix:@"textures/"])continue;[worldRows addObject:@[n.name?:@"",RPNode(n,cache)]];}
 NSDictionary *summary=@{@"kit":hashes,@"lights":lights,@"allWorld":worldRows,@"camera":RPNode(cam,cache),@"opaqueQueues":opaqueQueues,@"near":@(cam.camera.zNear),@"far":@(cam.camera.zFar),@"iso":@(cam.camera.exposureAdaptationBrighteningSpeedFactor),@"hdr":@(cam.camera.wantsHDR),@"autoZ":@(cam.camera.automaticallyAdjustsZRange)};
 CHECK([[NSJSONSerialization dataWithJSONObject:summary options:0 error:nil] writeToFile:[dir stringByAppendingPathComponent:@"owner.json"] atomically:YES]);
 }}
