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

static NSString *RQHit(SCNHitTestResult *h,NSMapTable *ids) {
 SCNVector3 p=h.worldCoordinates,n=h.worldNormal;
 CGPoint uv=[h textureCoordinatesWithMappingChannel:0];
 return [NSString stringWithFormat:@"%lu:%zd:%zd:%a,%a,%a:%a,%a,%a:%a,%a",
   (unsigned long)[[ids objectForKey:h.node]unsignedLongValue],h.geometryIndex,h.faceIndex,
   (double)p.x,(double)p.y,(double)p.z,(double)n.x,(double)n.y,(double)n.z,(double)uv.x,(double)uv.y];
}
static NSArray *RQRays(SCNScene *s,SCNNode*cam,NSMapTable *ids){
 // Real native segment picks through the actual camera frustum. The sample pattern does not
 // use known face IDs and is unchanged for both draw orders; retain near hit AND whole hit set.
 NSMutableArray *out=[NSMutableArray array];
 for(int y=-1;y<=1;y++)for(int x=-2;x<=2;x++) {
  SCNVector3 from=[cam convertPosition:SCNVector3Make(0,0,0) toNode:s.rootNode];
  SCNVector3 to=[cam convertPosition:SCNVector3Make(45*x,36*y,-240) toNode:s.rootNode];
  NSArray *hits=[s.rootNode hitTestWithSegmentFromPoint:from toPoint:to
           options:@{SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeAll),SCNHitTestOptionClipToZRange:@NO,SCNHitTestOptionBackFaceCulling:@NO}];
  NSMutableArray *keys=[NSMutableArray array];double nearest=INFINITY;NSString*front=@"";
  for(SCNHitTestResult *h in hits){NSString*v=RQHit(h,ids);[keys addObject:v];
   SCNVector3 w=h.worldCoordinates;double dx=w.x-from.x,dy=w.y-from.y,dz=w.z-from.z;
   double d=dx*dx+dy*dy+dz*dz;
   if(d<nearest || (d==nearest && [v compare:front]==NSOrderedAscending)){nearest=d;front=v;}
  }
  [keys sortUsingSelector:@selector(compare:)];[out addObject:@[front,keys]];
 } return out;
}
static NSArray *RQGPU(SCNRenderer*r,CGSize size,id<MTLTexture>color,id<MTLTexture>z,id<MTLTexture>resolve) {
 NSMutableArray *rows=[NSMutableArray array];id<MTLCommandQueue>q=r.commandQueue;CHECK(q);
 for(unsigned i=0;i<18;i++)@autoreleasepool {
  MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture=color;pass.colorAttachments[0].resolveTexture=resolve;
  pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionMultisampleResolve;
  pass.depthAttachment.texture=z;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.storeAction=MTLStoreActionDontCare;
  id<MTLCommandBuffer>cb=[q commandBuffer];CHECK(cb);
  double st=CACurrentMediaTime();
  [r renderAtTime:1 viewport:CGRectMake(0,0,size.width,size.height) commandBuffer:cb passDescriptor:pass];
  double cpu=CACurrentMediaTime()-st;[cb commit];[cb waitUntilCompleted];CHECK(!cb.error&&cb.status==MTLCommandBufferStatusCompleted);
  if(i>=6){double gpu=cb.GPUEndTime-cb.GPUStartTime;CHECK(gpu>0&&isfinite(gpu));[rows addObject:@[@(cpu*1000),@(gpu*1000)]];}
 }
 return rows;
}
static id<MTLTexture> RQTarget(id<MTLDevice>d,MTLPixelFormat f,CGSize s,NSUInteger samples,BOOL transient) {
 MTLTextureDescriptor*desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:(NSUInteger)s.width height:(NSUInteger)s.height mipmapped:NO];
 desc.textureType=samples==1?MTLTextureType2D:MTLTextureType2DMultisample;desc.sampleCount=samples;
 desc.storageMode=transient?MTLStorageModeMemoryless:MTLStorageModePrivate;desc.usage=MTLTextureUsageRenderTarget;id<MTLTexture>t=[d newTextureWithDescriptor:desc];CHECK(t);return t;
}
static void RQSet(NSArray *nodes,BOOL stable) {
 NSInteger ord=-(NSInteger)nodes.count;
 for(SCNNode *n in nodes)n.renderingOrder=stable?ord++:0;
 [SCNTransaction flush];
}
static void RPRepeat(SCNRenderer *r,SCNScene *scene,SCNNode *cam,NSString *file,CGSize size,NSData *original){
 const char*path=getenv("DRIFT_PRISTINE_PROBE");if(!path)return;
 @autoreleasepool{
 NSArray *frames=@[@"receiving-game.png",@"loader-game.png",@"cargo-runtime.png",@"bridge-game.png",@"freeport-wall-wayfinding.png",@"galley-entry.png",@"galley-wash.png",@"galley-hot.png",@"galley-serving.png",@"mess-dining.png",@"mess-table-close.png",@"mess-notice.png",@"mess-recycling.png",@"clinical-wall-wayfinding.png",@"clinical-entry.png",@"clinical-bed.png",@"clinical-worktop.png",@"clinical-bed2.png"];
 if(![frames containsObject:file])return;
 NSString *dir=[@(path) stringByAppendingPathComponent:file.stringByDeletingPathExtension];CHECK([NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]);
 NSMapTable *ids=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory];
 NSMutableArray *eligible=[NSMutableArray array],*audit=[NSMutableArray array],*excluded=[NSMutableArray array];
 [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
    [ids setObject:@(1+ids.count) forKey:n];if(!n.geometry)return;
    if(RQOpaque(n)){[eligible addObject:n];[audit addObject:n.name];}
    else [excluded addObject:@[n,@(n.renderingOrder)]];
 }];
 CHECK(eligible.count>0);
 NSArray*initialPicks=RQRays(scene,cam,ids);NSUInteger raysHit=0,totalHits=0;
 for(NSArray *ray in initialPicks){raysHit+=[ray[0] length]>0;totalHits+=[ray[1] count];}
 CHECK(raysHit>0&&totalHits>=raysHit);
 RFStore(original,dir,@"stock");
 RQSet(eligible,YES);RFStore(RPShot(r,size),dir,@"canonical");
 CHECK([RQRays(scene,cam,ids)isEqualToArray:initialPicks]);
 for(NSArray *x in excluded) CHECK(((SCNNode*)x[0]).renderingOrder==[x[1] integerValue]);
 RQSet(eligible,NO);RFStore(RPShot(r,size),dir,@"restored");CHECK([RQRays(scene,cam,ids)isEqualToArray:initialPicks]);
 NSMutableDictionary *report=[@{@"actualWorld":file,@"eligible":audit,@"unmodifiedNodes":@(excluded.count),@"positiveRays":@(raysHit),@"allHits":@(totalHits),@"matchedBeforeAfterRestore":@YES} mutableCopy];
 BOOL timed=[@[@"receiving-game.png",@"freeport-wall-wayfinding.png",@"clinical-entry.png"] containsObject:file];
 if(timed){
  CHECK([r.device supportsTextureSampleCount:4]);
  id<MTLTexture>col=RQTarget(r.device,MTLPixelFormatBGRA8Unorm_sRGB,size,4,NO);
  id<MTLTexture>z=RQTarget(r.device,MTLPixelFormatDepth32Float,size,4,YES);
  id<MTLTexture>resolve=RQTarget(r.device,MTLPixelFormatBGRA8Unorm_sRGB,size,1,NO);
  BOOL odd=getenv("DRIFT_QUEUE_REVERSE")!=NULL;NSMutableDictionary *timings=[NSMutableDictionary dictionary];
  for(unsigned k=0;k<2;k++){
   BOOL can=(k!=0)^odd;RQSet(eligible,can);
   timings[can?@"canonical":@"stock"]=RQGPU(r,size,col,z,resolve);
  }
  RQSet(eligible,NO);report[@"isolated4xRenderTimingsMs"]=timings;
 }
 CHECK([[NSJSONSerialization dataWithJSONObject:report options:0 error:nil]writeToFile:[dir stringByAppendingPathComponent:@"order.json"] atomically:YES]);
 }
}
