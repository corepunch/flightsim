#import "Review.h"
#import "../../mesh/MeshPickableAttributes.h"

@interface DemandFinishMap : NSDictionary<NSNumber *,SCNMaterial *>
@property(nonatomic,readonly) NSSet<NSNumber *> *requested;
@property(nonatomic,readonly) NSUInteger resolutions;
@end
@implementation DemandFinishMap {
    NSMutableSet<NSNumber *> *_resolved;
    NSMutableDictionary<NSNumber *,SCNMaterial *> *_materials;
    NSUInteger _lookups;
}
- (instancetype)init {
    if((self=[super init])){_resolved=[NSMutableSet set];_materials=[NSMutableDictionary dictionary];}
    return self;
}
- (NSUInteger)count { return 19; }
- (NSEnumerator *)keyEnumerator { return [[NSSet setWithArray:@[@0,@1,@2,@3,@4,@5,@6,@7,@8,@9,@10,@11,@12,@13,@14,@15,@16,@17,@18]] objectEnumerator]; }
- (SCNMaterial *)objectForKey:(NSNumber *)key {
    if(key.integerValue<0||key.integerValue>=19)return nil;
    _lookups++;
    [_resolved addObject:key];
    SCNMaterial *material=_materials[key];
    if(!material){material=LCCityMaterial((uint32_t)(0x405060+key.integerValue*0x010101),NO);_materials[key]=material;}
    return material;
}
- (NSSet<NSNumber *> *)requested { return _resolved.copy; }
- (NSUInteger)resolutions { return _lookups; }
@end

static uint32_t ReviewWord(const uint8_t *bytes,NSUInteger length,NSUInteger *cursor) {
    NSCAssert(*cursor<=length&&length-*cursor>=4,@"Truncated prop fixture");
    uint32_t word;memcpy(&word,bytes+*cursor,4);*cursor+=4;return word;
}

static void CheckPropMaterialDemand(LCCityMap *city,id<MTLDevice> device) {
    NSURL *url=nil;
    for(NSURL *root in city.roots){NSURL *candidate=[root URLByAppendingPathComponent:@"street-props/bench.hprop"];
        if([NSFileManager.defaultManager fileExistsAtPath:candidate.path]){url=candidate;break;}}
    NSCAssert(url,@"Missing bench HPR regression fixture");
    NSData *data=[NSData dataWithContentsOfURL:url];const uint8_t *bytes=data.bytes;NSUInteger cursor=4;
    NSCAssert(data.length>=4&&!memcmp(bytes,"HPR5",4),@"Invalid bench HPR fixture");
    NSMutableSet<NSNumber *> *used=[NSMutableSet set];NSUInteger groupCount=0;
    while(cursor<data.length){
        NSUInteger vertices=ReviewWord(bytes,data.length,&cursor),groups=ReviewWord(bytes,data.length,&cursor),indices=0;
        groupCount+=groups;
        for(NSUInteger i=0;i<groups;i++){NSNumber *slot=@(ReviewWord(bytes,data.length,&cursor));NSUInteger count=ReviewWord(bytes,data.length,&cursor);[used addObject:slot];indices+=count;}
        NSCAssert(vertices<=(data.length-cursor)/32,@"Truncated bench vertices");cursor+=vertices*32;
        NSCAssert(indices<=(data.length-cursor)/2,@"Truncated bench indices");cursor+=indices*2;
        NSCAssert(vertices<=data.length-cursor,@"Truncated bench visibility");cursor+=vertices;
        cursor=(cursor+3)&~(NSUInteger)3;
    }
    DemandFinishMap *finishes=[DemandFinishMap new];
    NSArray<SCNGeometry *> *models=LCPropModelsOnDevice(city.roots,@"street-props/bench",finishes,device);
    NSCAssert(models.count&&[finishes.requested isEqualToSet:used]&&finishes.resolutions==groupCount,
              @"HPR must resolve exactly its referenced finish slots");
}

