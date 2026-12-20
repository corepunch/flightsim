#import "Viewer.h"

static void Check(BOOL ok, NSString *message) {
    if (!ok) { fprintf(stderr, "%s\n", message.UTF8String); exit(1); }
}
static void Write(NSDictionary *value, NSURL *url) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    Check(data && [data writeToURL:url atomically:YES], @"could not write fixture");
}
static BOOL Near(float a, float b) { return fabsf(a-b) < 0.001f; }
int main(void) {
    @autoreleasepool {
        NSURL *dir = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
        NSFileManager *fm = NSFileManager.defaultManager;
        Check([fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil], @"could not create fixture directory");
        @try {
            NSArray *bad = @[@"bad", @[@1,@2], @[@"short",@"txd",@1,@2,@3,@0,@0,@0,@1], @[@"nonnumeric",@"txd",@1,@2,@3,@0,@0,@0,@1,@"x"]];
            NSArray *nine = @[@"first",@"txd",@10,@20,@30,@0,@0,@0,@1];
            NSArray *twelve = @[@"scaled",@"dff",@40,@50,@60,@0,@0,@0.5,@0.5,@2,@3,@4];
            Write(@{@"city":@"Test City", @"spawn":@[@7,@8,@9], @"instances":[bad arrayByAddingObjectsFromArray:@[nine,twelve]]}, [dir URLByAppendingPathComponent:@"world.plist"]);
            SAWorld *world = [[SAWorld alloc] initWithDirectory:dir error:nil];
            Check(world && world.placements.count == 2, @"invalid rows were not filtered");
            Check([world.city isEqual:@"Test City"] && Near(world.spawn.x,7) && Near(world.spawn.z,9), @"city or explicit spawn mismatch");
            SAPlacement *a=world.placements[0], *b=world.placements[1];
            Check([a.model isEqual:@"first"] && Near(a.scale.x,1) && Near(a.rotation.real,1), @"9-field defaults mismatch");
            Check([b.dictionary isEqual:@"dff"] && Near(b.scale.x,2) && Near(b.scale.y,3) && Near(b.rotation.imag.x,0), @"12-field placement mismatch");
            Write(@{@"area":@1, @"instances":@[nine]}, [dir URLByAppendingPathComponent:@"world.plist"]);
            SAWorld *fallback=[[SAWorld alloc] initWithDirectory:dir error:nil];
            Check(Near(fallback.spawn.x,10) && Near(fallback.spawn.y,0) && Near(fallback.spawn.z,40), @"area spawn fallback mismatch");
        } @finally { [fm removeItemAtURL:dir error:nil]; }
    }
    return 0;
}
