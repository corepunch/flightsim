#import "Track.h"

@implementation TrackLibrary
+ (NSArray<TrackDefinition *> *)all {
    static NSArray *a;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        TrackTheme themes[4];
        [TrackThemeAll() getBytes:themes length:sizeof(themes)];
        themes[0].compactSurfaces = YES;
        uint64_t seeds[] = {11, 23, 37, 53};
        const float halfWidths[] = {10, 10, 8.25f, 10};
        NSString *names[] = {@"Neon Meridian", @"Ember Skyway", @"Cryo Loop", @"Acid Spire"};
        NSMutableArray *m = [NSMutableArray array];
        for (int i = 0; i < 4; i++)
            [m addObject:[[TrackDefinition alloc] initWithName:names[i]
                                                          seed:seeds[i]
                                                         curve:[TrackCurve circuitSeed:seeds[i]]
                                                         theme:themes[i]
                                                     halfWidth:halfWidths[i]
                                                widthVariation:halfWidths[i] * .20f
                                                       banking:i == 3 ? 1.3f : 1
                                                    enclosures:nil]];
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
        TrackTheme *themes = (TrackTheme *)TrackThemeAll().bytes;
        NSMutableArray *m = [NSMutableArray array];
        for (NSInteger i = 0; i < names.count; i++) {
            uint64_t seed = 211 + 17 * i;
            [m addObject:[[TrackDefinition alloc] initWithName:names[i]
                                                          seed:seed
                                                         curve:[TrackCurve circuitSeed:seed]
                                                         theme:themes[i % 4]
                                                     halfWidth:9 + (i % 4)
                                                widthVariation:2
                                                       banking:.8f + (i % 3) * .2f
                                                    enclosures:nil]];
        }
        a = [m copy];
    });
    return a;
}
+ (TrackDefinition *)generatedSeed:(uint64_t)seed {
    TrackTheme *themes = (TrackTheme *)TrackThemeAll().bytes;
    return [[TrackDefinition alloc]
          initWithName:[NSString stringWithFormat:@"Sector %llu", (unsigned long long)seed]
                  seed:seed
                 curve:[TrackCurve circuitSeed:seed]
                 theme:themes[seed % 4]
             halfWidth:10
        widthVariation:2
               banking:1
            enclosures:nil];
}
@end
