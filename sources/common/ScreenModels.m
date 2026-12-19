#import "Common.h"

#if TARGET_OS_TV
ReportModel *GamepadConnectionReport(void) {
    return [[ReportModel alloc] initWithBlocks:@[
        [ReportBlock headline:L10n(@"input.controller_connect") tone:ReportToneEmphasis],
        [ReportBlock note:L10n(@"input.controller_instructions")],
    ]];
}

ReportModel *AppPrivacyReport(void) {
    return [[ReportModel alloc] initWithBlocks:@[
        [ReportBlock text:L10n(@"app.privacy_summary")],
        [ReportBlock text:@"https://corepunch.github.io/flightsim/privacy.html"],
    ]];
}
#endif
#import "Shared.h"

// MARK: - Menus

@implementation MenuChoice
+ (instancetype)choice:(NSString *)identifier title:(NSString *)title {
    return [self choice:identifier title:title enabled:YES];
}
+ (instancetype)choice:(NSString *)identifier title:(NSString *)title enabled:(BOOL)enabled {
    MenuChoice *choice = [self new];
    choice->_identifier = [identifier copy];
    choice->_title = [title copy] ?: @"";
    choice->_enabled = enabled;
    return choice;
}
+ (instancetype)choice:(NSString *)identifier title:(NSString *)title detail:(NSString *)detail {
    MenuChoice *choice = [self choice:identifier title:title enabled:YES];
    choice->_detail = detail.length ? [detail copy] : nil;
    return choice;
}
@end

@implementation MenuModel
- (instancetype)initWithTitle:(NSString *)title hint:(NSString *)hint choices:(NSArray<MenuChoice *> *)choices {
    if ((self = [super init])) {
        _title = [title copy] ?: @"";
        _hint = [hint copy] ?: @"";
        _choices = [choices copy] ?: @[];
    }
    return self;
}

- (NSUInteger)indexOfChoice:(NSString *)identifier {
    return [_choices indexOfObjectPassingTest:^BOOL(MenuChoice *choice, NSUInteger i, BOOL *stop) {
        return [choice.identifier isEqualToString:identifier];
    }];
}

- (NSUInteger)indexByMoving:(NSInteger)step from:(NSUInteger)index {
    NSInteger count = (NSInteger)_choices.count;
    if (!count) return 0;
    NSInteger from = MIN((NSInteger)index, count - 1);
    return (NSUInteger)(((from + step) % count + count) % count);
}

- (MenuChoice *)choiceToActivateAt:(NSUInteger)index {
    return index < _choices.count && _choices[index].enabled ? _choices[index] : nil;
}
@end

MenuModel *PauseMenuModel(BOOL remote, BOOL freeFlight, NSString *soundTitle) {
    // A remote flight keeps running and only its host can restart it.
    return [[MenuModel alloc] initWithTitle:L10n(remote ? @"pause.title_online" : @"pause.title")
                                       hint:L10n(remote ? @"pause.hint_online" : @"pause.hint") choices:@[
        [MenuChoice choice:@"resume" title:L10n(@"pause.resume")],
        [MenuChoice choice:@"controls" title:L10n(@"menu.controls")],
        [MenuChoice choice:@"sound" title:soundTitle],
        [MenuChoice choice:@"restart" title:L10n(remote ? @"pause.restart_host_only" : @"pause.restart") enabled:!remote],
        [MenuChoice choice:@"missions" title:L10n(remote ? @"pause.leave" : freeFlight ? @"menu.free_flight" : @"pause.missions")],
    ]];
}

