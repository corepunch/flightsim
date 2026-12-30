#import "Track.h"

static TrackDefinition *Circuit(NSString *name, uint64_t seed, NSUInteger style, float width,
                                float variation, float banking) {
    NSString *const roads[] = {@"asphalt", @"ember", @"cryo", @"acid"};
    const TrackTheme *themes = TrackThemeAll().bytes;
    TrackTheme theme = themes[style];
    theme.compactSurfaces = YES;
    TrackDefinition *track = [[TrackDefinition alloc] initWithName:name
                                                            seed:seed
                                                           curve:[TrackCurve circuitSeed:seed]
                                                           theme:theme
                                                       halfWidth:width
                                                  widthVariation:variation
                                                         banking:banking
                                                      enclosures:nil];
    track.asphaltImage = [NSString stringWithFormat:@"RaceSurfaces/%@.png", roads[style]];
    return track;
}

@implementation TrackLibrary
+ (NSArray<TrackDefinition *> *)all {
    static NSArray *a;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        uint64_t seeds[] = {11, 23, 37, 53};
        const float halfWidths[] = {10, 10, 8.25f, 10};
        NSString *names[] = {@"Neon Meridian", @"Ember Skyway", @"Cryo Loop", @"Acid Spire"};
        NSMutableArray *m = [NSMutableArray array];
        for (int i = 0; i < 4; i++)
            [m addObject:Circuit(names[i], seeds[i], i, halfWidths[i], halfWidths[i] * .20f, i == 3 ? 1.3f : 1)];
        // The station follows the opening switchbacks. The two viaducts
        // cross the west straight and the descent back to the terminal.
        const Enclosure covered[] = {
            {EnclosureKindHall, .146f, .036f},
            {EnclosureKindTunnel, .257f, .056f},
            {EnclosureKindHall, .640f, .054f},
        };
        const TracksideSpan streets[] = {
            {0, .185f, TracksideStreet}, {.226f, .387f, TracksideStreet},
            {.413f, .464f, TracksideBridge}, {.582f, .714f, TracksideStreet},
            {.902f, .974f, TracksideBridge}, {.981f, 1, TracksideStreet},
        };
        TrackDefinition *meridian = m.firstObject;
        meridian.signDirectory = @"MeridianSigns";
        meridian.facadeImages = @[@"MeridianFacades/indigo.png", @"MeridianFacades/bronze.png",
                                  @"MeridianFacades/service.png"];
        meridian.enclosures = [NSData dataWithBytes:covered length:sizeof(covered)];
        meridian.tracksideSpans = [NSData dataWithBytes:streets length:sizeof(streets)];
        a = [m copy];
    });
    return a;
}
+ (NSArray<TrackDefinition *> *)career {
    static NSArray *a;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *names = @[
            @"Pit District", @"Breakwater East", @"Coldwater Loop",  @"Container Quay",
            @"Slag Road",    @"Signal Hill",     @"Meridian West",   @"Ash Viaduct",
            @"Lake Road",    @"Glassworks",      @"South Jetty",     @"Station Cut",
            @"Switchback",   @"Aurora Ridge",    @"Ironworks",       @"Reactor Ring",
            @"Service Cut",  @"Workshop Mile",   @"Signal Causeway", @"Omega Heights",
            @"Mirror Docks", @"Night Crossing",  @"West Approach",   @"Arcline Grand Circuit"
        ];
        NSMutableArray *m = [NSMutableArray array];
        for (NSInteger i = 0; i < names.count; i++) {
            uint64_t seed = 211 + 17 * i;
            [m addObject:Circuit(names[i], seed, i % 4, 9 + (i % 4), 2, .8f + (i % 3) * .2f)];
        }
        a = [m copy];
    });
    return a;
}
+ (TrackDefinition *)generatedSeed:(uint64_t)seed {
    return Circuit([NSString stringWithFormat:@"Sector %llu", (unsigned long long)seed], seed, seed % 4, 10, 2, 1);
}
@end
