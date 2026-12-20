#import "CampaignScreens.h"
#import "Story.h"
#import "Net.h"
#import "Shared.h"
#import "Common.h"
#import "Shop.h"
#import <stdatomic.h>

typedef NS_ENUM(NSInteger, FrontScreen) { FrontScreenMainMenu, FrontScreenCampaign, FrontScreenBrowser, FrontScreenLAN, FrontScreenHangar };

@interface FrontEnd : NSObject <UIExport>
- (instancetype)initWithSize:(CGSize)size services:(id<UIImport>)services input:(Input *)input;
@end

id<UIExport> GetUIAPI(int version, id<UIImport> services, CGSize size, Input *input) {
    if (version != UI_API_VERSION) return nil;
    return [[FrontEnd alloc] initWithSize:size services:services input:input];
}

@implementation FrontEnd {
    Loading *_loading;
    PauseMenu *_pause;
    __weak id<UIImport> _services;
    MainMenu *_mainMenu;
    Briefing *_briefing;
    HangarScene *_hangar;
    BOOL _hangarAfterDebrief, _campaignHangar;
    // The rating sheet a first finish has earned: missions finished, and when
    // the screen after the debrief has stood long enough to show it.
    struct { NSInteger missions; double at; } _rating;
    ServerBrowser *_browser;
    LANBrowser *_lan;
    LANGame *_lanGame;
    NSString *_browserStatus;
    FrontScreen _screen, _browserReturn;
    LANServer *_joinedGame;
    double _lastJoinedQuery;
    NSUInteger _progressRevision;
    atomic_int _retryShare;   // 0 idle, 1 awaiting UIKit, 2 completed, 3 cancelled
    BOOL _gameCenterResults;
}

- (instancetype)initWithSize:(CGSize)size services:(id<UIImport>)services input:(Input *)input {
    if ((self = [super init])) {
        _services = services;
        atomic_init(&_retryShare, 0);
        _mainMenu = [[MainMenu alloc] initWithSize:size];
        _pause = [[PauseMenu alloc] initWithSize:size];
        _loading = [[Loading alloc] initWithSize:size];
        _mainMenu.input = _pause.input = _loading.input = input;
        [_loading showTitle:L10n(@"game.title") kicker:L10n(@"game.kicker") detail:L10n(@"game.unit")];
        _briefing = [[Briefing alloc] initWithSize:size];
        _hangar = [[HangarScene alloc] initWithSize:size];
        _browser = [[ServerBrowser alloc] initWithSize:size];
        _lanGame = [[LANGame alloc] initWithSize:size];
#if TARGET_OS_IOS
        if ([FSGame() isEqualToString:@"KestrelFrontier"]) {
            __weak id<UIImport> shareService = services;
            _lanGame.invitePilot = ^{ [shareService shareInviteForRetry:NO completion:nil]; };
        }
#endif
        _screen = FrontScreenMainMenu;
    }
    return self;
}

- (NSUInteger)levelCount { return CampaignMissions().count; }
- (SKScene<UILoading> *)loadingScreen { return _loading; }
- (SKScene *)pauseScreenRemote:(BOOL)remote freeFlight:(BOOL)freeFlight {
    [_pause showRemote:remote freeFlight:freeFlight];
    return _pause;
}
- (PauseCommand)pauseFrame:(InputAction)actions { return [_pause handle:actions]; }

- (SKScene *)currentScreen {
    switch (_screen) {
        case FrontScreenMainMenu: return _mainMenu;
        case FrontScreenCampaign: return _briefing;
        case FrontScreenBrowser: return _browser;
        case FrontScreenLAN: return _lanGame;
        case FrontScreenHangar: return _hangar;
    }
    return _mainMenu;
}

- (void)present:(FrontScreen)screen {
    _screen = screen;
    [_services present:self.currentScreen];
}

#pragma mark - Campaign record

// Where "campaign" picks up: the newest open mission, or the first once the
// campaign is complete.
- (NSUInteger)campaignEntry {
    return ProgressCampaignCompleted() ? 0 : ProgressUnlockedCount() - 1;
}