MenuModel *MainMenuModel(MainMenuFacts facts) {
    NSString *campaign = L10n(facts.completed ? @"menu.campaign_replay"
                              : facts.started ? @"menu.campaign_continue" : @"menu.campaign_start");
    NSString *mission = facts.missionTitle.length
        ? L10nFormat(@"menu.mission_line", (unsigned long)facts.mission + 1, facts.missionTitle.uppercaseString) : nil;
    NSMutableArray<MenuChoice *> *choices = [NSMutableArray arrayWithArray:@[
        [MenuChoice choice:@"campaign" title:campaign detail:mission],
        [MenuChoice choice:@"missions" title:L10n(@"menu.missions")],
    ]];
    [choices addObjectsFromArray:@[
        [MenuChoice choice:@"lan" title:L10n(facts.gameCenterMultiplayer ? @"menu.local_network" : @"menu.lan")],
        [MenuChoice choice:@"leaderboards" title:L10n(@"menu.leaderboards")
                    detail:L10nFormat(@"score.total", (unsigned long)facts.score)],
        [MenuChoice choice:@"options" title:L10n(@"menu.options")],
    ]];
    if (facts.canQuit) [choices addObject:[MenuChoice choice:@"quit" title:L10n(@"menu.quit")]];
    if (facts.hangar) [choices addObject:[MenuChoice choice:@"hangar" title:L10n(@"hangar.title")]];
    if (facts.gameCenterMultiplayer) [choices addObject:[MenuChoice choice:@"gamecenter" title:L10n(@"menu.game_center")]];
    if (facts.freeFlight) [choices addObject:[MenuChoice choice:@"free-flight" title:L10n(@"menu.free_flight")]];
    return [[MenuModel alloc] initWithTitle:L10n(@"menu.unit") hint:nil choices:choices];
}

MenuModel *FreeFlightMenuModel(NSArray<NSString *> *levels, NSArray<NSString *> *titles) {
    NSMutableArray<MenuChoice *> *choices = [NSMutableArray array];
    for (NSUInteger i = 0; i < MIN(levels.count, titles.count); i++)
        [choices addObject:[MenuChoice choice:levels[i] title:titles[i]]];
    [choices addObject:[MenuChoice choice:@"back" title:L10n(@"browser.back")]];
    return [[MenuModel alloc] initWithTitle:L10n(@"menu.free_flight") hint:nil choices:choices];
}

// MARK: - Lists

@implementation ListEntry
+ (instancetype)entry:(NSString *)title detail:(NSString *)detail {
    ListEntry *entry = [self new];
    entry->_title = [title copy] ?: @"";
    entry->_detail = detail.length ? [detail copy] : nil;
    return entry;
}
@end

@implementation ListModel
- (instancetype)initWithHeading:(NSString *)heading entries:(NSArray<ListEntry *> *)entries
                       selected:(NSUInteger)selected message:(NSString *)message {
    if ((self = [super init])) {
        _heading = heading.length ? [heading copy] : nil;
        _message = message.length ? [message copy] : nil;
        _entries = [entries copy] ?: @[];
        _selected = selected < _entries.count ? selected : NSNotFound;
    }
    return self;
}
@end

NSUInteger ListFirstVisible(NSUInteger selected, NSUInteger visible) {
    return visible && selected != NSNotFound && selected >= visible ? selected - visible + 1 : 0;
}

BrowserSelection BrowserSelectionMove(BrowserSelection selection, NSUInteger count, NSInteger step) {
    if (!count) return (BrowserSelection){ .create = YES };
    // The create slot sits after the last game, and the ring wraps through it.
    NSInteger slots = (NSInteger)count + 1;
    NSInteger slot = selection.create ? (NSInteger)count : (NSInteger)MIN(selection.index, count - 1);
    slot = ((slot + step) % slots + slots) % slots;
    return slot == (NSInteger)count ? (BrowserSelection){ .create = YES } : (BrowserSelection){ .index = (NSUInteger)slot };
}

ListEntry *ServerEntry(NSString *name, int players, int maxPlayers, NSString *mission, NSString *rules) {
    NSString *where = mission ? L10nExpand(mission) : L10n(@"browser.in_menus");
    return [ListEntry entry:L10nFormat(@"browser.row", @"", name ?: @"", players, maxPlayers)
                     detail:rules ? L10nFormat(@"browser.row_detail", where, rules) : where];
}

ListModel *ServerListModel(NSArray<ListEntry *> *servers, BrowserSelection selection, NSString *status) {
    if (!servers.count)
        return [[ListModel alloc] initWithHeading:nil entries:nil selected:NSNotFound
                                          message:status.length ? status : L10n(@"browser.searching")];
    return [[ListModel alloc] initWithHeading:status entries:servers
                                     selected:selection.create ? NSNotFound : selection.index message:nil];
}

static NSString *ArenaTitle(LANMatchSettings settings) {
    const LevelDef *arena = LevelNamed(settings.arena);
    return arena ? L10nExpand(arena->title) : L10n(@"browser.dogfight");
}

static NSString *ShipTitle(LANMatchSettings settings) {
    const ShipDef *ship = ShipDefNamed(settings.ship);
    return ship ? @(ship->displayName) : L10n(@"browser.default_ship");
}