static void CheckBake(SCNGeometry *mesh, NSMutableDictionary *finishes) {
    NSCAssert(mesh.materials.count == mesh.geometryElementCount,@"Missing materials");
    NSCAssert([NSSet setWithArray:[mesh.materials valueForKey:@"name"]].count == mesh.geometryElementCount,@"Repeated material");
    SCNGeometrySource *uv = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
    NSArray *colors = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticColor];
    SCNGeometrySource *ao = colors.firstObject;
    NSCAssert(colors.count==1 && ao.vectorCount==uv.vectorCount,@"Missing ambient occlusion");
    SCNGeometrySource *normal=[mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
    id<MTLBuffer> storage=MeshAttributeBuffer(mesh,ao);
    NSCAssert(storage && storage==MeshAttributeBuffer(mesh,normal) && ao.dataStride==sizeof(MeshShadingVertex) &&
              normal.dataStride==sizeof(MeshShadingVertex) && ao.dataOffset==normal.dataOffset+offsetof(MeshShadingVertex,ambientVisibility),
              @"A real Metal presentation must share its declared normal/visibility bytes");
    NSUInteger length=0;const uint8_t *base=MeshAttributeBytes(mesh,ao,&length);
    NSCAssert(base && ao.vectorCount>0 && ao.dataOffset+(ao.vectorCount-1)*ao.dataStride<length,@"Missing native AO bytes");
    float low=1,high=0;
    for(NSInteger i=0;i<ao.vectorCount;i++){
        float v=base[ao.dataOffset+i*ao.dataStride]/255.f;
        low=fminf(low,v);high=fmaxf(high,v);
    }
    NSCAssert(low<high,@"Missing vertex occlusion");
    NSSet *small = [NSSet setWithArray:@[@"black",@"brass",@"cream",@"lampLens",@"glass",@"post",@"enamelSlats",@"walnutSlats"]];
    for (NSInteger i=0; i<mesh.geometryElementCount; i++) {
        SCNMaterial *m = mesh.materials[i];
        NSString *name = m.name;
        NSCAssert(!finishes[name] || finishes[name]==m,@"Unshared material %@",name);
        finishes[name] = m;
        BOOL tiled = ![name isEqualToString:@"books"] && ![name isEqualToString:@"signs"];
        size_t edge = !tiled || [name hasPrefix:@"port-"] || [name hasPrefix:@"waste-"] || [name hasPrefix:@"industrial-"] || [@[@"fabric",@"beachCanvas",@"pierDeck"] containsObject:name] ? 256 : ([small containsObject:name] ? 64 : 128);
        // Public-space materials reuse the architecture photo cache at
        // its normal 256px thumbnail resolution (including the 512px
        // source metal tile), not a newly created legacy 128px texture.
        if ([name hasPrefix:@"public-"]) {
            NSSet *public=[NSSet setWithArray:@[@"public-weathered-wood",@"public-painted-wood",
                @"public-space-canopy",@"public-mineral-foot",@"public-iron",@"public-steel",
                @"public-dark-matte",@"public-green",@"public-ochre",@"public-red",@"public-blue",
                @"public-coating",@"public-pale-painted-sheet"]];
            NSCAssert([public containsObject:name],@"Unregistered public photo %@",name);
            edge=256;
        }
        CGImageRef image = (__bridge CGImageRef)m.diffuse.contents;
        NSCAssert(CGImageGetWidth(image)==edge && CGImageGetHeight(image)==edge,@"Invalid texture %@",name);
        NSCAssert((m.diffuse.wrapS==SCNWrapModeRepeat)==tiled && (m.diffuse.wrapT==SCNWrapModeRepeat)==tiled,@"Wrap mode");
        SCNGeometryElement *element = [mesh geometryElementAtIndex:i];
        const uint16_t *indices = element.data.bytes;
        for (NSInteger j=0; j<3*element.primitiveCount; j++) {
            NSCAssert(indices[j]<uv.vectorCount,@"Invalid index");
            float tex[2];
            memcpy(tex,(const uint8_t *)uv.data.bytes+uv.dataOffset+indices[j]*uv.dataStride,sizeof(tex));
            for (int k=0; k<2; k++) NSCAssert(isfinite(tex[k]) && (tiled || (tex[k]>=3.f/256 && tex[k]<=253.f/256)),@"Invalid UV");
        }
    }
}

static simd_float3 LocalToWorld(LCFixture *fixture,simd_float3 p) {
    float c = cosf(fixture.yaw),s = sinf(fixture.yaw);
    return fixture.position+fixture.scale*(simd_float3){p.x*c+p.z*s,p.y,p.z*c-p.x*s};
}

