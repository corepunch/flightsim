#import "Review.h"
#import "../../city-authoring/render/RailInstances.h"
#import "../../mesh/MeshPickableAttributes.h"

// Native player input and actual rendered station steel, on the same cooked map.
static const float AccessMezz=4.66f;
@interface HWorld (StationCheckpointReview)
- (NSDictionary *)makeCompletedCheckpoint;
@end

typedef struct {
    simd_float2 center,along,across;
} AccessFrame;

static simd_float3 AccessLocal(AccessFrame f,simd_float3 p) {
    simd_float2 v=p.xz-f.center;
    return (simd_float3){simd_dot(v,f.across),p.y,simd_dot(v,f.along)};
}

static simd_float2 AccessWorld(AccessFrame f,simd_float2 p) {
    return f.center+f.across*p.x+f.along*p.y;
}

static NSData *AccessTriangles(SCNNode *root,AccessFrame f) {
    NSMutableData *out=[NSMutableData data];
    [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop){
        SCNGeometry *geometry=node.geometry;
        if(!geometry)return;
        SCNGeometrySource *source=[geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        if(!source)return;
        ReviewRequire(source.floatComponents&&source.bytesPerComponent==sizeof(float)&&source.componentsPerVector==3,
                      @"Unexpected steel vertex source");
        NSMutableData *points=[NSMutableData dataWithLength:source.vectorCount*sizeof(simd_float3)];
        simd_float3 *v=points.mutableBytes;
        for(NSInteger j=0;j<source.vectorCount;j++){
            const uint8_t *raw=source.data.bytes;
            float p[3];memcpy(p,raw+source.dataOffset+j*source.dataStride,sizeof(p));
            v[j]=AccessLocal(f,[node simdConvertPosition:(simd_float3){p[0],p[1],p[2]} toNode:nil]);
        }
        for(SCNGeometryElement *element in geometry.geometryElements){
            ReviewRequire(element.primitiveType==SCNGeometryPrimitiveTypeTriangles&&
               (element.bytesPerIndex==2||element.bytesPerIndex==4),@"Unexpected steel indices");
            const uint8_t *indices=element.data.bytes;
            for(NSInteger j=0;j<element.primitiveCount;j++){
                uint32_t ix[3]={0};
                for(int k=0;k<3;k++)memcpy(ix+k,indices+(j*3+k)*element.bytesPerIndex,element.bytesPerIndex);
                LCCityTriangle q={v[ix[0]],v[ix[1]],v[ix[2]]};
                simd_float3 lo=simd_min(q.a,simd_min(q.b,q.c)),hi=simd_max(q.a,simd_max(q.b,q.c));
                if(hi.x< -12||lo.x>12||hi.z< -15||lo.z>15||hi.y<0||lo.y>11)continue;
                [out appendBytes:&q length:sizeof(q)];
            }
        }
    }];
    return out;
}

static BOOL AccessSurface(NSData *data,simd_float2 p,float y) {
    const LCCityTriangle *faces=data.bytes;
    for(NSUInteger i=0;i<data.length/sizeof(*faces);i++){
        LCCityTriangle t=faces[i];
        if(fabsf(t.a.y-y)>.025f||fabsf(t.b.y-y)>.025f||fabsf(t.c.y-y)>.025f)continue;
        float actual=LCTriangleHeight(t,p);
        if(isfinite(actual)&&fabsf(actual-y)<.025f)return YES;
    }
    return NO;
}

static float AccessFirstHit(NSData *data,simd_float3 a,simd_float3 b) {
    const LCCityTriangle *faces=data.bytes;simd_float3 d=b-a;float best=INFINITY;
    // Exact segment-triangle intersection against the generated mesh, not
    // an analytic footprint assertion masquerading as a render fit.
    for(NSUInteger i=0;i<data.length/sizeof(*faces);i++){
        LCCityTriangle t=faces[i];simd_float3 u=t.b-t.a,v=t.c-t.a,p=simd_cross(d,v);
        float det=simd_dot(u,p);if(fabsf(det)<1e-7f)continue;
        simd_float3 s=a-t.a;float x=simd_dot(s,p)/det;
        if(x<-.00001f||x>1.00001f)continue;
        simd_float3 q=simd_cross(s,u);float y=simd_dot(d,q)/det;
        if(y<-.00001f||x+y>1.00001f)continue;
        float time=simd_dot(v,q)/det;
        if(time>.0001f&&time<.9999f)best=fminf(best,time);
    }
    return best;
}