ListModel *LobbyModel(NSArray<NSString *> *pilots, BOOL hosting, LANMatchSettings settings) {
    NSMutableArray<ListEntry *> *entries = [NSMutableArray arrayWithCapacity:pilots.count];
    for (NSString *pilot in pilots) [entries addObject:[ListEntry entry:pilot detail:nil]];
    NSString *match = L10nFormat(@"browser.row_detail", ArenaTitle(settings), ShipTitle(settings));
    // A match needs two pilots, and only the host starts it.
    BOOL waiting = pilots.count < 2 || !hosting;
    return [[ListModel alloc] initWithHeading:[NSString stringWithFormat:@"%@\n%@", match, LANMatchSummary(settings)]
                                      entries:entries selected:0
                                      message:waiting ? L10n(hosting ? @"browser.waiting" : @"browser.guest_waiting") : nil];
}

// MARK: - Campaign

// The functions below fill these in; everyone else reads them.
@interface MissionRow ()
@property (nonatomic, readwrite, copy) NSString *number, *title, *status, *friends;
@property (nonatomic, readwrite) NSUInteger stars;
@property (nonatomic, readwrite) BOOL open;
@end
@interface MissionListModel ()
@property (nonatomic, readwrite, copy) NSArray<MissionRow *> *rows;
@property (nonatomic, readwrite) NSUInteger selected;
@property (nonatomic, readwrite, copy) NSString *action;
@end
@interface MonitorModel ()
@property (nonatomic, readwrite, copy) NSString *title, *location, *channel, *counter, *schematic, *legend, *readout;
@end

@implementation MissionRow
@end
@implementation MissionListModel
@end

// "Wren, Tobin, Halcyon +2": the first few names, then how many more.
static NSString *FriendsLine(NSArray<NSString *> *names) {
    if (!names.count) return nil;
    NSUInteger shown = MIN(names.count, (NSUInteger)MissionFriendsShown);
    NSString *line = [[names subarrayWithRange:NSMakeRange(0, shown)] componentsJoinedByString:@", "];
    return names.count > shown ? [line stringByAppendingFormat:@" +%lu", (unsigned long)(names.count - shown)] : line;
}

MissionListModel *MissionListModelMake(NSArray<NSString *> *titles, NSArray<NSNumber *> *stars,
                                       NSUInteger unlocked, NSUInteger selected,
                                       NSArray<NSArray<NSString *> *> *friends) {
    NSMutableArray<MissionRow *> *rows = [NSMutableArray arrayWithCapacity:titles.count];
    for (NSUInteger i = 0; i < titles.count; i++) {
        MissionRow *row = [MissionRow new];
        row.open = i < unlocked;
        row.stars = i < stars.count ? MIN(stars[i].unsignedIntegerValue, (NSUInteger)3) : 0;
        row.number = [NSString stringWithFormat:@"%02lu", (unsigned long)i + 1];
        row.title = row.open ? titles[i].uppercaseString : L10n(@"missions.classified");
        row.status = L10n(!row.open ? @"missions.locked" : row.stars ? @"missions.completed" : @"missions.ready");
        row.friends = i < friends.count ? FriendsLine(friends[i]) : nil;
        [rows addObject:row];
    }
    MissionListModel *list = [MissionListModel new];
    list.rows = rows;
    list.selected = titles.count ? MIN(selected, titles.count - 1) : 0;
    list.action = list.selected < MIN(unlocked, titles.count) ? L10n(@"missions.briefing") : nil;
    return list;
}

NSUInteger ListStep(NSUInteger count, NSUInteger index, NSInteger step) {
    if (!count) return 0;
    return (NSUInteger)MAX(0, MIN((NSInteger)count - 1, (NSInteger)MIN(index, count - 1) + step));
}

CGFloat ScrollDeltaRevealing(CGRect item, CGRect viewport, CGFloat offset) {
    if (CGRectGetMinY(item) + offset < CGRectGetMinY(viewport)) return CGRectGetMinY(viewport) - CGRectGetMinY(item) - offset;
    if (CGRectGetMaxY(item) + offset > CGRectGetMaxY(viewport)) return CGRectGetMaxY(viewport) - CGRectGetMaxY(item) - offset;
    return 0;
}

@implementation MonitorModel
@end

