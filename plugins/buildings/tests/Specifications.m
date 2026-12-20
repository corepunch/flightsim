#import "LCBuilding.h"
#import "../scene-kit/LCScene.h"
#include <assert.h>

/// Inspect the actual triangles, including any printed door remaining in the photo.
static BOOL Covers(SCNGeometry *mesh, SCNMaterial *material, float x, float y) {
    SCNGeometrySource *positions = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    for (NSInteger i=0; i<mesh.geometryElementCount; i++) {
        if (material && mesh.materials[i] != material) continue;
        SCNGeometryElement *face = [mesh geometryElementAtIndex:i];
        assert(face.bytesPerIndex == 4 && face.primitiveType == SCNGeometryPrimitiveTypeTriangles);
        const uint32_t *indices = face.data.bytes;
        for (NSInteger j=0; j<face.primitiveCount; ++j) {
            float l = INFINITY, r = -INFINITY, b = INFINITY, t = -INFINITY;
            for (int k=0; k<3; k++) {
                const float *p = positions.data.bytes + positions.dataOffset + positions.dataStride * indices[3*j+k];
                l = fminf(l,p[0]); r = fmaxf(r,p[0]);
                b = fminf(b,p[1]); t = fmaxf(t,p[1]);
            }
            // All tested panels are rectangular in the XY projection.
            if (l<x && x<r && b<y && y<t) return YES;
        }
    }
    return NO;
}

static void CheckDistrict(LCTextureCatalog *catalog, LCPalette *palette, NSSet *shops,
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
    assert(deck.primitiveCount == 2 && deck.bytesPerIndex == 4);
    const uint32_t *indices = deck.data.bytes;
    for (int i=0; i<6; i++) {
        const float *v = pos.data.bytes + pos.dataOffset + pos.dataStride*indices[i];
        const float *c = colors.data.bytes + colors.dataOffset + colors.dataStride*indices[i];
        assert(fabsf(v[1]-height)<0.001f && c[3]==1);
    }
    BOOL raised = NO;
    for (SCNNode *node in building.childNodes) if (node.position.y>height) raised = YES;
    assert(raised);
    // The survey uses the same complete, flush street photographs as the game.
    SCNGeometrySource *uv = [shell geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
    NSUInteger bays = 0;
    for (NSInteger i=0; i<shell.geometryElementCount; i++) {
        SCNMaterial *material = shell.materials[i];
        if (![shops containsObject:material]) continue;
        assert(![features.materials containsObject:material]);
        assert([material.diffuse.contents isKindOfClass:NSImage.class]);
        SCNGeometryElement *element = [shell geometryElementAtIndex:i];
        const uint32_t *corners = element.data.bytes;
        for (NSInteger j=0; j<3*element.primitiveCount; j++) {
            const float *v = pos.data.bytes + pos.dataOffset + pos.dataStride*corners[j];
            const float *tex = uv.data.bytes + uv.dataOffset + uv.dataStride*corners[j];
            assert(v[1]>=0 && v[1]<height/floors+1.26f);
            for (int axis=0; axis<2; axis++)
                assert(fminf(fabsf(tex[axis]),fabsf(tex[axis]-1))<.0001f);
        }
        bays += element.primitiveCount/2;
    }
    assert(bays>=4);
    assert(![[features.materials valueForKey:@"name"] containsObject:@"shop-signs.jpg"]);
    assert(![[features.materials valueForKey:@"name"] containsObject:@"hotel-fascias.jpg"]);
    SCNVector3 facing = [building convertVector:SCNVector3Make(0,0,1) toNode:root];
    assert(side ? facing.z>0.99f : facing.z< -0.99f);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        LCSetBuildingTextureDirectory([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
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
            spec.marquees = @[];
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
            // The metal cap has a level lid and square corners even with a rise.
            spec.hasGarage = NO;
            spec.marquees = @[[LCMarqueeSpec marqueeAtX:0 width:6 depth:2 rise:0.35f]];
            LCBuilding *block = [LCBuilding buildingWithSpec:spec catalog:catalog palette:palette];
            SCNGeometry *mesh = [block.node childNodeWithName:@"features" recursively:YES].geometry;
            SCNGeometrySource *pos = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
            float top = spec.floorHeight - 0.06f + spec.marquees.firstObject.rise;
            unsigned corners = 0;
            for (NSInteger i=0; i<pos.vectorCount; i++) {
                const float *v = pos.data.bytes + pos.dataOffset + pos.dataStride*i;
                if (fabsf(v[1]-top)>0.001f || fabsf(fabsf(v[0])-3)>0.001f) continue;
                if (fabsf(v[2]-1.15f)<0.001f) corners |= v[0]<0 ? 1 : 2;
                if (fabsf(v[2]-3.15f)<0.001f) corners |= v[0]<0 ? 4 : 8;
            }
            assert(corners==15);
            assert([[mesh.materials valueForKey:@"name"] containsObject:@"shop-signs.jpg"]);
        }
        NSMutableSet *shops = [NSMutableSet set];
        for (LCPhotoRecord *record in [LCPhotoRecord recordsInDirectory:@(argv[1])]) {
            if (record.role == LCTextureRoleShop) [shops addObject:[catalog textureNamed:record.name].material];
        }
        CheckDistrict(catalog,palette,shops,18,6,@"modern",@"hotel",1,NO);
        CheckDistrict(catalog,palette,shops,39,9,@"tenement",@"retail",31415,YES);
        puts("PASS: one and five storeys, moved photo doors, flat marquees, clear bays, rolling shutters, opaque roofs and separate marquee textures.");
    }
}