static simd_float3 VectorAt(SCNGeometry *mesh,SCNGeometrySource *source,uint16_t index) {
    if(MeshAttributeBuffer(mesh,source)){
        NSCAssert([source.semantic isEqual:SCNGeometrySourceSemanticNormal],@"Unexpected packed vector");
        NSUInteger n=0;const uint8_t *bytes=MeshAttributeBytes(mesh,source,&n);
        NSUInteger offset=source.dataOffset+index*source.dataStride;
        NSCAssert(bytes&&offset+3<=n,@"Missing normal");
        const int8_t *q=(const int8_t *)(bytes+offset);
        return (simd_float3){q[0]/127.f,q[1]/127.f,q[2]/127.f};
    }
    float v[3];
    memcpy(v,(const uint8_t *)source.data.bytes+source.dataOffset+index*source.dataStride,sizeof(v));
    return (simd_float3){v[0],v[1],v[2]};
}

// A walkable pier must reproduce the real near mesh's deck, have a clear
// centerline from land to water and retain physical post/cap collisions.
static void CheckPier(LCCityMap *city,LCFixture *f,SCNGeometry *mesh) {
    SCNGeometrySource *points = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    SCNGeometrySource *normals = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
    NSInteger tops = 0;
    for (NSInteger i=0;i<mesh.geometryElementCount;++i) {
        SCNGeometryElement *element = [mesh geometryElementAtIndex:i];
        const uint16_t *idx = element.data.bytes;
        for (NSInteger j=0;j<element.primitiveCount;++j) {
            simd_float3 a = VectorAt(mesh,points,idx[3*j]), b = VectorAt(mesh,points,idx[3*j+1]), c = VectorAt(mesh,points,idx[3*j+2]);
            if (VectorAt(mesh,normals,idx[3*j]).y<.9f || fmaxf(a.y,fmaxf(b.y,c.y))>.05f) continue;
            simd_float3 center = LocalToWorld(f,(a+b+c)/3);
            NSNumber *deck = [city deck:center.xz];
            NSCAssert(deck && fabsf(deck.floatValue-center.y)<.001f,@"Pier top is not the collision surface");
            ++tops;
        }
    }
    BOOL liner = f.kind==LCFixtureLinerPier;
    NSCAssert(tops == (liner ? 12 : 6),@"Unexpected count of deck triangles");
    float l = liner ? 14.5f : 11;
    simd_float3 shore = LocalToWorld(f,(simd_float3){0,0,-l-.2f}), sea = LocalToWorld(f,(simd_float3){0,0,l+.2f});
    float reference = [city bed:shore.xz];
    NSCAssert(reference>=0 && [city bed:sea.xz]<0,@"Dock does not span the shoreline");
    for (float z=-l+.1f;z<l;z+=.4f) {
        simd_float3 p = LocalToWorld(f,(simd_float3){0,0,z});
        float level = [city surface:p.xz from:@(reference)];
        NSCAssert(level>=0 && fabsf(level-p.y)<.051f &&
                  ![city blocks:p.xz radius:.35f altitude:-INFINITY travelHeight:@(level)],@"Dock cannot be walked");
        reference = level;
    }
    simd_float3 post = LocalToWorld(f,(simd_float3){liner?1.83f:1.43f,.2f,liner?14:10.5f});
    NSCAssert([city blocks:post.xz radius:.1f altitude:post.y travelHeight:nil],@"Missing dock pile collider");
}