MonitorModel *BriefingMonitorModel(MonitorFacts facts) {
    MonitorModel *monitor = [MonitorModel new];
    if (facts.titled)
        monitor.title = L10nFormat(@"briefing.title", (unsigned long)facts.mission + 1, facts.missionTitle.uppercaseString);
    monitor.location = facts.stardate.length ? L10nFormat(@"briefing.location", facts.location, facts.stardate) : [facts.location copy];
    monitor.channel = [facts.channel copy] ?: @"";
    monitor.counter = [NSString stringWithFormat:@"%02lu / %02lu", (unsigned long)facts.page + 1, (unsigned long)facts.pageCount];
    if (facts.schematicAsset.length && facts.subsystem.length) {
        monitor.schematic = [NSString stringWithFormat:@"Schematics/%@-%@", facts.schematicAsset, facts.subsystem];
        // A subsystem the catalog does not name shows as the level wrote it.
        NSString *key = [@"briefing.subsystem." stringByAppendingString:facts.subsystem.lowercaseString];
        NSString *name = L10n(key);
        monitor.legend = L10nFormat(@"briefing.target", [name isEqualToString:key] ? facts.subsystem.uppercaseString : name);
    }
    if (facts.readout.count)
        monitor.readout = [@"›  " stringByAppendingString:[facts.readout componentsJoinedByString:@"\n›  "]];
    return monitor;
}

// MARK: - Match setup

@implementation SettingRow
+ (instancetype)row:(NSString *)title value:(NSString *)value enabled:(BOOL)enabled {
    SettingRow *row = [self new];
    row->_title = [title copy];
    row->_value = [value copy];
    row->_enabled = enabled;
    return row;
}
@end

typedef NS_ENUM(NSUInteger, SetupRow) { SetupArena, SetupShip, SetupPilots, SetupKills, SetupDuration, SetupRespawn };

static NSArray<NSString *> *ArenaNames(void) {
    NSMutableArray<NSString *> *arenas = [NSMutableArray array];
    for (NSString *name in LevelNames()) if (LevelNamed(name)->rules.deathmatch) [arenas addObject:name];
    return arenas;
}

NSArray<SettingRow *> *LANSetupRows(LANMatchSettings settings) {
    return @[
        [SettingRow row:L10n(@"browser.arena") value:ArenaTitle(settings) enabled:ArenaNames().count > 1],
        [SettingRow row:L10n(@"browser.ship") value:ShipTitle(settings) enabled:YES],
        [SettingRow row:L10n(@"browser.pilots") value:@(settings.maxPilots).stringValue enabled:YES],
        [SettingRow row:L10n(@"browser.kill_limit") value:@(settings.fragLimit).stringValue enabled:YES],
        [SettingRow row:L10n(@"browser.duration") value:L10nFormat(@"browser.minutes", (int)(settings.matchSeconds / 60)) enabled:YES],
        [SettingRow row:L10n(@"browser.respawn") value:L10nFormat(@"browser.seconds", (int)settings.respawnSeconds) enabled:YES],
    ];
}

static NSString *NextName(NSArray<NSString *> *names, NSString *current, NSInteger direction) {
    if (!names.count) return current;
    NSUInteger i = [names indexOfObject:current ?: @""];
    return names[i == NSNotFound ? 0 : (NSUInteger)(((NSInteger)i + direction) % (NSInteger)names.count + (NSInteger)names.count) % names.count];
}

// The neighbouring step; a value between two steps (an arena's own default) moves to the nearer one that way.
static float NextStep(const float *steps, NSInteger count, float current, NSInteger direction) {
    for (NSInteger n = 0; n < count; n++) {
        NSInteger i = direction > 0 ? n : count - 1 - n;
        if (direction > 0 ? steps[i] > current : steps[i] < current) return steps[i];
    }
    return direction > 0 ? steps[0] : steps[count - 1];
}

LANMatchSettings LANMatchSettingsStep(LANMatchSettings settings, NSUInteger row, NSInteger direction) {
    static const float pilots[] = { 2, 4, 6, 8 }, kills[] = { 5, 10, 15, 20, 30, 50 };
    static const float seconds[] = { 180, 300, 600, 900, 1200 }, respawn[] = { 1, 3, 5, 10 };
    direction = direction < 0 ? -1 : 1;
    switch ((SetupRow)row) {
        case SetupArena: settings.arena = NextName(ArenaNames(), settings.arena, direction); break;
        // The empty name is the arena's own ship.
        case SetupShip: settings.ship = NextName([@[@""] arrayByAddingObjectsFromArray:ShipDefNames()], settings.ship, direction); break;
        case SetupPilots: settings.maxPilots = (int)NextStep(pilots, 4, settings.maxPilots, direction); break;
        case SetupKills: settings.fragLimit = (int)NextStep(kills, 6, settings.fragLimit, direction); break;
        case SetupDuration: settings.matchSeconds = NextStep(seconds, 5, settings.matchSeconds, direction); break;
        case SetupRespawn: settings.respawnSeconds = NextStep(respawn, 4, settings.respawnSeconds, direction); break;
    }
    return settings;
}