static void AccessHeadroom(NSData *mesh,float x,float y,float z) {
    // Character-sized 0.76m corridor, swept center and lateral samples.
    for(int side=-1;side<=1;side++){
        float p=x+.34f*side;
        ReviewRequire(!isfinite(AccessFirstHit(mesh,(simd_float3){p,y+.03f,z},
                                                  (simd_float3){p,y+2.10f,z})),@"Station walk envelope lacks 2.10m headroom");
    }
}

static NSInteger CountTriangles(SCNNode *node) {
    __block NSInteger count=0;
    [node enumerateChildNodesUsingBlock:^(SCNNode *part,BOOL *stop){count+=ReviewTriangles(part.geometry);}];
    return count;
}

// Drive the game fixed tick with analog movement; never set an elevation or
// warp between waypoints. The sole spawn override places us on the street.
static void WalkTo(HWorld *world,simd_float2 target,NSString *leg) {
    for(int tick=0;tick<650;tick++) @autoreleasepool {
        simd_float2 d=target-world.player.position;float distance=simd_length(d);
        if(distance<.045f)return;
        float angle=world.cameraYaw;simd_float2 f=HForward(angle),r={-f.y,f.x};
        simd_float2 move=d/distance*fminf(.65f,distance*1.35f);
        HarborInput input={0};input.move=(simd_float2){simd_dot(move,r),simd_dot(move,f)};
        float before=world.playerBase;
        [world tick:input dt:1.f/60 aspect:1.6f];
        ReviewRequire(fabsf(world.playerBase-before)<=.341f,@"Wrong-layer teleport while walking stairs");
    }
    ReviewRequire(NO,[NSString stringWithFormat:@"%@ blocked at (%.2f,%.2f), Y %.2f; expected (%.2f,%.2f)",leg,
        world.player.position.x,world.player.position.y,world.playerBase,target.x,target.y]);
}
static void CheckStationRestore(HWorld *world,LCCityMap *city,NSData *pack,simd_float2 underTrack) {
    NSError *error=nil;NSDictionary *row=[world makeCompletedCheckpoint];
    ReviewRequire([row[@"player"][@"station"] boolValue],@"Missing real foot-contact checkpoint");
    HWorld *cold=[[HWorld alloc]initWithDirectory:city.directory content:nil deferTraffic:YES error:&error];
    // installQuestPack prepends to the shipping missions; recreate that
    // same ordered full campaign, including its mission contacts, on resume.
    ReviewRequire(cold && [cold installQuestPack:pack error:&error],error.localizedDescription?:@"Cannot rebuild the checkpoint campaign");
    NSMutableDictionary *invalid=[row mutableCopy],*pose=[row[@"player"] mutableCopy];
    pose[@"position"]=@[@(underTrack.x),@(underTrack.y)];invalid[@"player"]=pose;
    ReviewRequire(![cold restoreCompletedCheckpoint:invalid error:nil],@"Restored nonexistent platform above tracks");
    ReviewRequire([cold restoreCompletedCheckpoint:row error:&error],error.localizedDescription?:@"Cannot resume on station floor");
    ReviewRequire(simd_distance(cold.player.position,world.player.position)<.02f&&fabsf(cold.playerBase-world.playerBase)<.02f,
                  @"Cold resume snapped player to the street");
    ReviewRequire([cold startTraffic:&error],error.localizedDescription?:@"Cannot restart traffic safely");
    [cold tick:(HarborInput){0} dt:1.f/60 aspect:1.6f];
    ReviewRequire(fabsf(cold.playerBase-world.playerBase)<.02f,@"First resumed tick lost station support");
}
static void WalkStation(HWorld *world,LCCityMap *city,NSDictionary *station,NSDictionary *rail,AccessFrame f,NSData *pack) {
    NSDictionary *a=station[@"sideAccess"];float top=[rail[@"height"] floatValue]+1.02f;
    float turn=([a[@"upperStart"] floatValue]+[a[@"entry"] floatValue])*.5f;
    float finish=([a[@"upperEnd"] floatValue]+[a[@"landingEnd"] floatValue])*.5f;
    for(NSDictionary *stair in station[@"stairs"]){
        simd_float2 low=LCJSONRenderPoint(stair[@"low"]),high=LCJSONRenderPoint(stair[@"high"]),u=simd_normalize(high-low);
        simd_float2 spawn=low-u*1.4f;world.player.position=spawn;
        world.player.yaw=HBearing(u);world.cameraYaw=world.player.yaw;
        float ground=[city bed:spawn],x=simd_dot(high-f.center,f.across),sign=x>0?1:-1;
        float sx=sign*[a[@"stairCenter"] floatValue];
        simd_float2 pts[]={high, AccessWorld(f,(simd_float2){x,turn}),AccessWorld(f,(simd_float2){sx,turn}),
            AccessWorld(f,(simd_float2){sx,finish}),AccessWorld(f,(simd_float2){sign*5,finish}),
            AccessWorld(f,(simd_float2){sign*5,finish+8})};
        for(int i=0;i<6;i++) {
            WalkTo(world,pts[i],station[@"name"]);
            float wanted=i<3?AccessMezz:top;
            ReviewRequire(fabsf(world.playerBase-wanted)<.03f,@"Player missed an actual stair landing");
        }
        // Attempt to walk onto the moving train envelope: the visible
        // platform is the only support. Wheels and street-level walkers below
        // must not acquire it, and at least the player's radius stays onboard.
        simd_float2 start=world.player.position,delta=-sign*f.across;
        world.cameraYaw=HBearing(delta);HarborInput push={0};push.move=(simd_float2){0,1};
        for(int tick=0;tick<100;tick++)@autoreleasepool{[world tick:push dt:1.f/60 aspect:1.6f];}
        float offset=fabsf(simd_dot(world.player.position-f.center,f.across));
        ReviewRequire(offset>=3.88f&&offset<4.2f&&simd_distance(start,world.player.position)>.5f&&
                      fabsf(world.playerBase-top)<.02f,@"Player crossed platform edge/lost contact");
        simd_float2 under=world.player.position;
        ReviewRequire(fabsf([city pedestrianSurface:under from:@([city bed:under])]-[city bed:under])<.03f&&
                      ![city deckSurfaceAt:under elevation:top tolerance:.25f]&&
                      fabsf([city surface:under from:nil]-[city bed:under])<.03f,
                      @"Street or vehicle selected a pedestrian deck");
        if(stair==[station[@"stairs"] firstObject])CheckStationRestore(world,city,pack,f.center);
        for(int i=5;i>=0;i--)WalkTo(world,pts[i],station[@"name"]);
        WalkTo(world,spawn,station[@"name"]);
        ReviewRequire(fabsf(world.playerBase-ground)<.03f,@"Player did not walk back to the street");
    }
}