static void CheckPort(LCStreetPropCatalog *props,LCCityMap *city) {
    NSMutableDictionary *finishes=[NSMutableDictionary dictionary];
    for (NSInteger i=0;i<9;++i) {
        NSString *name=i==8 ? @"gantry" : [NSString stringWithFormat:@"container%ld",(long)i];
        SCNGeometry *near=[props geometryNamed:name],*far=near.levelsOfDetail.firstObject.geometry;
        CheckBake(near,finishes); CheckBake(far,finishes);
        NSCAssert(ReviewTriangles(far)<ReviewTriangles(near),@"Port LOD budget");
        SCNVector3 low,high;
        NSCAssert([near getBoundingBoxMin:&low max:&high],@"Missing port geometry bounds");
        NSCAssert(fabs(high.y-(i==8 ? 10.45f : 2.59f))<.001f && fabs(low.y)<.001f,@"Port height differs from collision");
        float w=i==8 ? 6.5f : 1.22f, d=i==8 ? 3.5f : i<4 ? 3.03f : 6.095f;
        NSCAssert(fabs(low.x+w)<.001f && fabs(high.x-w)<.001f &&
                  fabs(low.z+d)<.001f && fabs(high.z-d)<.001f,@"Port footprint differs from collision");
    }
    NSUInteger cargo=0,stacks=0,gantries=0;
    for (LCFixture *f in city.fixtures) {
        if (f.kind==LCFixtureContainer) {
            float ground=[city bed:f.position.xz];
            if (f.position.y-ground>.1f) {
                BOOL support=NO;
                for (LCFixture *base in [city fixturesForKey:LCSurveyGridKey(city.grid,[city cell:f.position.xz].x,[city cell:f.position.xz].y)])
                    support |= base.kind==LCFixtureContainer && simd_distance(base.position.xz,f.position.xz)<.001f &&
                        fabsf(f.position.y-base.position.y-2.59f)<.001f &&
                        (base.containerVariant>=4)==(f.containerVariant>=4) && fabsf(HShortAngle(base.yaw-f.yaw))<.001f;
                NSCAssert(support,@"Floating container without an aligned lower tier");
                stacks++;
            } else NSCAssert(ground>=0 && fabsf(f.position.y-ground)<.08f,@"Container not on dry ground");
            NSCAssert([city blocks:f.position.xz radius:.1f altitude:f.position.y+.4f travelHeight:nil],@"Missing cargo collision");
            cargo++;
        } else if (f.kind==LCFixtureGantry) {
            float base=[city bed:f.position.xz];
            NSCAssert(base>=0 && fabsf(base-f.position.y)<.08f,@"Gantry ground contact");
            NSCAssert(![city blocks:f.position.xz radius:.6f altitude:-INFINITY travelHeight:@(base)],@"Blocked gantry truck aisle");
            for (float x=-6;x<=6;x+=12) for (float z=-2.95f;z<=3;z+=5.9f) {
                simd_float3 p=LocalToWorld(f,(simd_float3){x,.5f,z});
                NSCAssert([city blocks:p.xz radius:.1f altitude:p.y travelHeight:nil],@"Missing gantry leg collision");
            }
            simd_float3 beam=LocalToWorld(f,(simd_float3){0,9.95f,-2.95f});
            NSCAssert([city blocks:beam.xz radius:.15f altitude:beam.y travelHeight:nil],@"Missing overhead crane collision");
            gantries++;
        }
    }
    printf("Port: %lu containers (%lu upper tiers), %lu gantries; 9 materials/LOD variants checked.\n",
           (unsigned long)cargo,(unsigned long)stacks,(unsigned long)gantries);
}

static void CheckWaterfront(LCStreetPropCatalog *props,LCCityMap *city,NSMutableDictionary *shared) {
    NSArray *names = @[@"parasol",@"lounger",@"loungerRaised",@"picnicTable",@"lifeRing",@"pierLight",
                       @"crate",@"pierBench",@"pierBin",@"launchPier",@"linerPier"];
    NSMutableDictionary *models = [NSMutableDictionary dictionary];
    for (NSUInteger i=0;i<names.count;++i) {
        NSString *name = names[i];
        SCNGeometry *near = [props geometryNamed:name],*far = near.levelsOfDetail.firstObject.geometry;
        NSMutableDictionary *materials = i==0 || i>=9 ? [NSMutableDictionary dictionary] : shared;
        CheckBake(near,materials);
        CheckBake(far,materials);
        NSCAssert(ReviewTriangles(far)<ReviewTriangles(near),@"Waterfront LOD budget");
        models[@(LCFixtureParasol+i)] = near;
    }
    NSUInteger placedProps = 0,piers = 0;
    for (LCFixture *fixture in city.fixtures) {
        if (fixture.kind<LCFixtureParasol || fixture.kind>LCFixtureLinerPier) continue;
        if (fixture.kind==LCFixtureLaunchPier || fixture.kind==LCFixtureLinerPier) {
            CheckPier(city,fixture,models[@(fixture.kind)]);
            piers++;
            continue;
        }
        float ground = [city surface:fixture.position.xz from:@(fixture.position.y)];
        NSCAssert(ground>=0 && fabsf(ground-fixture.position.y)<.08f,@"Floating or submerged waterfront fixture");
        NSCAssert([city blocks:fixture.position.xz radius:.05f altitude:-INFINITY travelHeight:@(ground)],@"Waterfront collision missing");
        placedProps++;
    }
    printf("Waterfront: %lu placed props, %lu walkable piers; %lu native models checked.\n",
           (unsigned long)placedProps,(unsigned long)piers,(unsigned long)models.count);
}