// MARK: - Reports

@implementation ReportBlock
+ (instancetype)blockOfKind:(ReportBlockKind)kind text:(NSString *)text tone:(ReportTone)tone {
    ReportBlock *block = [self new];
    block->_kind = kind;
    block->_text = [text copy] ?: @"";
    block->_tone = tone;
    block->_items = @[];
    block->_header = @[];
    block->_rows = @[];
    block->_highlightedRow = NSNotFound;
    return block;
}
+ (instancetype)headline:(NSString *)text tone:(ReportTone)tone {
    return [self blockOfKind:ReportHeadline text:text tone:tone];
}
+ (instancetype)rating:(NSUInteger)stars {
    ReportBlock *block = [self blockOfKind:ReportRating text:nil tone:ReportToneEmphasis];
    block->_stars = MIN(stars, (NSUInteger)3);
    return block;
}
+ (instancetype)scoreTotal:(NSUInteger)total earned:(NSUInteger)earned {
    ReportBlock *block = [self blockOfKind:ReportScore text:nil tone:ReportToneEmphasis];
    block->_total = total;
    block->_earned = earned;
    return block;
}
+ (instancetype)note:(NSString *)text { return [self blockOfKind:ReportNote text:text tone:ReportTonePlain]; }
+ (instancetype)text:(NSString *)text { return [self blockOfKind:ReportText text:text tone:ReportTonePlain]; }
+ (instancetype)checklist:(NSString *)title items:(NSArray<ObjectiveReadout *> *)items {
    ReportBlock *block = [self blockOfKind:ReportChecklist text:title tone:ReportTonePlain];
    block->_items = [items copy] ?: @[];
    return block;
}
+ (instancetype)table:(NSArray<NSString *> *)header rows:(NSArray<NSArray<NSString *> *> *)rows
          highlighted:(NSUInteger)row {
    ReportBlock *block = [self blockOfKind:ReportTable text:nil tone:ReportTonePlain];
    block->_header = [header copy] ?: @[];
    block->_rows = [rows copy] ?: @[];
    block->_highlightedRow = row < rows.count ? row : NSNotFound;
    return block;
}
@end

@implementation ReportModel
- (instancetype)initWithBlocks:(NSArray<ReportBlock *> *)blocks {
    if ((self = [super init])) _blocks = [blocks copy] ?: @[];
    return self;
}
- (ReportBlock *)firstBlockOfKind:(ReportBlockKind)kind {
    for (ReportBlock *block in _blocks) if (block.kind == kind) return block;
    return nil;
}
@end

ReportModel *DebriefReport(DebriefFacts facts) {
    NSMutableArray<ReportBlock *> *blocks = [NSMutableArray array];
    [blocks addObject:[ReportBlock headline:L10n(facts.success ? @"debrief.complete" : @"debrief.failed")
                                       tone:facts.success ? ReportTonePlain : ReportToneDanger]];
    // A failed mission earns nothing, so it shows neither stars nor score.
    if (facts.success) {
        [blocks addObject:[ReportBlock rating:facts.stars]];
        [blocks addObject:[ReportBlock scoreTotal:facts.total earned:facts.earned]];
        if (facts.credits) [blocks addObject:[ReportBlock note:L10nFormat(@"hangar.reward", (unsigned long)facts.credits)]];
    }
    if (facts.inviteRetry && !facts.success)
        [blocks addObject:[ReportBlock text:L10nFormat(@"invite.retry_note", InviteRetryTorpedoes)]];
    if (facts.summary.length) [blocks addObject:[ReportBlock text:facts.summary]];
    if (facts.results.count) [blocks addObject:[ReportBlock checklist:L10n(@"debrief.objectives") items:facts.results]];
    return [[ReportModel alloc] initWithBlocks:blocks];
}

