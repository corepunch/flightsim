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
static void RPRepeat(SCNRenderer *r,SCNScene *s,SCNNode *cam,NSString *file,CGSize size,NSData *original){
 const char *path=getenv("DRIFT_PRISTINE_PROBE");if(!path)return;
 NSDictionary *points=@{@"galley-entry.png":@[@[@552,@313]],@"galley-wash.png":@[@[@987,@327]],@"galley-serving.png":@[@[@469,@327],@[@399,@329]],@"galley-hot.png":@[@[@705,@321]],@"freeport-wall-wayfinding.png":@[@[@233,@305]],@"receiving-game.png":@[]};
 NSArray *samples=points[file];if(!samples)return;
 @autoreleasepool {
 NSString *dest=[@(path) stringByAppendingPathComponent:file];NSArray *a=RPState(s,cam);CHECK([original writeToFile:[dest stringByAppendingString:@".initial.png"] atomically:YES]);
 for(int i=1;i<=3;i++){@autoreleasepool {SCNRenderer *rr=r;if(i==3){rr=[SCNRenderer rendererWithDevice:r.device options:nil];rr.scene=s;rr.pointOfView=cam;rr.autoenablesDefaultLighting=NO;}
 NSData *next=RPShot(rr,size);CHECK(([next writeToFile:[dest stringByAppendingFormat:@".%d.png",i] atomically:YES]));}}
 NSArray *b=RPState(s,cam);simd_float4x4 transform=cam.simdWorldTransform;NSMutableArray *columns=[NSMutableArray array];
 for(int j=0;j<4;j++)for(int k=0;k<4;k++)[columns addObject:@(transform.columns[j][k])];
 NSDictionary *meta=@{@"pre":a,@"post":b,@"worldStateUnchanged":@([a isEqual:b]),@"cameraColumnMajor":columns,@"verticalFOV":@(cam.camera.projectionDirection==SCNCameraProjectionDirectionVertical),@"fovDegrees":@(cam.camera.fieldOfView),@"size":@[@(size.width),@(size.height)]};
 CHECK([[NSJSONSerialization dataWithJSONObject:meta options:0 error:nil] writeToFile:[dest stringByAppendingString:@".state.json"] atomically:YES]);
 for(NSArray *xy in samples){float x=[xy[0] floatValue],y=[xy[1] floatValue],tf=tanf(cam.camera.fieldOfView*(M_PI/360.)),aspect=size.width/size.height;
 float sx=(2*(x+.5)/size.width-1),sy=(1-2*(y+.5)/size.height);float tx=tf,ty=tf;if(cam.camera.projectionDirection==SCNCameraProjectionDirectionVertical)tx*=aspect;else ty/=aspect;
 SCNVector3 start=[cam convertPosition:SCNVector3Zero toNode:s.rootNode],end=[cam convertPosition:SCNVector3Make(400*sx*tx,400*sy*ty,-400) toNode:s.rootNode];
 NSArray *hs=[s.rootNode hitTestWithSegmentFromPoint:start toPoint:end options:@{SCNHitTestBackFaceCullingKey:@NO}];NSMutableArray *hit=[NSMutableArray array];
 for(SCNHitTestResult *v in hs){SCNNode *node=v.node;SCNVector3 p=v.worldCoordinates;[hit addObject:@{@"node":node.name?:@"",@"parent":node.parentNode.name?:@"",@"item":@(v.geometryIndex),@"face":@(v.faceIndex),@"world":@[@(p.x),@(p.y),@(p.z)],@"materials":[node.geometry.materials valueForKey:@"name"]?:@[]}];if(hit.count>=12)break;}
 NSData *hits=[NSJSONSerialization dataWithJSONObject:hit options:0 error:nil];CHECK(([hits writeToFile:[dest stringByAppendingFormat:@".%.0f-%.0f.hits.json",x,y] atomically:YES]));}
 }}