- (MainMenuFacts)mainMenuFacts {
    NSUInteger index = [self campaignEntry];
    return (MainMenuFacts){
        .mission = index, .missionTitle = CampaignMissionAt(index).title, .score = ProgressPilotScore(),
        .started = ProgressHasStarted() || index > 0, .completed = ProgressCampaignCompleted(),
        .gameCenterMultiplayer = [_services hasGameCenterMultiplayer], .hangar = ShopCatalogCurrent() != NULL,
        .freeFlight = FreeFlightLevels().count > 0,
    };
}

- (void)prepareMainMenu {
    [_mainMenu showFacts:[self mainMenuFacts]];
    [_services startGameCenter];
}

- (void)prepareAfterBoot {
    _screen = FrontScreenMainMenu;
    _progressRevision = ProgressRevision();
    [self prepareMainMenu];
    [_briefing showListSelecting:ProgressUnlockedCount() - 1];
}

#pragma mark - Showing screens

- (void)stopBrowsing { [_lan stop]; _lan = nil; }

- (void)showMainMenu {
    [self stopBrowsing];
    [self prepareMainMenu];
    [self present:FrontScreenMainMenu];
}

- (void)showFreeFlights {
    NSArray<NSString *> *levels = FreeFlightLevels();
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithCapacity:levels.count];
    for (NSString *name in levels) [titles addObject:L10nExpand(LevelNamed(name)->title) ?: name];
    [_mainMenu showFreeFlights:FreeFlightMenuModel(levels, titles)];
}

- (void)showHangarAfterDebrief:(BOOL)afterDebrief {
    _hangarAfterDebrief = afterDebrief;
    __weak id<UIImport> services = _services;
    _hangar.buyCredits = nil;
    if ([_services hasHangarCreditPack]) {
        _hangar.buyCredits = ^(void (^completion)(NSInteger)) { [services buyHangarCredits:completion]; };
        __weak HangarScene *scene = _hangar;
        [_services fetchHangarCreditPrice:^(NSString *price) { [scene creditPackPriceReceived:price]; }];
    }
    [_hangar showWithContinuation:afterDebrief ? [_briefing debriefContinuation] : nil];
    [self present:FrontScreenHangar];
}

- (void)hangarFrame:(InputAction)actions {
    InputAction command = [_hangar handle:actions];
    if (_hangarAfterDebrief && command) {
        if (command == InputActionConfirm) [_briefing finishDebrief];
        [self present:FrontScreenCampaign];
    } else if (command == InputActionBack) [self showMainMenu];
    [_services drawMenuBackdrop];
}

- (void)showMissionsSelecting:(NSUInteger)index {
    [_briefing showListSelecting:index];
    [self present:FrontScreenCampaign];
}

- (void)showBriefing:(NSUInteger)index page:(NSUInteger)page {
    [_briefing showBriefing:index page:page];
    [self present:FrontScreenCampaign];
}

- (void)showBrowser {
    if (_screen != FrontScreenBrowser) _browserReturn = _screen;
    if (!_lan) _lan = [_services makeLANBrowser];
    NSString *server = _services.connectedServer;
    if (server && ![_joinedGame.address.string isEqualToString:server]) {
        _joinedGame=[LANServer new]; _joinedGame.address=[NetAddress addressWithString:server port:PORT_SERVER];
        _joinedGame.settings=LANMatchSettingsDefault(); _lastJoinedQuery=-100;
    }
    [self setBrowserStatus:server ? L10nFormat(@"browser.connected", server) : @""];
    [self present:FrontScreenBrowser];
}

- (void)showMatchResults:(LANMatchResult)result arena:(NSString *)arena hosting:(BOOL)hosting gameCenter:(BOOL)gameCenter {
    _gameCenterResults = gameCenter;
    NSUInteger points = ProgressRecordMatch(arena, result);
    [_lanGame showResults:result arena:arena points:points hosting:hosting gameCenter:gameCenter];
    [self present:FrontScreenLAN];
}
- (void)showLANHost { [_lanGame showPilots:_services.hostedPilots]; [self present:FrontScreenLAN]; }