ReportModel *CampaignEndReport(NSUInteger stars, NSUInteger possible, NSUInteger total) {
    return [[ReportModel alloc] initWithBlocks:@[
        [ReportBlock headline:L10n(@"debrief.to_be_continued") tone:ReportToneEmphasis],
        [ReportBlock note:L10n(@"debrief.more_to_come")],
        [ReportBlock note:L10nFormat(@"debrief.campaign_stars", (unsigned long)stars, (unsigned long)possible)],
        [ReportBlock scoreTotal:total earned:0],
    ]];
}

ReportModel *MatchReport(LANMatchResult result, NSUInteger total, NSUInteger earned) {
    // Alone in the arena there is no placing to announce.
    NSString *outcome = L10n(@"browser.results");
    if (result.pilots.count > 1) {
        NSUInteger rank = LANMatchRank(result, result.localIndex);
        if (rank == 1) outcome = L10n(LANMatchHasWinner(result) ? @"match.win" : @"match.draw");
        else outcome = L10nFormat(@"match.place", (unsigned long)rank);
    }
    NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray arrayWithCapacity:result.pilots.count];
    for (NSUInteger i = 0; i < result.pilots.count; i++) {
        LANPilotScore score = result.scores[i];
        [rows addObject:@[@(LANMatchRank(result, i)).stringValue, result.pilots[i],
                          @(score.kills).stringValue, @(score.deaths).stringValue]];
    }
    return [[ReportModel alloc] initWithBlocks:@[
        [ReportBlock headline:outcome tone:ReportTonePlain],
        [ReportBlock scoreTotal:total earned:earned],
        [ReportBlock table:@[@"#", L10n(@"net.default_pilot"), L10n(@"match.kills"), L10n(@"match.deaths")]
                      rows:rows highlighted:result.localIndex],
    ]];
}

@implementation HangarItemCopy
- (instancetype)initWithStatus:(NSString *)status action:(NSString *)action {
    if ((self = [super init])) {
        _status = [status copy];
        _action = [action copy];
    }
    return self;
}
@end

HangarItemCopy *HangarItemText(const ShopItem *item, BOOL owned, BOOL equipped, BOOL unlocked) {
    NSString *status = equipped ? L10n(@"hangar.fitted") : owned ? L10n(@"hangar.owned") :
        unlocked ? nil : L10nFormat(@"hangar.locked", item->unlock);
    NSString *action = L10n(!owned && item->price ? @"hangar.buy_equip" :
        equipped ? (item->choice ? @"hangar.fitted" : @"hangar.unequip") : @"hangar.equip");
    return [[HangarItemCopy alloc] initWithStatus:status action:action];
}

CGFloat HorizontalScrollRubberBand(CGFloat offset, CGFloat limit, CGFloat viewport) {
    CGFloat edge = MAX(0, MIN(limit, offset));
    CGFloat excess = offset - edge;
    if (viewport <= 0) return edge;
    // Resistance grows as the finger pulls farther past the content.
    return edge + excess * 0.55 / (1 + 0.55 * fabs(excess) / viewport);
}

HorizontalScrollMotion HorizontalScrollStep(HorizontalScrollMotion motion, CGFloat limit, NSTimeInterval elapsed) {
    if (elapsed <= 0) return motion;
    CGFloat edge = MAX(0, MIN(limit, motion.offset));
    BOOL atOutwardEdge = (motion.offset <= 0 && motion.velocity < 0) ||
                         (motion.offset >= limit && motion.velocity > 0);
    if (motion.offset != edge || atOutwardEdge) {
        // A critically damped spring returns the content to the edge without oscillating.
        const CGFloat spring = 16;
        CGFloat distance = motion.offset - edge;
        CGFloat tangent = motion.velocity + spring * distance;
        CGFloat decay = exp(-spring * elapsed);
        CGFloat next = (distance + tangent * elapsed) * decay;
        CGFloat velocity = (motion.velocity - spring * tangent * elapsed) * decay;
        if ((distance && distance * next <= 0) || (fabs(next) < 0.4 && fabs(velocity) < 5))
            return (HorizontalScrollMotion){ .offset = edge };
        return (HorizontalScrollMotion){ edge + next, velocity };
    }
    if (fabs(motion.velocity) < 5) return (HorizontalScrollMotion){ .offset = motion.offset };
    // Match the normal iOS scroll deceleration rate, applied per millisecond.
    const CGFloat friction = -1000 * log(0.998);
    CGFloat decay = exp(-friction * elapsed);
    return (HorizontalScrollMotion){ motion.offset + motion.velocity * (1 - decay) / friction,
                                    motion.velocity * decay };
}

