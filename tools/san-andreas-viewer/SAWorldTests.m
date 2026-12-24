#import "Viewer.h"

static void Check(BOOL ok, NSString *message) {
    if (!ok) [NSException raise:@"WorldTestFailure" format:@"%@", message];
}

static void Write(id value, NSURL *url) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0
                                                             options:0 error:NULL];
    Check([data writeToURL:url atomically:YES], @"Could not write fixture");
}

static void CheckWorld(NSURL *dir) {
    NSURL *url = [dir URLByAppendingPathComponent:@"world.plist"];
    NSArray *bad = @[@"bad", @[@1, @2], @[@"short", @"txd", @1, @2, @3, @0, @0, @0],
                     @[@"nonnumeric", @"txd", @1, @2, @3, @0, @0, @"x", @1]];
    Write(@{@"instances":bad}, url);
    NSError *error = nil;
    SAWorld *invalid = [[SAWorld alloc] initWithDirectory:dir error:&error];
    Check(!invalid && error.code == NSFileReadCorruptFileError, @"Invalid world accepted");

    NSArray *nine = @[@"first", @"txd", @10, @20, @30, @0, @0, @0, @1];
    NSArray *twelve = @[@"scaled", @"dff", @40, @50, @60, @0, @0, @0.5, @0.5, @2, @3, @4];
    Write(@{@"city":@"Liberty City", @"spawn":@[@7, @8, @9], @"area":@1,
            @"instances":[bad arrayByAddingObjectsFromArray:@[nine, twelve]]}, url);
    SAWorld *world = [[SAWorld alloc] initWithDirectory:dir error:NULL];
    Check(world.placements.count == 2, @"Invalid rows were not filtered");
    Check([world.city isEqual:@"Liberty City"] && simd_equal(world.spawn, (simd_float3){7, 8, 9}), @"Explicit spawn mismatch");
    SAPlacement *a = world.placements[0], *b = world.placements[1];
    Check([a.model isEqual:@"first"] && simd_equal(a.scale, (simd_float3){1, 1, 1}) && a.rotation.vector.w == 1,
          @"9-field defaults mismatch");
    Check([b.dictionary isEqual:@"dff"] && simd_equal(b.scale, (simd_float3){2, 3, 4}) && b.rotation.vector.z == -0.5f,
          @"12-field transform mismatch");

    uint32_t indices[] = {0, 1, 2};
    uint8_t rgba[] = {0, 255, 0, 128, 0, 0, 0, 255, 0, 0, 0, 255};
    NSDictionary *mesh = @{@"positions":[NSMutableData dataWithLength:36],
                           @"indices":[NSData dataWithBytes:indices length:sizeof(indices)],
                           @"colors":[NSData dataWithBytes:rgba length:sizeof(rgba)]};
    Write(@[mesh], [dir URLByAppendingPathComponent:@"models/first.plist"]);
    SCNNode *root = [world modelForPlacement:a];
    SCNGeometry *geometry = root.childNodes.firstObject.geometry;
    SCNGeometrySource *color = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    Check(color.vectorCount == 3 && geometry.firstMaterial, @"Missing mesh data");
    float first[4];
    [color.data getBytes:first length:sizeof(first)];
    Check(first[0] == 0.62f && first[1] == 1 && first[3] == 128.f / 255, @"Prelight or opacity mismatch");
    world.wireframe = YES;
    Check([world modelForPlacement:a] == root && geometry.firstMaterial.fillMode == SCNFillModeLines, @"Cache or wireframe mismatch");

    Write(@{@"area":@1, @"instances":@[nine]}, url);
    SAWorld *fallback = [[SAWorld alloc] initWithDirectory:dir error:NULL];
    Check(simd_equal(fallback.spawn, (simd_float3){10, 0, 40}), @"Area spawn fallback mismatch");
}

int main(void) {
    @autoreleasepool {
        NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *fm = NSFileManager.defaultManager;
        @try {
            Check([fm createDirectoryAtURL:[dir URLByAppendingPathComponent:@"models"] withIntermediateDirectories:YES
                                attributes:nil error:NULL], @"Could not create fixture directory");
            CheckWorld(dir);
        } @catch (NSException *exception) {
            fprintf(stderr, "%s\n", exception.reason.UTF8String);
            return 1;
        } @finally {
            [fm removeItemAtURL:dir error:NULL];
        }
    }
    return 0;
}