// Two instances of the same open girder turn through 90 degrees. Both
// the shared seam and the middle row distinguish the sweep from a rigid box.
static void CheckRailMetal(id<MTLDevice> device) {
    LCRailInstances *renderer=[[LCRailInstances alloc] initWithDevice:device];
    ReviewRequire(renderer!=nil,@"Missing native rail vertex pipeline");
    RailMember m={.size={2,2,2},.axes=matrix_identity_float3x3,.divisions={1,1,2},
                  .startAcross={1,0,0},.endAcross={1,0,1},.slot=LCRailGirder,.mitred=YES};
    RailMember spans[]={m,m};
    spans[1].center=(simd_float3){-1,0,1};
    spans[1].axes.columns[0]=(simd_float3){0,0,1};
    spans[1].axes.columns[2]=(simd_float3){-1,0,0};
    spans[1].startAcross=m.endAcross;
    spans[1].endAcross=spans[1].axes.columns[0];
    NSData *input=[NSData dataWithBytes:spans length:sizeof(spans)];
    NSData *surface=[renderer surfaces:@[input]].firstObject;
    ReviewRequire(surface.length==48*sizeof(MeshPickableVertex),@"Wrong native rail grid");
    const MeshPickableVertex *p=surface.bytes;
    ReviewRequire(p[2].xyz[2]==.5f && p[26].xyz[0]==-.5f && p[2].uv[1]==1,@"Rigid span on a bend");
    for(int side=0;side<2;++side)for(int col=0;col<2;++col) {
        int i=side*6+col;
        ReviewRequire(!memcmp(p[i+4].xyz,p[i+24].xyz,sizeof(p->xyz)),@"Crack at rail joint");
    }
    spans[0].divisions.z=0;
    ReviewRequire(![renderer surfaces:@[input,[NSData dataWithBytes:spans length:sizeof(spans)]]],
                  @"Published an incomplete set of sections");

    if(device.hasUnifiedMemory) {
        LCRailCover covers[]={{{2,3},{0,1},{1,2},5},{{5,6},{1,0},{1,2},5}};
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
                                                                                  width:8 height:8 mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        d.storageMode=MTLStorageModeShared;
        id<MTLTexture> target=[device newTextureWithDescriptor:d];
        ReviewRequire(LCRailDrawCovers(target,[NSData dataWithBytes:covers length:sizeof(covers)],(simd_float2){0,0}),
                      @"Rail shadow instances did not render");
        uint8_t bytes[64];
        [target getBytes:bytes bytesPerRow:8 fromRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0];
        for(int y=0;y<8;++y)for(int x=0;x<8;++x) {
            BOOL inside=(x>=1 && x<3 && y>=1 && y<5) || (x>=3 && x<7 && y>=5 && y<7);
            ReviewRequire(bytes[8*y+x]==(inside?255:0),@"Rail shade raster changed");
        }
    }
    printf("PASS Metal girder instances, curve joints, atomic rejection and ground coverage\n");
}

