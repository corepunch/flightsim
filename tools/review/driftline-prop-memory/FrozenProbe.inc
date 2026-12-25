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
 RFStore(RPShot(r,size),dir,@"unmodified-repeat");
 // Diagnostic only, after the genuine four-sample source image. Compare the same
 // immutable scene/color, not a potential shipping setting.
 { NSImage *one=[r snapshotAtTime:1 withSize:size antialiasingMode:SCNAntialiasingModeNone];
  NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:one.TIFFRepresentation];CHECK(bmp);
  RFStore([bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}],dir,@"original-1x-diagnostic"); }
 NSMutableArray<SCNLight*> *casters=[NSMutableArray array];
 [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
    if(!n.light.castsShadow)return;for(SCNNode *p=n;p;p=p.parentNode)if(p.hidden)return;[casters addObject:n.light];}];
 for(SCNLight*l in casters)l.castsShadow=NO;[SCNTransaction flush];RFStore(RPShot(r,size),dir,@"dynamic-shadows-off-diagnostic");
 for(SCNLight*l in casters)l.castsShadow=YES;[SCNTransaction flush];RFStore(RPShot(r,size),dir,@"dynamic-shadows-restored");
 NSMutableArray<NSNumber*> *order=[NSMutableArray array];for(SCNNode *n in kit)[order addObject:@(n.renderingOrder)];
 for(SCNNode *n in kit)n.renderingOrder=-512;[SCNTransaction flush];RFStore(RPShot(r,size),dir,@"opaque-wash-first-diagnostic");
 for(SCNNode *n in kit)n.renderingOrder=512;[SCNTransaction flush];RFStore(RPShot(r,size),dir,@"opaque-wash-last-diagnostic");
 for(NSUInteger i=0;i<kit.count;i++)kit[i].renderingOrder=order[i].integerValue;
 [SCNTransaction flush];
 for(SCNNode *n in kit)n.hidden=YES;[SCNTransaction flush];RFStore(RPShot(r,size),dir,@"without-wash");
 for(NSUInteger i=0;i<kit.count;i++)kit[i].hidden=[visibility[i] boolValue];
 [SCNTransaction flush];RFStore(RPShot(r,size),dir,@"restored");
 // Record all genuine BSP batch digests and names separately from dynamic nodes.
 NSMutableArray *worldRows=[NSMutableArray array];for(SCNNode *n in geometry){if(![n.name hasPrefix:@"textures/"])continue;[worldRows addObject:@[n.name?:@"",RPNode(n,cache)]];}
 NSDictionary *summary=@{@"kit":hashes,@"lights":lights,@"allWorld":worldRows,@"camera":RPNode(cam,cache),@"effectiveShadowLights":@(casters.count),@"jitters":@(r.jitteringEnabled),@"near":@(cam.camera.zNear),@"far":@(cam.camera.zFar),@"iso":@(cam.camera.exposureAdaptationBrighteningSpeedFactor),@"hdr":@(cam.camera.wantsHDR),@"autoZ":@(cam.camera.automaticallyAdjustsZRange)};
 CHECK([[NSJSONSerialization dataWithJSONObject:summary options:0 error:nil] writeToFile:[dir stringByAppendingPathComponent:@"owner.json"] atomically:YES]);
 }}
