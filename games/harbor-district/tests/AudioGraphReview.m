#import "../cgame/Harbor.h"
#import "Shared.h"
@interface HAudio (OfflineReview)
- (BOOL)renderOfflineReview:(NSURL *)output;
@end
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if(argc!=2)return 2;
        FSSetGame(@"HarborDistrict");
        return [[HAudio new] renderOfflineReview:[NSURL fileURLWithPath:@(argv[1])]]?0:1;
    }
}
