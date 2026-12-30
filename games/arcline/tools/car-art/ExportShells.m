#import "Car.h"
#import "Mesh.h"

static void CheckCars(void) {
    for (NSNumber *item in CarPartAllCases()) @autoreleasepool {
        CarPart wheels = item.integerValue;
        if (CarPartSlot(wheels) != CarSlotWheels) continue;
        for (NSNumber *frame in CarPartAllCases()) @autoreleasepool {
            if (CarPartSlot(frame.integerValue) != CarSlotFrame) continue;
            GarageBuild *build = [GarageBuild new];
            [build equip:frame at:CarSlotFrame];
            [build equip:item at:CarSlotWheels];
            [build paint:GaragePaintMake(0xBE3211) at:CarSlotWheels wheel:@(WheelPositionFrontLeft)];
            CarModel *car = [GarageMesh build:build glow:(simd_float3){1,1,1} markings:nil livery:NULL];
            GarageDimensions *size = [[GarageDimensions alloc] initWithBuild:build];
            assert(car.wheels.count == 4);
            for (int i = 0; i < 4; ++i) {
                SCNNode *pivot = car.wheels[i], *tire = pivot.childNodes.firstObject;
                SCNGeometry *geo = tire.geometry;
                float side = WheelPositionSide(i), radius = WheelPositionIsFront(i) ? size.frontRadius : size.rearRadius;
                assert(fabsf(pivot.simdPosition.y + CarMeshAxleHeight - radius) < 1e-5);
                assert(fabsf(pivot.simdPosition.x - side*size.track) < 1e-5);
                assert(side*tire.simdTransform.columns[0].x > .999f);
                assert(geo.geometryElementCount == 2 && geo.levelsOfDetail.count == 1);
                assert(geo.materials[0].diffuse.contents == geo.materials[1].diffuse.contents);
                assert(CGImageGetWidth((__bridge CGImageRef)geo.firstMaterial.diffuse.contents) == 128);
                assert(geo.levelsOfDetail.firstObject.geometry.materials.lastObject == geo.materials.lastObject);
            }
            SCNGeometry *left = car.wheels[0].childNodes.firstObject.geometry;
            SCNGeometry *right = car.wheels[1].childNodes.firstObject.geometry;
            assert(left.firstMaterial == right.firstMaterial && left.materials.lastObject != right.materials.lastObject);
            assert(car.wheels[2].childNodes.firstObject.geometry == car.wheels[3].childNodes.firstObject.geometry);
            SCNNode *body = [car.node childNodeWithName:CarPartString(frame.integerValue) recursively:YES];
            NSArray<SCNGeometrySource *> *uv = [body.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord];
            assert(uv.count == 2 && uv[0].vectorCount == uv[1].vectorCount);
            for (SCNMaterial *m in body.geometry.materials) {
                if ([m.lightingModelName isEqual:SCNLightingModelConstant]) assert(m.ambientOcclusion.mappingChannel == 0);
                else assert(m.ambientOcclusion.mappingChannel == 1 &&
                            CGImageGetWidth((__bridge CGImageRef)m.ambientOcclusion.contents) == 256);
            }
        }
    }
    puts("Verified 9 chassis/wheel pairs and independent wheel paint");
}

// Export the actual triangle order and winding. The livery coordinates stay in channel zero.
int main(int argc, const char *argv[]) {
    if (argc != 2) return 2;
    if (!strcmp(argv[1], "--check")) { @autoreleasepool { CheckCars(); } return 0; }
    @autoreleasepool {
        for (NSNumber *item in CarPartAllCases()) @autoreleasepool {
            CarPart part = item.integerValue;
            CarSlot slot = CarPartSlot(part);
            if (slot == CarSlotWheels) continue;
            for (NSNumber *wheel in CarPartAllCases()) @autoreleasepool {
                if (CarPartSlot(wheel.integerValue) != CarSlotWheels) continue;
                GarageBuild *build = [GarageBuild new];
                [build equip:item at:slot];
                [build equip:wheel at:CarSlotWheels];
                GarageDimensions *size = [[GarageDimensions alloc] initWithBuild:build];
                GaragePaint paint = CarSlotFactoryPaint(slot);
                CarMeshShell *shell = GaragePartShell(part, size, paint, nil, GaragePaintRGB(paint));
                MeshBuilder *mesh = shell.mesh;
                NSString *path = [@(argv[1]) stringByAppendingPathComponent:GarageShellKey(part, size)];
                if (![mesh.positions writeToFile:[path stringByAppendingString:@".xyz"] atomically:YES]) return 1;
                NSMutableData *indices = [NSMutableData data];
                for (NSData *group in mesh.indices) [indices appendData:group];
                if (![indices writeToFile:[path stringByAppendingString:@".idx"] atomically:YES]) return 1;
                if (slot != CarSlotFrame) break;
            }
        }
    }
    return 0;
}