// Keep the two fixtures in separate 40 m sections with distinct finishes.
static void CheckPackedSteel(NSArray<SCNMaterial *> *palette,id<MTLDevice> device) {
    LCRailAssembly *stream=[[LCRailAssembly alloc] initStreaming:YES];
    LCRailAssembly *full=[[LCRailAssembly alloc] initStreaming:NO];
    for(LCRailAssembly *assembly in @[stream,full])
        [assembly sweepFrom:0 to:2 step:1 build:^(LCRailSteelwork *steel,float i) {
            [steel box:(simd_float3){20+80*i,3,20} along:(simd_float3){0,0,1} size:(simd_float3){2,2,2}
                  slot:(i?LCRailGirder:LCRailConcrete) divisions:(simd_int3){1,1,1} capped:YES overhead:NO];
        }];
    [stream finish];
    LCRailSteelwork *source=[full finish];
    SCNNode *legacy=[source nodeWithPalette:palette],*packed=[source nodeWithPalette:palette device:device];
    ReviewRequire(legacy.childNodes.count==2 && packed.childNodes.count==2,@"Lost rail sections");
    id<MTLBuffer> shared=nil;
    NSUInteger offsets=0;
    for (SCNNode *node in packed.childNodes) {
        SCNGeometry *g=node.geometry,*old=nil;
        for (SCNNode *ref in legacy.childNodes)
            if (ref.geometry.firstMaterial==g.firstMaterial) old=ref.geometry;
        SCNGeometryElement *e=g.geometryElements.firstObject;
        ReviewRequire(old && e.bytesPerIndex==2 && [e.data isEqual:old.geometryElements.firstObject.data],
                      @"Rail materials or compact indices changed");
        SCNGeometrySource *n=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
        SCNGeometrySource *a=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
        id<MTLBuffer> buffer=MeshAttributeBuffer(g,n);
        if (!shared) shared=buffer;
        ReviewRequire(buffer && shared==buffer && buffer==MeshAttributeBuffer(g,a) &&
                      n.dataStride==4 && a.dataStride==4 && a.dataOffset==n.dataOffset+3 &&
                      n.vectorCount==24 && a.vectorCount==24 && buffer.length==48*sizeof(MeshShadingVertex),
                      @"Rail sections must share packed normal and visibility storage");
        ReviewRequire(n.dataOffset==0 || n.dataOffset==24*sizeof(MeshShadingVertex),@"Invalid shading range");
        offsets |= n.dataOffset ? 2 : 1;
        SCNGeometrySource *p=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        SCNGeometrySource *uv=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
        ReviewRequire(p.dataStride==20 && uv.dataStride==20 && uv.dataOffset==12,@"Expected compact CPU surface");
        for (SCNGeometrySource *s in @[p,uv,n,a]) {
            SCNGeometrySource *ref=[old geometrySourcesForSemantic:s.semantic].firstObject;
            const uint8_t *bytes=MeshAttributeBytes(g,s,NULL);
            for (NSUInteger i=0;i<24;++i) {
                const uint8_t *data=bytes+s.dataOffset+i*s.dataStride;
                const uint8_t *orig=(const uint8_t *)ref.data.bytes+ref.dataOffset+i*ref.dataStride;
                if (s==p || s==uv) {
                    ReviewRequire(!memcmp(data,orig,s==p?12:8),@"Rail positions or UVs changed");
                    continue;
                }
                for (int j=0;j<(s==n?3:1);++j) {
                    float f;
                    memcpy(&f,orig+j*sizeof(float),sizeof(f));
                    float actual=s==n ? ((const int8_t *)data)[j]/127.f : data[0]/255.f;
                    ReviewRequire(fabsf(f-actual)<=(s==n ? .5f/127 : .5f/255)+.00001f,@"Wrong rail shading");
                }
            }
        }
    }
    ReviewRequire(offsets==3,@"Rail shading ranges overlap");
    SCNNode *local=[SCNNode node];
    // The nearest part of the second box is 199 m from the first eye.
    // Bring it back from the other side, then cross the line a second time.
    for(int pass=0;pass<3;++pass) {
        simd_float2 eye={pass==1?220:-100,20};
        [stream mountAround:eye distance:100 parent:local palette:palette device:device];
        SCNGeometry *g=local.childNodes.firstObject.geometry;
        ReviewRequire(local.childNodes.count==1 && g.firstMaterial==palette[pass==1?LCRailGirder:LCRailConcrete],
                      @"The rail window must retire the opposite section");
        SCNGeometry *ref=nil;
        for(SCNNode *node in packed.childNodes)if(node.geometry.firstMaterial==g.firstMaterial)ref=node.geometry;
        for(NSString *semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,
                                     SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor]){
            SCNGeometrySource *v=[g geometrySourcesForSemantic:semantic].firstObject;
            SCNGeometrySource *r=[ref geometrySourcesForSemantic:semantic].firstObject;
            const uint8_t *actual=MeshAttributeBytes(g,v,NULL),*expected=MeshAttributeBytes(ref,r,NULL);
            ReviewRequire(actual && expected && v.vectorCount==r.vectorCount && v.dataStride==r.dataStride,
                          @"Reloaded rail section lost its vertex layout");
            for(NSUInteger i=0;i<v.vectorCount;i++)
                ReviewRequire(!memcmp(actual+v.dataOffset+i*v.dataStride,expected+r.dataOffset+i*r.dataStride,
                                      v.componentsPerVector*v.bytesPerComponent),@"Reloaded rail attributes changed");
        }
    }
    printf("PASS rail section mount, eviction, reload and packed attribute parity\n");
    // SceneKit prepares the native triangle query data with its renderer.
    // Test the same isolated top face in each section, away from its seam.
    NSDictionary *options=@{SCNHitTestBackFaceCullingKey:@NO,SCNHitTestBoundingBoxOnlyKey:@NO,
                            SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest)};
    [stream mountAround:(simd_float2){60,20} distance:100 parent:local palette:palette device:device];
    SCNRenderer *renderers[3];
    NSArray *roots=@[legacy,packed,local];
    for (int i=0;i<3;++i) {
        SCNRenderer *renderer=renderers[i]=[SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene=[SCNScene scene];
        [renderer.scene.rootNode addChildNode:roots[i]];
        ReviewRequire([renderer prepareObject:renderer.scene shouldAbortBlock:nil],@"Could not prepare rail test scene");
    }
    for (int i=0;i<2;++i) {
        SCNVector3 from=SCNVector3Make(20.3f+80*i,4.2f,20),to=SCNVector3Make(from.x,3.8f,20);
        SCNHitTestResult *reference=nil;
        for (int j=0;j<3;++j) {
            SCNHitTestResult *hit=[renderers[j].scene.rootNode hitTestWithSegmentFromPoint:from toPoint:to
                                                                               options:options].firstObject;
            ReviewRequire(hit!=nil,@"Missing rail hit");
            if(!reference) { reference=hit; continue; }
            ReviewRequire(reference.geometryIndex==hit.geometryIndex && reference.faceIndex==hit.faceIndex,
                          @"Rail triangle changed");
            ReviewRequire(simd_distance(SCNVector3ToFloat3(reference.worldCoordinates),
                                        SCNVector3ToFloat3(hit.worldCoordinates))<.00001f,@"Rail hit point changed");
            CGPoint a=[reference textureCoordinatesWithMappingChannel:0],b=[hit textureCoordinatesWithMappingChannel:0];
            ReviewRequire(fabs(a.x-b.x)<.00001 && fabs(a.y-b.y)<.00001,@"Rail hit UVs changed");
        }
    }
}

