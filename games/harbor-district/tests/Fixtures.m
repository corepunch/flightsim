#import "Checks.h"

NSURL *HTestMapDirectory(void) {
    NSString *path = NSProcessInfo.processInfo.environment[@"HARBOR_TEST_MAP"];
    return path.length ? [NSURL fileURLWithPath:path isDirectory:YES] : nil;
}

HSurvey *HTestSurvey(void) {
    static HSurvey *survey;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSError *error = nil;
        survey = [[HSurvey alloc] initWithDirectory:HTestMapDirectory() error:&error];
        NSCAssert(survey, @"Cannot load survey: %@", error);
    });
    return survey;
}

LCCityMap *HTestCity(void) { return (LCCityMap *)HTestSurvey().city; }

HWorld *HTestWorld(void) {
    NSError *error = nil;
    HWorld *world = [[HWorld alloc] initWithDirectory:HTestMapDirectory() content:nil error:&error];
    NSCAssert(world, @"Cannot load world: %@", error);
    return world;
}
