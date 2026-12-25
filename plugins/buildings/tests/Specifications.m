#import "LCBuilding.h"
#import "../scene-kit/LCScene.h"
#import "../../mesh/Mesh.h"
#include <assert.h>
#import <ImageIO/ImageIO.h>

// Some standalone preview geometry still uses its legacy uint32 builder;
// the shared City/Buildings SceneKit adapter uses lossless uint16 whenever
// its complete source fits. Inspect exact triangle addresses with the same
// neutral reader for either path. CompactMeshReview separately asserts the
// precise chosen width for every native City group and the uint32 boundary.
static uint32_t TriangleIndex(SCNGeometryElement *element, NSUInteger index, NSUInteger vertexCount) {
    assert(element.primitiveType==SCNGeometryPrimitiveTypeTriangles);
    assert(element.bytesPerIndex==2 || element.bytesPerIndex==4);
    assert(element.bytesPerIndex!=2 || vertexCount<=(NSUInteger)UINT16_MAX+1);
    assert(element.data.length==(NSUInteger)element.primitiveCount*3*(NSUInteger)element.bytesPerIndex);
    uint32_t value=UINT32_MAX;
    assert(MeshReadIndex(element,index,&value) && value<vertexCount);
    return value;
}

/// Inspect the actual triangles, including any printed door remaining in the photo.
static BOOL Covers(SCNGeometry *mesh, SCNMaterial *material, float x, float y) {
    SCNGeometrySource *positions = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    for (NSInteger i=0; i<mesh.geometryElementCount; i++) {
        if (material && mesh.materials[i] != material) continue;
        SCNGeometryElement *face = [mesh geometryElementAtIndex:i];
        assert(face.primitiveType == SCNGeometryPrimitiveTypeTriangles);
        for (NSInteger j=0; j<face.primitiveCount; ++j) {
            float l = INFINITY, r = -INFINITY, b = INFINITY, t = -INFINITY;
            for (int k=0; k<3; k++) {
                const float *p = positions.data.bytes + positions.dataOffset + positions.dataStride * TriangleIndex(face,3*j+k,positions.vectorCount);
                l = fminf(l,p[0]); r = fmaxf(r,p[0]);
                b = fminf(b,p[1]); t = fmaxf(t,p[1]);
            }
            // All tested panels are rectangular in the XY projection.
            if (l<x && x<r && b<y && y<t) return YES;
        }
    }
    return NO;
}

// Photos consumed by scene materials are pixel rasters, not point-sized UI
// images whose backing representation can scale with the display.
static CGImageRef RequirePhotoRaster(SCNMaterial *material) {
    id contents=material.diffuse.contents;
    assert(contents && ![contents isKindOfClass:NSImage.class] &&
           CFGetTypeID((__bridge CFTypeRef)contents)==CGImageGetTypeID());
    CGImageRef image=(__bridge CGImageRef)contents;
    assert(CGImageGetWidth(image)>0 && CGImageGetHeight(image)>0);
    assert(material.diffuse.mipFilter==SCNFilterModeLinear);
    assert(material.diffuse.minificationFilter==SCNFilterModeLinear);
    assert(material.diffuse.magnificationFilter==SCNFilterModeLinear);
    assert([material.lightingModelName isEqual:SCNLightingModelLambert] && material.locksAmbientWithDiffuse);
    assert([material.multiply.contents isEqual:[LCColor colorWithRed:.94 green:.92 blue:.87 alpha:1]]);
    return image;
}