HangarGunReadout HangarGunStats(const ShopItem *item, const ShipDef *ship) {
    if (!ship || !item->parameters[@"gunDamage"]) return (HangarGunReadout){};
    CampaignHangarEffects effects = CampaignHangarItemEffects(item);
    ShipGun gun = CampaignHangarGun(ship->gun, effects);
    float rate = gun.interval > 0 ? 1.0f / gun.interval : 0;
    return (HangarGunReadout){ .damageBonus = (effects.gunDamage - 1) * 100, .fireRate = rate,
                              .energyPerSecond = gun.energy * rate * 100, .range = gun.speed * gun.life };
}

NSString *HangarEquipmentDetail(const ShopItem *item) {
    NSDictionary<NSString *, NSNumber *> *stats = item->parameters;
    if ([item->slot isEqualToString:@"primary"])
        return L10nFormat(@"hangar.weapon_detail", (int)lroundf((stats[@"gunDamage"].floatValue - 1) * 100));
    if ([item->slot isEqualToString:@"secondary"])
        return L10nFormat(@"hangar.missiles_detail", stats[@"secondaryRounds"].intValue,
                          (int)lroundf((stats[@"secondaryDamage"].floatValue - 1) * 100));
    if ([item->slot isEqualToString:@"boost"])
        return L10nFormat(@"hangar.engine_detail", (int)lroundf((stats[@"boostRecharge"].floatValue - 1) * 100));
    if ([item->slot isEqualToString:@"shield"])
        return L10nFormat(@"hangar.shield_detail", [NSNumberFormatter localizedStringFromNumber:stats[@"shield"]
                                                                                   numberStyle:NSNumberFormatterDecimalStyle]);
    return L10nExpand(item->detail);
}