- (void)setBrowserStatus:(NSString *)status { _browserStatus = [status copy]; [_browser setStatus:status]; }

#pragma mark - Levels

- (void)loadMatch:(LANMatchSettings)settings gameCenter:(BOOL)gameCenter {
    [_loading showTitle:L10n(@"browser.dogfight") kicker:L10n(gameCenter ? @"menu.game_center" : @"browser.kicker")
                 detail:LANMatchSummary(settings)];
}

- (void)loadLevel:(NSUInteger)index freeFlight:(NSString *)level {
    if (level) {
        [_loading showTitle:L10nExpand(LevelNamed(level)->title) kicker:L10n(@"menu.free_flight") detail:nil];
        return;
    }
    CampaignMission *mission = CampaignMissionAt(index);
    MissionBriefing *b = mission.briefing;
    NSString *detail = b.stardate ? L10nFormat(@"loading.location_stardate", b.location ?: @"", b.stardate) : b.location;
    [_loading showTitle:mission.title kicker:L10nFormat(@"loading.mission_kicker", (unsigned long)index + 1) detail:detail];
}

- (NSString *)bannerForLevel:(NSUInteger)index { return CampaignMissionAt(index).title.uppercaseString; }

- (void)levelStarted:(NSUInteger)index remote:(BOOL)remote {
    if (!remote) ProgressMarkStarted();
}

- (void)flightStarted {
    _rating.missions = 0;   // on to the next sortie: another finish will ask
    [_briefing unload];
    [_mainMenu unload];
}

static NSString *InviteRetryKey(NSUInteger index) {
    return [@"SFInviteRetry." stringByAppendingString:CampaignLevelName(index)];
}

- (void)beginRetryShare {
    if (atomic_load(&_retryShare)) return;
    atomic_store(&_retryShare, 1);
    __weak FrontEnd *owner = self;
    [_services shareInviteForRetry:YES completion:^(BOOL shared) {
        FrontEnd *front = owner;
        if (front) atomic_store(&front->_retryShare, shared ? 2 : 3);
    }];
}

- (void)levelEnded:(NSUInteger)index success:(BOOL)success results:(NSArray<NSString *> *)results remote:(BOOL)remote outOfAmmo:(BOOL)outOfAmmo {
    NSArray<ObjectiveReadout *> *objectives = MissionResultReadouts(results);
    NSUInteger stars = success ? ProgressResultStars(objectives) : 0, points = 0, credits = 0;
    BOOL finale = success && !remote && index < CampaignMissions().count && index + 1 == CampaignMissions().count;
    BOOL first = success && !remote && ProgressBestStars(index) == 0;
    const ShopCatalog *catalog = ShopCatalogCurrent();
    _campaignHangar = success && !remote && catalog;
    if (success && !remote) {
        points = ProgressRecordResult(index, stars);
        if (catalog) credits = [ShopWallet.current recordMission:CampaignLevelName(index) stars:stars catalog:catalog];
    }
    NSInteger finished = (NSInteger)index + 1;
    _rating.missions = first && RatingDue(RatingRecordLoad(), finished, RatingToday()) ? finished : 0;
    _rating.at = 0;
    _briefing.inviteRetry = nil;
#if TARGET_OS_IOS
    if (!success && !remote && outOfAmmo && [FSGame() isEqualToString:@"KestrelFrontier"] &&
        ![NSUserDefaults.standardUserDefaults boolForKey:InviteRetryKey(index)]) {
        __weak FrontEnd *owner = self;
        _briefing.inviteRetry = ^{ [owner beginRetryShare]; };
    }
#endif
    [_briefing showDebrief:index success:success results:objectives stars:stars points:points credits:credits campaignFinale:finale hangar:_campaignHangar];
    [self present:FrontScreenCampaign];
}

- (void)levelLeft:(NSUInteger)index { [self showMissionsSelecting:index]; }

#pragma mark - Frame

// The rating sheet waits for the pilot to read the debrief and move on, then
// for the next screen to stand a moment: it never covers the results.
- (void)rateAfterDebrief {
    if (!_rating.missions || _screen == FrontScreenHangar || (_screen == FrontScreenCampaign && _briefing.showingDebrief)) return;
    if (!_rating.at) { _rating.at = _services.time + 1.0; return; }
    if (_services.time < _rating.at) return;
    if ([_services requestRating]) RatingRecordAsked(_rating.missions);
    _rating.missions = 0;
}

