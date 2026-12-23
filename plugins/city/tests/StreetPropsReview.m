#import "Review.h"

static void CheckBake(SCNGeometry *mesh, NSMutableDictionary *finishes) {
    NSCAssert(mesh.materials.count == mesh.geometryElementCount,@"Missing materials");
    NSCAssert([NSSet setWithArray:[mesh.materials valueForKey:@"name"]].count == mesh.geometryElementCount,@"Repeated material");
    SCNGeometrySource *uv = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
    NSArray *colors = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticColor];
    SCNGeometrySource *ao = colors.firstObject;
    NSCAssert(colors.count==1 && ao.vectorCount==uv.vectorCount,@"Missing ambient occlusion");
    NSCAssert(ao.componentsPerVector==4 && ao.bytesPerComponent==4 && ao.floatComponents,@"Invalid color format");
    float low = 1, high = 0;
    for (NSInteger i=0; i<ao.vectorCount; i++) {
        simd_float4 value;
        memcpy(&value,(const uint8_t *)ao.data.bytes+ao.dataOffset+i*ao.dataStride,sizeof(value));
        NSCAssert(value.x==value.y && value.y==value.z && value.w==1 && value.x>=0 && value.x<=1,@"Invalid occlusion");
        low = fminf(low,value.x);
        high = fmaxf(high,value.x);
    }
    NSCAssert(low<high,@"Missing vertex occlusion");
    NSSet *small = [NSSet setWithArray:@[@"black",@"brass",@"cream",@"lampLens",@"glass",@"post"]];
    for (NSInteger i=0; i<mesh.geometryElementCount; i++) {
        SCNMaterial *m = mesh.materials[i];
        NSString *name = m.name;
        NSCAssert(!finishes[name] || finishes[name]==m,@"Unshared material %@",name);
        finishes[name] = m;
        BOOL tiled = ![name isEqualToString:@"books"] && ![name isEqualToString:@"signs"];
        size_t edge = !tiled || [name hasPrefix:@"port-"] || [@[@"fabric",@"beachCanvas",@"pierDeck"] containsObject:name] ? 256 : ([small containsObject:name] ? 64 : 128);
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

static simd_float3 VectorAt(SCNGeometrySource *source,uint16_t index) {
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
            simd_float3 a = VectorAt(points,idx[3*j]), b = VectorAt(points,idx[3*j+1]), c = VectorAt(points,idx[3*j+2]);
            if (VectorAt(normals,idx[3*j]).y<.9f || fmaxf(a.y,fmaxf(b.y,c.y))>.05f) continue;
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

static void CheckPort(LCCityMap *city) {
    NSMutableDictionary *finishes=[NSMutableDictionary dictionary];
    for (NSInteger i=0;i<9;++i) {
        NSString *name=i==8 ? @"gantry" : [NSString stringWithFormat:@"container%ld",(long)i];
        SCNGeometry *near=LCStreetProp(city.roots,name),*far=near.levelsOfDetail.firstObject.geometry;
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

static void CheckWaterfront(LCCityMap *city,NSMutableDictionary *shared) {
    NSArray *names = @[@"parasol",@"lounger",@"loungerRaised",@"picnicTable",@"lifeRing",@"pierLight",
                       @"crate",@"pierBench",@"pierBin",@"launchPier",@"linerPier"];
    NSMutableDictionary *models = [NSMutableDictionary dictionary];
    for (NSUInteger i=0;i<names.count;++i) {
        NSString *name = names[i];
        SCNGeometry *near = LCStreetProp(city.roots,name),*far = near.levelsOfDetail.firstObject.geometry;
        NSMutableDictionary *materials = i==0 || i>=9 ? [NSMutableDictionary dictionary] : shared;
        CheckBake(near,materials);
        CheckBake(far,materials);
        NSCAssert(ReviewTriangles(far)<ReviewTriangles(near),@"Waterfront LOD budget");
        models[@(LCFixtureParasol+i)] = near;
    }
    NSUInteger props = 0,piers = 0;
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
        props++;
    }
    printf("Waterfront: %lu placed props, %lu walkable piers; %lu native models checked.\n",
           (unsigned long)props,(unsigned long)piers,(unsigned long)models.count);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HWorld *world = ReviewWorld(argc>2 ? [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES] : nil);
        HRenderer *view = ReviewRenderer(world,NULL);
        [view updateWorld:world dt:0 viewport:CGSizeZero];
        LCCityMap *city = (LCCityMap *)world.city;
        NSUInteger count = 0;
        for (SCNNode *cell in ReviewNodes(view.scene.rootNode,@"CityMap:fixtures")) for (SCNNode *node in cell.childNodes) {
            if (node.geometry.levelsOfDetail.firstObject.worldSpaceDistance!=22) continue;
            NSCAssert(ReviewPlacement(city,node,NO),@"Misplaced fixture");
            count++;
        }
        NSCAssert(count,@"No street props");
        NSMutableDictionary *finishes = [NSMutableDictionary dictionary];
        for (NSString *name in @[@"bench",@"bin",@"hydrant",@"meter",@"news",@"stop",@"phone",@"lamp",@"lampEnclosed",
                                 @"lampFlat",@"lampCobra",@"lampBox",@"lampColonial",@"lampAcorn",@"lampVertical",@"lampModern",@"lampFlood"]) {
            SCNGeometry *near = LCStreetProp(city.roots,name), *far = near.levelsOfDetail.firstObject.geometry;
            CheckBake(near,finishes);
            if (far) {
                CheckBake(far,finishes);
                NSCAssert(ReviewTriangles(far)<ReviewTriangles(near),@"LOD triangle budget");
            }
        }
            CheckWaterfront(city,finishes);
        CheckPort(city);
        puts("PASS: surveyed fixture transforms, shared materials, AO and both levels of detail.");
    }
}