NSArray<NSString *> *HangarShipStats(const ShipDef *ship, const ShipDef *equipped) {
    if (!ship) return @[];
    BOOL compare = equipped && equipped != ship;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (compare) [lines addObject:L10nFormat(@"hangar.compare", L10nExpand(@(equipped->displayName)))];
    NSString *speed = [L10nFormat(@"hud.speed", (int)lroundf(ship->params.maxSpeed))
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSInteger speedDelta = compare ? lroundf(ship->params.maxSpeed - equipped->params.maxSpeed) : 0;
    if (speedDelta) speed = [speed stringByAppendingFormat:@" (%+ld)", (long)speedDelta];
    [lines addObject:[NSString stringWithFormat:@"%@   %@", L10n(@"cockpit.speed"), speed]];
    const float values[] = { ship->hull, ship->shield };
    const float baseline[] = { compare ? equipped->hull : ship->hull, compare ? equipped->shield : ship->shield };
    NSArray<NSString *> *names = @[L10n(@"hud.hull"), L10n(@"hud.shield")];
    for (NSUInteger i = 0; i < names.count; i++) {
        float delta = values[i] - baseline[i];
        NSString *value = [NSString localizedStringWithFormat:@"%.2f", values[i]];
        if (fabsf(delta) >= 0.005f) value = [value stringByAppendingString:[NSString localizedStringWithFormat:@" (%+.2f)", delta]];
        [lines addObject:[NSString stringWithFormat:@"%@   %@", names[i], value]];
    }
    return lines;
}

NSString *HangarCredits(NSInteger amount) {
    return [@"₵" stringByAppendingString:[NSNumberFormatter localizedStringFromNumber:@(amount)
                                                                         numberStyle:NSNumberFormatterDecimalStyle]];
}

@interface HangarCardReadout ()
+ (instancetype)label:(NSString *)label value:(NSString *)value;
@end

@implementation HangarCardReadout
+ (instancetype)label:(NSString *)label value:(NSString *)value {
    HangarCardReadout *row = [self new];
    row->_label = [label copy];
    row->_value = [value copy];
    return row;
}
@end

@interface HangarCardItem ()
+ (instancetype)item:(const ShopItem *)item ship:(const ShipDef *)ship facts:(HangarCardFacts)facts message:(NSString *)message;
@end

@implementation HangarCardItem
+ (instancetype)item:(const ShopItem *)item ship:(const ShipDef *)ship facts:(HangarCardFacts)facts message:(NSString *)message {
    HangarCardItem *card = [self new];
    card->_identifier = item->identifier;
    card->_artCell = item->artCell;
    card->_art = item->art;
    card->_title = L10nExpand(item->title);
    HangarItemCopy *copy = HangarItemText(item, facts.owned, facts.equipped, facts.unlocked);
    card->_equipped = facts.equipped;
    card->_insufficientFunds = !facts.owned && item->price > facts.balance;
    if (!facts.equipped) card->_badgeText = facts.owned ? copy.status : item->price ? HangarCredits(item->price) : nil;
    HangarGunReadout gun = HangarGunStats(item, ship);
    if (gun.fireRate > 0) {
        NSString *rate = [NSString localizedStringWithFormat:@"%.1f", gun.fireRate];
        NSString *energy = [NSString localizedStringWithFormat:@"%.0f", gun.energyPerSecond];
        card->_readouts = @[
            [HangarCardReadout label:L10n(@"hangar.damage_buff") value:[NSString localizedStringWithFormat:@"%+.0f%%", gun.damageBonus]],
            [HangarCardReadout label:L10n(@"hangar.fire_rate") value:L10nFormat(@"hangar.rounds_per_second", rate)],
            [HangarCardReadout label:L10n(@"hangar.energy_use") value:L10nFormat(@"hangar.energy_per_second", energy)],
            [HangarCardReadout label:L10n(@"hangar.range") value:L10nFormat(@"units.m_short", (int)lroundf(gun.range))],
        ];
    } else {
        card->_stats = HangarShipStats(item->choice ? ShipDefNamed(item->choice) : NULL, NULL);
        card->_detail = HangarEquipmentDetail(item);
    }
    if (message.length) {
        card->_note = [message copy];
        card->_warning = YES;
    } else if (!facts.unlocked) card->_note = copy.status;
    else if (card.insufficientFunds)
        card->_note = L10nFormat(@"hangar.insufficient", HangarCredits(item->price - facts.balance));
    return card;
}
@end

@interface HangarShelfSection ()
- (instancetype)initWithIdentifier:(NSString *)identifier items:(NSArray<HangarCardItem *> *)items;
@end

@implementation HangarShelfSection
- (instancetype)initWithIdentifier:(NSString *)identifier items:(NSArray<HangarCardItem *> *)items {
    if ((self = [super init])) {
        _identifier = [identifier copy];
        _title = L10nExpand(identifier);
        _items = [items copy];
    }
    return self;
}
@end

@interface HangarShelfModel ()
- (instancetype)initWithSections:(NSArray<HangarShelfSection *> *)sections selectedIdentifier:(int)selectedIdentifier;
@end

@implementation HangarShelfModel
- (instancetype)initWithSections:(NSArray<HangarShelfSection *> *)sections selectedIdentifier:(int)selectedIdentifier {
    if ((self = [super init])) {
        _sections = [sections copy];
        _selectedSection = NSNotFound;
        _selectedIdentifier = -1;
        for (NSUInteger i = 0; i < _sections.count; i++) {
            for (HangarCardItem *item in _sections[i].items) {
                if (item.identifier == selectedIdentifier) {
                    _selectedSection = i;
                    _selectedIdentifier = selectedIdentifier;
                    return self;
                }
            }
        }
        if (_sections.count) {
            _selectedSection = 0;
            _selectedIdentifier = _sections.firstObject.items.firstObject.identifier;
        }
    }
    return self;
}
@end

HangarShelfModel *HangarShelfModelMake(const ShopCatalog *catalog, const ShipDef *ship, int selectedIdentifier,
                                      NSString *message, HangarCardFacts (^facts)(const ShopItem *item)) {
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<HangarCardItem *> *> *groups = [NSMutableDictionary dictionary];
    for (int i = 0; catalog && i < catalog->count; i++) {
        const ShopItem *item = &catalog->items[i];
        NSString *category = item->category ?: @"";
        if (!groups[category]) {
            [order addObject:category];
            groups[category] = [NSMutableArray array];
        }
        [groups[category] addObject:[HangarCardItem item:item ship:ship facts:facts(item)
                                               message:item->identifier == selectedIdentifier ? message : nil]];
    }
    NSMutableArray<HangarShelfSection *> *sections = [NSMutableArray arrayWithCapacity:order.count];
    for (NSString *category in order)
        [sections addObject:[[HangarShelfSection alloc] initWithIdentifier:category items:groups[category]]];
    return [[HangarShelfModel alloc] initWithSections:sections selectedIdentifier:selectedIdentifier];
}