static void CheckTextureRasters(NSString *directory) {
    for (LCPhotoRecord *record in [LCPhotoRecord recordsInDirectory:directory]) {
        @autoreleasepool {
            LCTexture *texture=[[LCTexture alloc] initWithRecord:record];
            // Compare against the actual oriented source thumbnail dimensions;
            // the existing backdrop repair may change pixels, never dimensions.
            CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:record.path],NULL);
            assert(source);
            NSDictionary *options=@{(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@1024,
              (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
              (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES};
            CGImageRef authored=CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
            CFRelease(source);assert(authored);
            CGImageRef image=RequirePhotoRaster(texture.material);
            assert(CGImageGetWidth(image)==CGImageGetWidth(authored) && CGImageGetHeight(image)==CGImageGetHeight(authored));
            CGImageRelease(authored);
            BOOL repeat=record.role==LCTextureRoleWall || record.role==LCTextureRoleIndustrialSide;
            assert(texture.material.diffuse.wrapS==(repeat?SCNWrapModeRepeat:SCNWrapModeClamp));
            assert(texture.material.diffuse.wrapT==(repeat?SCNWrapModeRepeat:SCNWrapModeClamp));
            assert(SCNMatrix4EqualToMatrix4(texture.material.diffuse.contentsTransform,SCNMatrix4Identity));
        }
    }
    // Ground-course crops retain their authored pixel rectangle and metric
    // UV transform; the optional district library can be absent in a viewer.
    NSArray<SCNMaterial *> *ground=LCGroundSectionMaterials();
    NSData *district=[NSData dataWithContentsOfURL:LCBuildingTextureFile(@"district-art.json")];
    NSDictionary *art=district?[NSJSONSerialization JSONObjectWithData:district options:0 error:NULL]:@{};
    NSUInteger groundCount=0;
    for (NSDictionary *section in art[@"groundSectionsMetres"]) {
        NSDictionary *swatches=section[@"masonryPx"];
        for (NSString *name in swatches) {
            NSArray *r=swatches[name];NSDictionary *fit=LCFittedFacades()[LCFacadeNamed(name)];
            NSString *materialName=[fit[@"name"] stringByAppendingString:@".masonry"];
            SCNMaterial *material=nil;
            for (SCNMaterial *candidate in ground) if ([candidate.name isEqual:materialName]) { material=candidate;break; }
            assert(material);CGImageRef image=RequirePhotoRaster(material);
            size_t w=[r[2] integerValue]-[r[0] integerValue],h=[r[3] integerValue]-[r[1] integerValue];
            assert(CGImageGetWidth(image)==w && CGImageGetHeight(image)==h);
            float pixelsPerMetre=[fit[@"size"][1] floatValue]/(4.f*[fit[@"rows"] floatValue]);
            assert(SCNMatrix4EqualToMatrix4(material.diffuse.contentsTransform,SCNMatrix4MakeScale(pixelsPerMetre/(CGFloat)w,pixelsPerMetre/(CGFloat)h,1)));
            assert(material.diffuse.wrapS==SCNWrapModeRepeat && material.diffuse.wrapT==SCNWrapModeRepeat);
            groundCount++;
        }
    }
    assert(groundCount==ground.count);
    for (LCPhotoSource *source in LCPhotoElevationCatalog()) {
        NSArray *r=source.record.floorStrips.firstObject[@"masonryPx"];
        CGImageRef image=RequirePhotoRaster(source.masonryMaterial);
        assert(CGImageGetWidth(image)==(size_t)([r[2] integerValue]-[r[0] integerValue]));
        assert(CGImageGetHeight(image)==(size_t)([r[3] integerValue]-[r[1] integerValue]));
        assert(source.masonryMaterial.diffuse.wrapS==SCNWrapModeRepeat && source.masonryMaterial.diffuse.wrapT==SCNWrapModeRepeat);
        assert(SCNMatrix4EqualToMatrix4(source.masonryMaterial.diffuse.contentsTransform,SCNMatrix4Identity));
    }
}

static void CheckDistrict(LCTextureCatalog *catalog, LCPalette *palette, NSSet *streetPhotos,
                          float width, int floors, NSString *style, NSString *use, uint32_t seed, BOOL side) {
    float height = floors * 3.45f;
    NSString *caption = nil;
    SCNNode *root = LCSceneDistrict(width,floors,height,style,use,seed,side,catalog,palette,&caption);
    assert(root && caption.length);
    SCNNode *building = root.childNodes.firstObject;
    SCNGeometry *shell = [building childNodeWithName:@"shell" recursively:NO].geometry;
    SCNGeometry *features = [building childNodeWithName:@"features" recursively:NO].geometry;
    assert(shell && features && [building childNodeWithName:@"trim" recursively:NO].geometry);
    SCNGeometrySource *pos = [shell geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    SCNGeometrySource *colors = [shell geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    NSUInteger roof = [shell.materials indexOfObjectIdenticalTo:palette.tar];
    assert(roof != NSNotFound && colors.componentsPerVector == 4);
    assert([palette.tar.diffuse.contents isKindOfClass:NSImage.class]);
    SCNGeometryElement *deck = [shell geometryElementAtIndex:roof];
    assert(deck.primitiveCount == 2);
    for (int i=0; i<6; i++) {
        const float *v = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(deck,i,pos.vectorCount);
        const float *c = colors.data.bytes + colors.dataOffset + colors.dataStride*TriangleIndex(deck,i,colors.vectorCount);
        assert(fabsf(v[1]-height)<0.001f && c[3]==1);
    }
    BOOL raised = NO;
    for (SCNNode *node in building.childNodes) if (node.position.y>height) raised = YES;
    assert(raised);
    // Both returns and the rear use the same blind finish from grade to roof.
    float low[] = {INFINITY,INFINITY,INFINITY}, high[] = {-INFINITY,-INFINITY,-INFINITY};
    SCNMaterial *masonry = nil;
    for (NSInteger i=0; i<shell.geometryElementCount; i++) {
        SCNGeometryElement *element = [shell geometryElementAtIndex:i];
        for (NSInteger j=0; j<element.primitiveCount; j++) {
            const float *a = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(element,3*j,pos.vectorCount);
            const float *b = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(element,3*j+1,pos.vectorCount);
            const float *c = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(element,3*j+2,pos.vectorCount);
            if (a[1]==b[1] && a[1]==c[1]) continue;
            int face = -1;
            if (fabsf(a[0]-b[0])<.001f && fabsf(a[0]-c[0])<.001f &&
                fabsf(fabsf(a[0])-width/2)<.001f) face = a[0]<0 ? 0 : 1;
            if (fabsf(a[2]-b[2])<.001f && fabsf(a[2]-c[2])<.001f && a[2]<-1) face = 2;
            if (face<0) continue;
            if (!masonry) masonry = shell.materials[i];
            assert(shell.materials[i] == masonry && ![streetPhotos containsObject:masonry]);
            low[face] = fminf(low[face],fminf(a[1],fminf(b[1],c[1])));
            high[face] = fmaxf(high[face],fmaxf(a[1],fmaxf(b[1],c[1])));
        }
    }
    for (int face=0; face<3; face++) assert(low[face]==0 && fabsf(high[face]-height)<.001f);
    // The survey uses the same complete street photographs and raised marquees as the game.
    SCNGeometrySource *uv = [shell geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
    NSUInteger bays = 0;
    float projection = 0;
    for (NSInteger i=0; i<shell.geometryElementCount; i++) {
        SCNMaterial *material = shell.materials[i];
        if (![streetPhotos containsObject:material]) continue;
        RequirePhotoRaster(material);
        SCNGeometryElement *element = [shell geometryElementAtIndex:i];
        for (NSInteger j=0; j<3*element.primitiveCount; j++) {
            const float *v = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(element,j,pos.vectorCount);
            const float *tex = uv.data.bytes + uv.dataOffset + uv.dataStride*TriangleIndex(element,j,uv.vectorCount);
            projection = fmaxf(projection,v[2]);
            assert(v[1]>=0 && v[1]<height/floors+1.26f && v[2]>0);
            for (int axis=0; axis<2; axis++)
                assert(fminf(fabsf(tex[axis]),fabsf(tex[axis]-1))<.0001f);
        }
        bays += element.primitiveCount/2;
    }
    assert(bays >= (width<20 ? 3 : 4) && projection>0 && projection<1);
    SCNGeometrySource *boardPositions = [features geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    NSUInteger signs = 0;
    for (NSInteger i=0; i<features.geometryElementCount; i++) {
        SCNMaterial *material = features.materials[i];
        if (![streetPhotos containsObject:material]) continue;
        assert([shell.materials containsObject:material]);
        SCNGeometryElement *boards = [features geometryElementAtIndex:i];
        signs += boards.primitiveCount/2;
        for (NSInteger j=0; j<3*boards.primitiveCount; j++) {
            const float *point = boardPositions.data.bytes + boardPositions.dataOffset + boardPositions.dataStride*TriangleIndex(boards,j,boardPositions.vectorCount);
            assert(point[2]>projection);
        }
    }
    assert(signs && ![[features.materials valueForKey:@"name"] containsObject:@"shop-signs.jpg"]);
    assert(![[features.materials valueForKey:@"name"] containsObject:@"hotel-fascias.jpg"]);
    SCNVector3 facing = [building convertVector:SCNVector3Make(0,0,1) toNode:root];
    assert(side ? facing.z>0.99f : facing.z< -0.99f);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        LCSetBuildingTextureDirectory([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        CheckTextureRasters(@(argv[1]));
        LCTextureCatalog *catalog = [LCTextureCatalog catalogFromDirectory:@(argv[1])];
        assert([catalog.summary containsString:@"service 1"]);
        for (NSDictionary *bay in LCArchitectureCatalog()[@"bays"]) assert([catalog textureNamed:bay[@"name"]]);
        LCPalette *palette = [LCPalette new];
        [palette loadSurfacesFromDirectory:@(argv[1])];
        for (NSString *shop in @[@"soap", @"radio"]) {
            LCBuildingSpec *spec = [LCBuildingSpec spec];
            spec.shop = shop;
            SCNMaterial *photo = [catalog textureNamed:shop].material;
            assert(photo);
            LCBuilding *original = [LCBuilding buildingWithSpec:spec catalog:catalog palette:palette];
            SCNGeometry *wall = [original.node childNodeWithName:@"shell" recursively:YES].geometry;
            SCNGeometry *bays = [original.node childNodeWithName:@"features" recursively:YES].geometry;
            // Complete shop bays keep the street photo on the wall.
            for (float x=-4; x<=4; x+=4) {
                assert(Covers(wall,photo,x,1) && !Covers(bays,photo,x,1));
            }
            spec.doors = @[[LCDoorSpec doorAtX:-4]];
            spec.hasGarage = YES;
            spec.garageX = 3;
            for (int floors=1; floors<=5; floors+=4) {
                spec.floors = floors;
                LCBuilding *block = [LCBuilding buildingWithSpec:spec catalog:catalog palette:palette];
                assert(fabsf(block.height-floors*spec.floorHeight)<0.001f);
                SCNNode *root = block.node;
                SCNGeometry *shell = [root childNodeWithName:@"shell" recursively:YES].geometry;
                SCNGeometry *features = [root childNodeWithName:@"features" recursively:YES].geometry;
                assert(Covers(shell,photo,-2,1));
                assert(!Covers(shell,photo,0,1));
                assert(Covers(features,photo,-4,1) && !Covers(features,photo,0,1));
                assert(!Covers(shell,photo,3,1) && !Covers(features,photo,3,1));
                SCNNode *gate = [root childNodeWithName:@"garage-shutter" recursively:YES];
                assert(gate && !gate.hidden);
                [block setGarageOpen:1];
                assert(gate.hidden);
                [block setGarageOpen:0.5f];
                assert(!gate.hidden && fabsf([[gate.geometry valueForKey:@"gateLift"] floatValue]-1.35f)<0.001f);
            }
            spec.hasGarage = NO;
        }
        NSMutableSet *streetPhotos = [NSMutableSet set];
        for (NSDictionary *bay in LCArchitectureCatalog()[@"bays"]) {
            [streetPhotos addObject:[catalog textureNamed:bay[@"name"]].material];
        }
        CheckDistrict(catalog,palette,streetPhotos,18,6,@"modern",@"hotel",1,NO);
        CheckDistrict(catalog,palette,streetPhotos,39,9,@"tenement",@"retail",31415,YES);
        puts("PASS: one and five storeys, moved photo doors, clear bays, rolling shutters, opaque roofs and mapped storefront marquees.");
    }
}