// Match by the whole interleaved position/UV stream. Dictionary enumeration
// order and the physical location of a section in a Metal buffer may differ.
static void CheckSurveyInstances(NSDictionary *survey,float gauge,NSData *coverage,SCNNode *full,
                                 NSArray<SCNMaterial *> *palette,id<MTLDevice> device) {
    NSMutableArray *paths=[NSMutableArray array];
    for(NSDictionary *track in survey[@"tracks"])
        [paths addObject:[[LCRailTrack alloc] initWithPoints:track[@"points"] halfGauge:gauge]];
    LCRailAssembly *assembly=[[LCRailAssembly alloc] initStreaming:YES];
    LCRailBuildSurvey(assembly,survey,paths,nil);
    NSData *covers=[assembly finish].covers;
    ReviewRequire(covers.length==coverage.length && covers.length,@"Wrong rail coverage count");
    const LCRailCover *a=covers.bytes,*b=coverage.bytes;
    for(NSUInteger i=0;i<covers.length/sizeof(*a);++i)
        ReviewRequire(simd_equal(a[i].center,b[i].center) && simd_equal(a[i].along,b[i].along) &&
                      simd_equal(a[i].half,b[i].half) && a[i].underside==b[i].underside,@"Rail coverage changed");
    NSMutableDictionary<NSData *,SCNGeometry *> *expected=[NSMutableDictionary dictionary];
    for(SCNNode *node in full.childNodes) {
        SCNGeometry *g=node.geometry;
        NSData *surface=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.data;
        ReviewRequire(surface.length && !expected[surface],@"Duplicate or empty rail section");
        expected[surface]=g;
    }
    SCNNode *root=[SCNNode node];
    [assembly mountAround:(simd_float2){0,0} distance:1e6f parent:root palette:palette device:device];
    NSUInteger vertices=0;
    for(SCNNode *node in root.childNodes) {
        SCNGeometry *g=node.geometry;
        NSData *surface=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.data;
        SCNGeometry *ref=expected[surface];
        ReviewRequire(ref && g.geometryElements.count==ref.geometryElements.count,@"Rail section geometry changed");
        [expected removeObjectForKey:surface];
        for(NSUInteger j=0;j<g.geometryElements.count;++j) {
            SCNGeometryElement *e=g.geometryElements[j],*original=ref.geometryElements[j];
            ReviewRequire(e.bytesPerIndex==original.bytesPerIndex && [e.data isEqual:original.data],
                          @"Rail section triangle order changed");
        }
        SCNGeometrySource *n=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
        SCNGeometrySource *r=[ref geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
        const uint8_t *actual=MeshAttributeBytes(g,n,NULL),*original=MeshAttributeBytes(ref,r,NULL);
        ReviewRequire(actual && original && n.vectorCount==r.vectorCount && n.dataStride==sizeof(MeshShadingVertex)
                      && r.dataStride==n.dataStride && !memcmp(actual+n.dataOffset,original+r.dataOffset,
                      n.vectorCount*n.dataStride),@"Rail curve normals or ambient visibility changed");
        vertices+=n.vectorCount;
    }
    ReviewRequire(!expected.count && vertices,@"Some rail sections were never replayed");
    printf("PASS full rail survey sections=%lu vertices=%lu covers=%lu including UV, indices, normals and AO\n",
           (unsigned long)root.childNodes.count,(unsigned long)vertices,(unsigned long)(covers.length/sizeof(*a)));
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==2&&MTLCreateSystemDefaultDevice(),@"Expected cooked map and native Metal");
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        LCCityMap *city=(LCCityMap *)world.city;
        NSDictionary *rail=city.elevatedRail;
        NSArray *stations=rail[@"stations"];
        simd_float2 spawn=world.player.position;
        // A genuine completed boundary without mission vehicles, to test
        // physical cold restoration independently of the player's train ride.
        NSArray *campaign=@[@{@"id":@"rail-approach",@"title":@"Station approach",@"steps":@[
            @{@"kind":@"arrive",@"objective":@"Reach the station",@"zone":@[@(spawn.x),@(spawn.y)],@"radius":@2}]}];
        NSData *pack=[NSJSONSerialization dataWithJSONObject:campaign options:0 error:nil];
        NSError *questError=nil;
        ReviewRequire([world installQuestPack:pack error:&questError],questError.localizedDescription?:@"Cannot load rail QA mission");
        [world tick:(HarborInput){0} dt:1.f/60 aspect:1.6f];
        ReviewRequire(world.missions.completedBoundary!=nil,@"QA walk needs a genuine completed mission boundary");
        ReviewRequire(stations.count==3,@"Missing actual rail stations");
        NSError *error=nil;
        LCRailCoach *coach=[[LCRailCoach alloc]initWithRoots:city.roots error:&error];
        ReviewRequire(coach!=nil,error.localizedDescription);
        NSArray *palette=ReviewPalette(city),*steelPalette=LCRailPalette(city.roots,palette);
        CheckRailMetal(MTLCreateSystemDefaultDevice());
        CheckPackedSteel(steelPalette,MTLCreateSystemDefaultDevice());
        LCElevatedRail *scene=[[LCElevatedRail alloc]initWithSurvey:rail roots:city.roots palette:palette art:coach device:MTLCreateSystemDefaultDevice()];
        SCNNode *steel=[scene.root childNodeWithName:@"Elevated steelwork" recursively:YES];
        ReviewRequire(steel!=nil,@"Cannot inspect actual generated portal, tracks and station geometry");
        @autoreleasepool {
            id<MTLDevice> device=MTLCreateSystemDefaultDevice();
            CheckSurveyInstances(rail,coach.halfGauge,scene.covers,steel,steelPalette,device);
            // Smena has straight tracks. Exercise tangent changes, mitred deck
            // seams and the end of a partial run on an independent bend.
            NSArray *points=@[@[@-78,@-24],@[@-13,@-24],@[@19,@-10],@[@40,@20],@[@45,@65]];
            NSDictionary *bend=@{@"tracks":@[@{@"points":points}],@"height":@6.7};
            LCRailTrack *path=[[LCRailTrack alloc] initWithPoints:points halfGauge:coach.halfGauge];
            LCRailAssembly *eager=[[LCRailAssembly alloc] initStreaming:NO];
            LCRailBuildSurvey(eager,bend,@[path],nil);
            LCRailSteelwork *model=[eager finish];
            CheckSurveyInstances(bend,coach.halfGauge,model.covers,[model nodeWithPalette:steelPalette device:device],
                                 steelPalette,device);
        }
        for(NSDictionary *station in stations){
        NSDictionary *a=station[@"sideAccess"];ReviewRequire(a!=nil,@"No stairs on this station");
        simd_float2 along=LCJSONRenderPoint(station[@"along"]);
        AccessFrame f={LCJSONRenderPoint(station[@"center"]),along,{along.y,-along.x}};
        if([a[@"direction"] integerValue]<0) f.along=-f.along;
        NSData *mesh=AccessTriangles(steel,f);
        ReviewRequire(mesh.length>0,@"No local actual steel triangles");
        float top=[rail[@"height"] floatValue]+1.02f,x=[a[@"stairCenter"] floatValue],width=[a[@"stairWidth"] floatValue],
              start=[a[@"upperStart"] floatValue],end=[a[@"upperEnd"] floatValue],finish=[a[@"landingEnd"] floatValue],
              entry=[a[@"entry"] floatValue],outer=([a[@"outerInner"] floatValue]+[a[@"outerEdge"] floatValue])/2;
        int n=[a[@"rises"] intValue];float rise=(top-AccessMezz)/n,tread=(end-start)/n;
        ReviewRequire(n==17&&fabsf(rise-.18f)<.001f&&tread>=.30f&&tread<=.42f,@"Wrong upper human-scale tread pitch");
        for(int sign=-1;sign<=1;sign+=2){
            float sx=sign*x;
            // Real connected outer landing across the portal, no low
            // under-track shortcut. The actual portal beam is included.
            for(float z=-2.6f;z<=2.6f;z+=.2f){
                ReviewRequire(AccessSurface(mesh,(simd_float2){sign*outer,z},AccessMezz),@"Broken lower outer landing");
                AccessHeadroom(mesh,sign*outer,AccessMezz,z);
            }
            float approach=(entry+start)/2;
            for(float lateral=x;lateral<=outer;lateral+=.15f){
                ReviewRequire(AccessSurface(mesh,(simd_float2){sign*lateral,approach},AccessMezz),@"Broken real turning landing");
                // Turn radius; sample the longitudinal body width too.
                for(int dz=-1;dz<=1;dz++)
                    AccessHeadroom(mesh,sign*lateral,AccessMezz,approach+.34f*dz);
            }
            // The old mezzanine's unsafe center crossing has been removed.
            ReviewRequire(!AccessSurface(mesh,(simd_float2){0,0},AccessMezz),@"Fake track-underpass still present");
            for(int i=0;i<n;i++){
                float t=(i+.5f)/n,z=start+(i+.5f)*tread,y=AccessMezz+(i+1)*rise;
                for(int sample=-1;sample<=1;sample++){
                    ReviewRequire(AccessSurface(mesh,(simd_float2){sx+.45f*sample,z},y),@"Missing actual horizontal tread");
                }
                AccessHeadroom(mesh,sx,y,z);
                float hand=AccessMezz+(top-AccessMezz)*t+1.04f+.10f*t;
                for(int edge=-1;edge<=1;edge+=2){
                    simd_float3 p={sx,hand,z},q={sx+edge*(width/2+.20f),hand,z};
                    float hit=AccessFirstHit(mesh,p,q);
                    ReviewRequire(isfinite(hit)&&fabsf((width/2+.20f)*hit-width/2)<.09f,@"Upper flight handrail discontinuity");
                }
            }
            float z=(end+finish)/2;
            for(float lateral=5.f;lateral<=x;lateral+=.12f){
                ReviewRequire(AccessSurface(mesh,(simd_float2){sign*lateral,z},top),@"Upper landing does not join real platform");
                for(int dz=-1;dz<=1;dz++)
                    AccessHeadroom(mesh,sign*lateral,top,z+.34f*dz);
            }
            for(int k=0;k<3;k++){
                float h=k==0?.23f:k==1?.55f:1.14f;
                ReviewRequire(!isfinite(AccessFirstHit(mesh,(simd_float3){sign*x,top+h,z},
                         (simd_float3){sign*5.f,top+h,z})),@"Canopy column or retained guard blocks platform opening");
            }
            // Adjacent original platform railing is still intact.
            ReviewRequire(isfinite(AccessFirstHit(mesh,(simd_float3){sign*7.0f,top+1.14f,end-.35f},
                       (simd_float3){sign*5.f,top+1.14f,end-.35f})),@"Platform guard was removed outside the intended opening");
            // Baseline gameplay: no fabricated walkable upper deck or
            // modified ground-car collision from this geometry-only pilot.
            simd_float2 upper=AccessWorld(f,(simd_float2){sx,z});
            ReviewRequire(![city deckSurfaceAt:upper elevation:top tolerance:.25f],@"Visual art unexpectedly changed gameplay decks");
        }
        simd_float2 road=AccessWorld(f,(simd_float2){0,0});
        ReviewRequire([city groundSurfaceAt:road]&&![city blocks:road radius:.38f altitude:-INFINITY travelHeight:@0],
                      @"Pilot changed original ground road collision");
        // Compare actual standalone station art and identical nameplate mesh
        // before/after. Other stations have no pilot recipe and keep old art.
        NSMutableDictionary *old=[station mutableCopy];[old removeObjectForKey:@"sideAccess"];
        LCRailSteelwork *before=[LCRailSteelwork new],*after=[LCRailSteelwork new];
        LCMeshBatch *oldSigns=[LCMeshBatch new],*newSigns=[LCMeshBatch new];
        LCRailStationBuild(old,[rail[@"height"] floatValue],before,oldSigns);
        LCRailStationBuild(station,[rail[@"height"] floatValue],after,newSigns);
        SCNNode *beforeNode=[before nodeWithPalette:steelPalette],*afterNode=[after nodeWithPalette:steelPalette];
        NSInteger b=CountTriangles(beforeNode),c=CountTriangles(afterNode);
        NSData *pilot=AccessTriangles(afterNode,f);
        // Actual station-only new geometry never hangs below a 4.30m
        // road envelope. Existing portals/tracks retain their old geometry.
        for(float xroad=-7.8f;xroad<=7.8f;xroad+=.6f)for(float zr=-3.1f;zr<=finish;zr+=.4f)
            ReviewRequire(!isfinite(AccessFirstHit(pilot,(simd_float3){xroad,0,zr},
                                                        (simd_float3){xroad,4.30f,zr})),@"New station geometry obstructs the road");
        ReviewRequire([oldSigns.mesh.vertices isEqualToData:newSigns.mesh.vertices]&&c>b&&c-b<=2000,
                      @"Station changed accurate sign art or excessive triangle cost");
        WalkStation(world,city,station,rail,f,pack);
        printf("PASS: %s: four player round trips, deck Y %.2f, track-edge stop; 34 upper treads, %.3fm riser, %.3fm tread, 2.10m sampled headroom; %ld to %ld triangles.\n",
               [station[@"name"] UTF8String],top,rise,tread,(long)b,(long)c);
        }
    }
    return 0;
}
