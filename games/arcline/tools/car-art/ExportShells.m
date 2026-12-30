#import "Car.h"
#import "Mesh.h"

// Check the mesh bounds in the parent part's space, excluding its attached children.
static void CheckMount(SCNNode *body, CarPart part, CarPart accessory, BOOL below) {
    SCNNode *parent = [body childNodeWithName:CarPartString(part) recursively:YES];
    SCNNode *child = [parent childNodeWithName:CarPartString(accessory) recursively:YES];
    SCNVector3 lo, hi, a, b;
    assert([parent.geometry getBoundingBoxMin:&lo max:&hi]);
    assert([child.geometry getBoundingBoxMin:&a max:&b]);
    a = [child convertPosition:a toNode:parent];
    b = [child convertPosition:b toNode:parent];
    assert(a.z < hi.z && b.z > lo.z && a.x < hi.x && b.x > lo.x);
    if (below) assert(a.y > 0 && a.y < lo.y && b.y >= lo.y && b.y < hi.y);
    else assert(a.y <= hi.y && b.y > hi.y);
}

static void CheckCars(void) {
    NSUInteger pair = 0;
    for (NSNumber *item in CarPartAllCases()) @autoreleasepool {
        CarPart wheels = item.integerValue;
        if (CarPartSlot(wheels) != CarSlotWheels) continue;
        for (NSNumber *frame in CarPartAllCases()) @autoreleasepool {
            if (CarPartSlot(frame.integerValue) != CarSlotFrame) continue;
            GarageBuild *build = [GarageBuild new];
            [build equip:frame at:CarSlotFrame];
            [build equip:item at:CarSlotWheels];
            CarPart front = pair & 1 ? CarPartFork : CarPartPlow;
            CarPart rear = pair & 1 ? CarPartFlightDeck : CarPartTwinTail;
            CarPart splitter = pair & 2 ? CarPartBlade : CarPartDivePlanes;
            CarPart wing = pair & 2 ? CarPartBridge : CarPartDoubleDeck;
            [build equip:@(front) at:CarSlotFront];
            [build equip:@(rear) at:CarSlotRear];
            [build equip:@(splitter) at:CarSlotSplitter];
            [build equip:@(wing) at:CarSlotWing];
            pair++;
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
            CheckMount(body, front, splitter, YES);
            CheckMount(body, rear, wing, NO);
            assert(car.headlightMounts.count == 2);
            for (NSValue *value in car.headlightMounts) {
                CarMeshHeadlightMount light;
                [value getValue:&light size:sizeof(light)];
                assert(light.centre.z < -size.axle-size.frontRadius);
                assert(fabsf(light.centre.x) + light.size.x/2 < size.track + size.tyreWidth/2);
            }
            NSArray<SCNGeometrySource *> *uv = [body.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord];
            assert(uv.count == 2 && uv[0].vectorCount == uv[1].vectorCount);
            for (SCNMaterial *m in body.geometry.materials) {
                if ([m.lightingModelName isEqual:SCNLightingModelConstant]) assert(m.ambientOcclusion.mappingChannel == 0);
                else assert(m.ambientOcclusion.mappingChannel == 1 &&
                            CGImageGetWidth((__bridge CGImageRef)m.ambientOcclusion.contents) == 256);
            }
        }
    }
    printf("Verified %lu chassis/wheel pairs, wheel paint, lamps and accessory mounts\n", (unsigned long)pair);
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
