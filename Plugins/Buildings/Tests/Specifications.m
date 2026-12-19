#import "LCBuilding.h"
#import "LCTextureCatalog.h"
#import "LCPalette.h"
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

int main(int argc, const char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        LCTextureCatalog *catalog = [LCTextureCatalog catalogFromDirectory:@(argv[1])];
        LCPalette *palette = [LCPalette new];
        for (NSString *shop in @[@"shop_river", @"shop_radio"]) {
            LCBuildingSpec *spec = [LCBuildingSpec spec];
            spec.shop = shop;
            SCNMaterial *photo = [catalog textureNamed:shop].material;
            assert(photo);
            LCBuilding *original = [LCBuilding buildingWithSpec:spec catalog:catalog palette:palette];
            SCNGeometry *wall = [original.node childNodeWithName:@"shell" recursively:YES].geometry;
            SCNGeometry *bays = [original.node childNodeWithName:@"features" recursively:YES].geometry;
            // Photo windows and doors must replace the wall underneath them.
            for (float x=-4; x<=4; x+=4) {
                assert(!Covers(wall,photo,x,1) && Covers(bays,photo,x,1));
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
        }
        puts("PASS: one and five storeys, moved photo doors, flat marquees, clear bays and rolling shutters.");
    }
}
