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
        size_t edge = !tiled || [name isEqualToString:@"fabric"] ? 256 : ([small containsObject:name] ? 64 : 128);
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

int main(void) {
    @autoreleasepool {
        HWorld *world = ReviewWorld(nil);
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
        puts("PASS: surveyed fixture transforms, shared materials, AO and both levels of detail.");
    }
}