- (void)frame:(InputAction)actions {
    NSUInteger revision = ProgressRevision();
    if (_progressRevision != revision) {
        _progressRevision = revision;
        if (_screen == FrontScreenMainMenu) [_mainMenu refreshFacts:[self mainMenuFacts]];
        else if (_screen == FrontScreenCampaign) [_briefing refreshProgress];
        else if (_screen == FrontScreenLAN) [_lanGame refreshProgress];
    }
    [_briefing showFriends:_services.missionFriends];
    [self rateAfterDebrief];
    switch (_screen) {
        case FrontScreenMainMenu: [self mainMenuFrame:actions]; break;
        case FrontScreenCampaign: [self campaignFrame:actions]; break;
        case FrontScreenBrowser: [self browserFrame:actions]; break;
        case FrontScreenLAN: [self lanFrame:actions]; break;
        case FrontScreenHangar: [self hangarFrame:actions]; break;
    }
}

- (void)mainMenuFrame:(InputAction)actions {
    switch ([_mainMenu handle:actions]) {
        case MainMenuCommandCampaign:
            [self showBriefing:[self campaignEntry] page:0];
            break;
        case MainMenuCommandHangar:
            [self showHangarAfterDebrief:NO];
            break;
        case MainMenuCommandMissions:
            [self showMissionsSelecting:ProgressUnlockedCount() - 1];
            break;
        case MainMenuCommandFreeFlight:
            [self showFreeFlights];
            break;
        case MainMenuCommandLaunchFreeFlight:
            [_services startFreeFlight:_mainMenu.selectedFreeFlight];
            break;
        case MainMenuCommandMultiplayer:
            [self showBrowser];
            break;
        case MainMenuCommandGameCenter:
            [_services showGameCenterMatchmaker];
            break;
        case MainMenuCommandLeaderboards:
            [_services showLeaderboards];
            break;
        case MainMenuCommandQuit:
#if TARGET_OS_OSX
            [_services quitAfter:[_mainMenu motionPowerDown]];
#endif
            break;
        case MainMenuCommandNone:
            break;
    }
}

- (void)campaignFrame:(InputAction)actions {
    [_briefing tick:_services.time];
    int sharing = atomic_load(&_retryShare);
    if (sharing) {
        if (sharing != 1) {
            atomic_store(&_retryShare, 0);
            if (sharing == 2) [_briefing showRetryBriefing:_briefing.selectedIndex];
        }
        [_services drawMenuBackdrop];
        return;
    }
    switch ([_briefing handle:actions]) {
        case BriefingCommandLaunch: {
            NSUInteger index = _briefing.selectedIndex;
            if (![_services allowCampaignMission:index]) break;
            int bonus = _briefing.bonusTorpedoes;
            if (bonus) [NSUserDefaults.standardUserDefaults setBool:YES forKey:InviteRetryKey(index)];
            [_services startLevel:index bonusTorpedoes:bonus];
            return;
        }
        case BriefingCommandMainMenu: [self showMainMenu]; return;
        case BriefingCommandFinishDebrief:
            if (_campaignHangar) [self showHangarAfterDebrief:YES];
            else [_briefing finishDebrief];
            break;
        case BriefingCommandNone: break;
    }
    [_services drawMenuBackdrop];
}

