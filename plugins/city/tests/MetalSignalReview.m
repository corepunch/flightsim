#import "../metal/CityMetal.h"
#import "../src/City.h"

@interface LCSignalTestSurvey : NSObject
@end

@implementation LCSignalTestSurvey
- (NSArray *)signals {
    return @[@{@"heads":@[@{@"stage":@0},@{@"stage":@-1}]},
             @{@"heads":@[@{@"stage":@0}]}];
}
- (LCSignalCycle)signalCycle:(NSInteger)index { return (LCSignalCycle){1,13*index,2}; }
@end

static void Expect(LCMetalSignals *signals,uint32_t lens,uint32_t item,uint32_t expected) {
    uint32_t actual=[signals resolveMaterial:lens item:item];
    if (actual!=expected)
        [NSException raise:@"MetalSignalReview" format:@"Item %u lens %u resolved to %u, expected %u",
                                                      item,lens,actual,expected];
}

int main(void) {
    @autoreleasepool {
        NSFileManager *files=NSFileManager.defaultManager;
        NSString *directory=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSError *error=nil;
        if (![files createDirectoryAtPath:directory withIntermediateDirectories:NO attributes:nil error:&error])
            [NSException raise:@"MetalSignalReview" format:@"Cannot create signal fixture: %@",error];
        @try {
            enum { Red=100,Amber,Green,Walk,Off,Pedestrian=12,Primary=15,Secondary=20 };
            const LCSignalPack header={LCSignalPackMagic,3,{Red,Amber,Green,Walk,Off}};
            const LCSignalPackBank banks[]={{.item=Pedestrian,.stage=-1},
                                          {.item=Primary,.stage=0},
                                          {.item=Secondary,.junction=1,.stage=0}};
            NSMutableData *data=[NSMutableData dataWithBytes:&header length:sizeof(header)];
            [data appendBytes:banks length:sizeof(banks)];
            NSString *path=[directory stringByAppendingPathComponent:@"signals.bin"];
            if (![data writeToFile:path options:NSDataWritingAtomic error:&error])
                [NSException raise:@"MetalSignalReview" format:@"Cannot write signal fixture: %@",error];
            LCSignalTestSurvey *city=[LCSignalTestSurvey new];
            LCMetalSignals *signals=[[LCMetalSignals alloc] initWithDirectory:directory city:(id)city];
            Expect(signals,Red,Pedestrian,Red);
            Expect(signals,Walk,Pedestrian,Off);
            Expect(signals,Green,Primary,Green);
            Expect(signals,Amber,Primary,Off);
            Expect(signals,Green,Primary-1,Green);
            [signals updateTime:16];
            Expect(signals,Amber,Primary,Amber);
            Expect(signals,Green,Primary,Off);
            Expect(signals,Red,Secondary,Red);
            [signals updateTime:22];
            Expect(signals,Walk,Pedestrian,Walk);
            Expect(signals,Red,Pedestrian,Off);
            Expect(signals,Red,Primary,Red);
            Expect(signals,Green,Secondary,Green);
            [signals updateTime:0];
            Expect(signals,Walk,Pedestrian,Off);
        } @finally {
            [files removeItemAtPath:directory error:NULL];
        }
        puts("Metal signal phases and shared off-state passed");
    }
}