static float DecorationDistance(LCFixture *f,NSDictionary *row,simd_float2 point) {
    simd_float2 d=point-LCXZ(f.position);
    float c=cosf(f.yaw),s=sinf(f.yaw);
    simd_float2 local={c*d.x-s*d.y,s*d.x+c*d.y};
    simd_float2 half={ [row[@"half"][0] floatValue], [row[@"half"][1] floatValue] };
    return simd_length(simd_max((simd_float2){0},simd_abs(local)-f.scale*half));
}

static void CheckDecorations(LCStreetPropCatalog *props,LCCityMap *city,NSMutableDictionary *shared) {
    NSDictionary *manifest=nil;
    for (NSURL *root in city.roots) {
        NSData *bytes=[NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:@"street-props/decorations.json"]];
        if (bytes) { manifest=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL]; break; }
    }
    NSCAssert([manifest[@"version"] isEqual:@1] && [manifest[@"models"] count], @"Missing decoration catalog");
    NSMutableDictionary *models=[NSMutableDictionary dictionary];
    for (NSDictionary *row in manifest[@"models"]) {
        NSString *name=row[@"name"];
        SCNGeometry *near=[props geometryNamed:name],*far=near.levelsOfDetail.firstObject.geometry;
        NSCAssert(near && far && ReviewTriangles(near)>ReviewTriangles(far),@"Decoration %@ lacks a cheaper LOD",name);
        CheckBake(near,shared);CheckBake(far,shared);
        float x=[row[@"half"][0] floatValue], z=[row[@"half"][1] floatValue], h=[row[@"height"] floatValue];
        for (SCNGeometry *mesh in @[near,far]) {
            SCNVector3 lo,hi;
            NSCAssert([mesh getBoundingBoxMin:&lo max:&hi],@"No bounds %@",name);
            NSCAssert(fabs(fmax(fabs(lo.x),fabs(hi.x))-x)<=.06 &&
                      fabs(fmax(fabs(lo.z),fabs(hi.z))-z)<=.06 &&
                      fabs(hi.y-h)<=.06 && fabs(lo.y)<=.035,
                      @"Decoration %@ bounds differ from catalog (%g,%g,%g)",name,
                      fmax(fabs(lo.x),fabs(hi.x)),fmax(fabs(lo.z),fabs(hi.z)),hi.y);
        }
        models[name]=row;
    }
    NSMutableArray<LCFixture *> *placed=[NSMutableArray array];
    NSMutableSet *used=[NSMutableSet set];
    NSUInteger solids=0;
    for (LCFixture *f in city.fixtures) {
        if (f.kind!=LCFixtureDecoration) continue;
        NSDictionary *row=models[f.decorationName];
        NSCAssert(row,@"Unregistered decoration %@",f.decorationName);
        [placed addObject:f];[used addObject:f.decorationName];
        float x=[row[@"half"][0] floatValue],z=[row[@"half"][1] floatValue],h=[row[@"height"] floatValue];
        NSArray *boxes=row[@"solids"] ?: @[@[@(-x),@0,@(-z),@(x),@(h),@(z)]];
        float ground=[city surface:f.position.xz from:@(f.position.y)];
        NSCAssert(ground>=0 && fabsf(ground-f.position.y)<.12f,@"Floating prop %@",f.decorationName);
        for (NSArray *box in boxes) {
            simd_float3 midpoint;
            for (int i=0;i<3;++i) midpoint[i]=([box[i] floatValue]+[box[i+3] floatValue])*.5f;
            simd_float3 at=LocalToWorld(f,midpoint);
            NSCAssert([city blocks:at.xz radius:.025f altitude:at.y travelHeight:nil],@"Missing rotated collision %@",f.decorationName);
            ++solids;
        }
        if ([f.decorationName isEqual:@"clothesline"]) {
            simd_float3 open=LocalToWorld(f,(simd_float3){0,.3,0});
            NSCAssert(![city blocks:open.xz radius:.04 altitude:open.y travelHeight:nil],@"Clothesline is wrongly a full ground barrier");
        }
    }
    // The full old map still opens without kind-26 records. On a decorated
    // map every registered model must actually appear at least once.
    if (!placed.count) { printf("Decoration kit: %lu validated models (legacy map has no decoration records).\n",(unsigned long)models.count); return; }
    NSCAssert(used.count==models.count,@"Unplaced decoration models: %@",[[NSSet setWithArray:models.allKeys] objectsPassingTest:^BOOL(NSString *name,BOOL *stop){return ![used containsObject:name];}]);
    NSUInteger entries=0,garages=0;
    for (NSInteger key=0;key<LCSurveyGridCount(city.grid);++key) @autoreleasepool {
        for (LCRegionalBuilding *plan in [city.architecture plansForKey:key error:NULL]) {
            for (LCBuildingWall *wall in plan.walls) if (wall.mainFront) for (LCBuildingOpening *opening in wall.front.openings) {
                if (opening.layout<13 || opening.layout==LCBuildingOpeningShutter || opening.layout==LCBuildingOpeningOpenPassage || opening.layout==LCBuildingOpeningService) continue;
                simd_float2 door=wall.start+wall.along*((opening.left+opening.right)*.5f);
                for (LCFixture *f in placed) if (simd_distance(door,f.position.xz)<6)
                    NSCAssert(DecorationDistance(f,models[f.decorationName],door)>=1.0f,@"Blocked public door by %@",f.decorationName);
                ++entries;
            }
        }
    }
    for (LCGarage *gate in city.garages) {
        for (LCFixture *f in placed) if (simd_distance(f.position.xz,gate.center)<16) {
            for (int d=0;d<=10;++d) {
                simd_float2 p=gate.center-gate.inward*(float)d;
                NSCAssert(DecorationDistance(f,models[f.decorationName],p)>1.05f,@"Blocked garage approach by %@",f.decorationName);
            }
        }
        ++garages;
    }
    printf("Decoration kit: %lu models, %lu placed props, %lu rotated solids; %lu doors and %lu garage approaches clear.\n",
           (unsigned long)models.count,(unsigned long)placed.count,(unsigned long)solids,(unsigned long)entries,(unsigned long)garages);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HWorld *world = ReviewWorld(argc>2 ? [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES] : nil);
        WorldScene *worldScene=nil;HRenderer *view = ReviewRenderer(world,&worldScene);
        NSCAssert(worldScene.device,@"Native test requires the presentation device");
        [view updateWorld:world dt:0 viewport:CGSizeZero];
        LCCityMap *city = (LCCityMap *)world.city;
        NSUInteger count = 0;
        for (SCNNode *cell in ReviewNodes(view.scene.rootNode,@"CityMap:fixtures")) for (SCNNode *node in cell.childNodes) {
            if (node.geometry.levelsOfDetail.firstObject.worldSpaceDistance!=22) continue;
            NSCAssert(MeshAttributeBuffer(node.geometry,[node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject),@"Mounted fixture bypassed the presentation device");
            NSCAssert(ReviewPlacement(city,node,NO),@"Misplaced fixture");
            count++;
        }
        NSCAssert(count,@"No street props");
        LCStreetPropCatalog *props=[[LCStreetPropCatalog alloc] initWithRoots:city.roots device:worldScene.device];
        __weak SCNGeometry *retired;
        @autoreleasepool {
            SCNGeometry *bench=[props geometryNamed:@"bench"];
            retired=bench;
            ReviewRequire(bench && [props geometryNamed:@"bench"]==bench,@"Live HPR model was reloaded");
        }
        [SCNTransaction flush];
        ReviewRequire(!retired,@"Catalog pinned geometry after the final owner retired");
        CheckPropMaterialDemand(city,worldScene.device);
        NSMutableDictionary *finishes = [NSMutableDictionary dictionary];
        for (NSString *name in @[@"bench",@"bin",@"hydrant",@"meter",@"news",@"stop",@"phone",@"lamp",@"lampEnclosed",
                                 @"lampFlat",@"lampCobra",@"lampBox",@"lampColonial",@"lampAcorn",@"lampVertical",@"lampModern",@"lampFlood"]) {
            SCNGeometry *near = [props geometryNamed:name], *far = near.levelsOfDetail.firstObject.geometry;
            CheckBake(near,finishes);
            if (far) {
                CheckBake(far,finishes);
                NSCAssert(ReviewTriangles(far)<ReviewTriangles(near),@"LOD triangle budget");
            }
        }
            CheckWaterfront(props,city,finishes);
        CheckPort(props,city);
        CheckDecorations(props,city,finishes);
        puts("PASS: surveyed fixture transforms, shared materials, AO and both levels of detail.");
    }
}