- (void)browserFrame:(InputAction)actions {
    [_lan poll];
    if (_joinedGame && _services.connectedServer && _services.time-_lastJoinedQuery>=2) {
        _lastJoinedQuery=_services.time; [_lan query:_joinedGame.address];
    }
    NSMutableArray *list = [NSMutableArray array];
    for (LANServer *s in _lan.servers) if (![_services isOwnServer:s]) [list addObject:s];
    [_browser showServers:list];
    if (_joinedGame && _services.waitingForLANMatch) {
        for (LANServer *server in list) if ([server.address isEqual:_joinedGame.address]) _joinedGame=server;
        [_lanGame showGuestLobby:_joinedGame]; [self present:FrontScreenLAN]; return;
    }
    NSString *diagnostic = @"";
    if (_lan.socketFailed) diagnostic = L10n(@"browser.socket_failed");
    else if (_lan.accessDenied) diagnostic = L10n(@"browser.permission");
    else if (_lan.searchError) diagnostic = L10nFormat(@"browser.search_failed", @(_lan.searchError.code));
    else if (!list.count && _lan.resolutionError) diagnostic = L10nFormat(@"browser.resolve_failed", @(_lan.resolutionError.code));
    else if (!list.count && _lan.hostUnreachable) diagnostic = L10n(@"browser.unreachable");
    else if (!list.count) diagnostic = L10n(@"browser.network_help");
    [_browser setStatus:_browserStatus.length ? _browserStatus : diagnostic];
    switch ([_browser handle:actions]) {
        case BrowserCommandJoin: _joinedGame=_browser.selected; [_services joinServer:_joinedGame.address]; break;
        case BrowserCommandCreate:
            [_services cancelJoin];
            [_lanGame showSetup];
            [self present:FrontScreenLAN];
            break;
        case BrowserCommandBack:
            [_services cancelJoin];
            [self stopBrowsing];
            if (_browserReturn == FrontScreenMainMenu) [self showMainMenu];
            else [self present:_browserReturn];
            break;
        default: break;
    }
    [_services drawMenuBackdrop];
}

- (void)lanFrame:(InputAction)actions {
    if (_lanGame.stage == LANGameResults && _gameCenterResults) {
        LANGameCommand command = [_lanGame handle:actions];
        if (command == LANGameCommandBack || command == LANGameCommandConfirm) {
            [_services closeMultiplayerSession];
            [self showMainMenu];
            if (command == LANGameCommandConfirm) [_services showGameCenterMatchmaker];
        }
        [_services drawMenuBackdrop];
        return;
    }
    if (!_lanGame.hosting && _lanGame.stage==LANGameLobby) {
        [_lan poll];
        if (_services.time-_lastJoinedQuery>=2) { _lastJoinedQuery=_services.time; [_lan query:_joinedGame.address]; }
        for (LANServer *server in _lan.servers) if ([server.address isEqual:_joinedGame.address]) _joinedGame=server;
        if (!_services.connectedServer) { _joinedGame=nil; [self showBrowser]; return; }
        [_lanGame showGuestLobby:_joinedGame];
    }
    if (_services.hostingFailed) {
        [_services closeMultiplayerSession]; [self showBrowser];
        [self setBrowserStatus:L10n(@"browser.host_failed")]; return;
    }
    if (_lanGame.stage == LANGameLobby && _lanGame.hosting) [_lanGame showPilots:_services.hostedPilots];
    switch ([_lanGame handle:actions]) {
        case LANGameCommandBack:
            if (_lanGame.editingLobby && _lanGame.stage==LANGameSetup) { [_lanGame showPilots:_services.hostedPilots]; break; }
            _joinedGame=nil;
            [_services closeMultiplayerSession];
            [self showBrowser];
            _browserReturn = FrontScreenMainMenu;
            break;
        case LANGameCommandConfirm:
            if (_lanGame.stage == LANGameSetup) {
                if (![_services allowLANHosting]) break;
                LANMatchSettings settings=_lanGame.settings;
                settings.maxPilots=MAX(settings.maxPilots,(int)_services.hostedPilots.count);
                LANMatchSettingsSave(settings);
                if ([_services createLANGame]) [_lanGame showPilots:_services.hostedPilots];
                else { [self showBrowser]; [self setBrowserStatus:L10n(@"browser.host_failed")]; }
            } else if (_lanGame.stage == LANGameResults) {
                if (_lanGame.hosting) [_lanGame showPilots:_services.hostedPilots];
                else [self showBrowser];
            } else [_services startLANMatch];
            break;
        case LANGameCommandSettings: [_lanGame showSetup]; break;
        case LANGameCommandNone: break;
    }
    [_services drawMenuBackdrop];
}

@end
