#import "Economy.h"

static NSDictionary *StoryObject(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

static NSArray *StoryList(id value) {
    return [value isKindOfClass:NSArray.class] ? value : @[];
}

static NSString *StoryText(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}

@interface CareerCharacter ()
@property(nonatomic, readwrite, copy) NSString *name, *role, *portrait;
@property(nonatomic, readwrite) float hue;
@end
@implementation CareerCharacter
@end

@interface CareerLine ()
@property(nonatomic, strong, readwrite) CareerCharacter *speaker;
@property(nonatomic, readwrite, copy) NSString *text;
@end
@implementation CareerLine
@end

@interface CareerRaceStory ()
@property(nonatomic, readwrite, copy) NSArray<CareerLine *> *briefing;
@property(nonatomic, readwrite, copy) NSArray<CareerCharacter *> *rivals;
@property(nonatomic, strong, readwrite, nullable) CareerLine *win;
@end
@implementation CareerRaceStory
@end

static CareerLine *ReadLine(id value, NSDictionary<NSString *, CareerCharacter *> *cast) {
    NSDictionary *line = StoryObject(value);
    CareerCharacter *speaker = cast[StoryText(line[@"speaker"])];
    NSString *text = StoryText(line[@"text"]);
    if (!speaker || !text.length) return nil;
    CareerLine *result = [CareerLine new];
    result.speaker = speaker;
    result.text = text;
    return result;
}

@implementation CareerStory {
    NSDictionary<NSString *, CareerRaceStory *> *_races;
}

+ (instancetype)shared {
    static CareerStory *story;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        story = [CareerStory new];
    });
    return story;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    NSURL *url = [NSBundle.mainBundle URLForResource:@"career" withExtension:@"json" subdirectory:@"Story"];
    NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
    NSDictionary *root = StoryObject(data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil);

    NSMutableDictionary<NSString *, CareerCharacter *> *cast = [NSMutableDictionary dictionary];
    NSDictionary *characters = StoryObject(root[@"characters"]);
    for (NSString *identifier in characters) {
        NSDictionary *entry = StoryObject(characters[identifier]);
        CareerCharacter *character = [CareerCharacter new];
        character.name = StoryText(entry[@"name"]);
        character.role = StoryText(entry[@"role"]);
        character.portrait = StoryText(entry[@"portrait"]);
        id hue = entry[@"hue"];
        character.hue = [hue isKindOfClass:NSNumber.class] ? [hue floatValue] : 0;
        if (character.name.length && character.portrait.length) cast[identifier] = character;
    }

    NSMutableArray<EventChapter *> *chapters = [NSMutableArray array];
    for (id value in StoryList(root[@"chapters"])) {
        NSDictionary *chapter = StoryObject(value);
        [chapters addObject:[[EventChapter alloc] initWithTitle:StoryText(chapter[@"title"])
                                                      briefing:StoryText(chapter[@"briefing"])]];
    }
    _chapters = [chapters copy];
    _retry = ReadLine(root[@"retry"], cast);

    NSMutableDictionary<NSString *, CareerRaceStory *> *races = [NSMutableDictionary dictionary];
    NSDictionary *events = StoryObject(root[@"races"]);
    for (NSString *identifier in events) {
        NSDictionary *entry = StoryObject(events[identifier]);
        NSMutableArray<CareerLine *> *briefing = [NSMutableArray array];
        for (id value in StoryList(entry[@"briefing"])) {
            CareerLine *line = ReadLine(value, cast);
            if (line) [briefing addObject:line];
        }
        NSMutableOrderedSet<CareerCharacter *> *rivals = [NSMutableOrderedSet orderedSet];
        for (id value in StoryList(entry[@"rivals"])) {
            CareerCharacter *character = cast[StoryText(value)];
            if (character) [rivals addObject:character];
        }
        CareerRaceStory *race = [CareerRaceStory new];
        race.briefing = briefing;
        race.rivals = rivals.array;
        race.win = ReadLine(entry[@"win"], cast);
        races[identifier] = race;
    }
    _races = [races copy];
    if (!_races.count) NSLog(@"Career story: no races found in Story/career.json");
    return self;
}

- (CareerRaceStory *)race:(NSString *)identifier {
    return _races[identifier];
}
@end
