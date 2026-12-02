#import "App.h"
#import "Common.h"
#import "Shared.h"
#import "Story.h"
#import <GameKit/GameKit.h>

#if TARGET_OS_IOS
static NSString *const PilotLeaderboard = @"com.corepunch.bastionwing.pilot_score";
#else
static NSString *const PilotLeaderboard = @"com.corepunch.spacefight.pilot_score";
#endif

#if TARGET_OS_IOS
typedef UIViewController GameCenterSignIn;
#else
typedef NSViewController GameCenterSignIn;
#endif

static BOOL AuthenticationErrorIsTransient(NSError *error) {
    if ([error.domain isEqualToString:GKErrorDomain])
        return error.code == GKErrorCommunicationsFailure || error.code == GKErrorConnectionTimeout;
    if (![error.domain isEqualToString:NSURLErrorDomain]) return NO;
    switch (error.code) {
        case NSURLErrorNotConnectedToInternet:
        case NSURLErrorNetworkConnectionLost:
        case NSURLErrorTimedOut:
        case NSURLErrorCannotFindHost:
        case NSURLErrorCannotConnectToHost:
        case NSURLErrorDNSLookupFailed:
            return YES;
        default:
            return NO;
    }
}

typedef NS_ENUM(NSInteger, GameCenterPanel) {
    GameCenterPanelNone, GameCenterPanelLeaderboard, GameCenterPanelMatchmaker,
};

@interface GameCenter () <GKGameCenterControllerDelegate, GKMatchmakerViewControllerDelegate, GKLocalPlayerListener>
@end

@implementation GameCenter {
    __weak SCNView *_view;
    GameCenterSignIn *_signIn;
#if TARGET_OS_IOS
    __weak UIViewController *_presentedSignIn;
#endif
    GKGameCenterViewController *_dashboard;
    GKMatchmakerViewController *_matchmaker;
    GKInvite *_invite;
    __weak GameCenterMatch *_match;
    GameCenterPanel _requestedPanel;
    CloudSaves *_cloudSaves;
    NSString *_submittedPlayer;
    NSUInteger _submitted;
    // What Game Center holds for the signed-in player's achievements, by
    // identifier; nil until it has been read.
    NSString *_achievementsPlayer;
    NSMutableDictionary<NSString *, NSNumber *> *_reportedPercent;
    BOOL _readingAchievements, _reportingAchievements;
    NSString *_friendsPlayer;
    NSDate *_friendsRead;
    BOOL _started, _authResolved, _submitting, _authRetryScheduled, _readingFriends;
    BOOL _listeningForInvites, _matchmakingAllowed;
}

- (instancetype)initWithView:(SCNView *)view {
    if ((self = [super init])) _view = view;
    return self;
}

- (BOOL)available {
#if TARGET_OS_IOS
    NSString *bundleID = @"com.corepunch.bastionwing";
#else
    NSString *bundleID = @"com.corepunch.spacefight";
#endif
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:bundleID] &&
           [FSGame() isEqualToString:@"KestrelFrontier"];
}

- (void)startAuthentication {
    if (_started) return;
    _started = YES;
    _cloudSaves = [CloudSaves new];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(progressChanged:)
                                                name:ProgressDidChange object:nil];
    [self authenticate];
}

- (void)authenticate {
    _authResolved = NO;
    __weak GameCenter *owner = self;
    GKLocalPlayer.localPlayer.authenticateHandler = ^(GameCenterSignIn *controller, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ [owner authenticationChanged:controller error:error]; });
    };
}

- (void)retryAuthenticationAfterError:(NSError *)error {
    if (_authRetryScheduled || !AuthenticationErrorIsTransient(error)) return;
    _authRetryScheduled = YES;
    __weak GameCenter *owner = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        GameCenter *center = owner;
        if (!center) return;
        center->_authRetryScheduled = NO;
        if (center->_authResolved && !GKLocalPlayer.localPlayer.authenticated) [center authenticate];
    });
}

- (void)authenticationChanged:(GameCenterSignIn *)controller error:(NSError *)error {
    _signIn = controller;
    _authResolved = !controller;
    if (error) {
        NSLog(@"Game Center authentication: %@", error.localizedDescription);
        if (_authResolved && !GKLocalPlayer.localPlayer.authenticated) [self retryAuthenticationAfterError:error];
    }
    GKLocalPlayer *player = GKLocalPlayer.localPlayer;
    if (player.authenticated && !_listeningForInvites) {
        [player registerListener:self];
        _listeningForInvites = YES;
    } else if (!player.authenticated) {
        if (_listeningForInvites) [player unregisterListener:self];
        _listeningForInvites = NO;
        if (!controller) _invite = nil;
    }
    [self submitIfNeeded];
    [self reportAchievementsIfNeeded];
    [self readFriendsIfDue];
    [_cloudSaves requestSync];
    [self openIfRequested];
}

- (void)start {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self available]) return;
        [self startAuthentication];
        [self submitIfNeeded];
        [self reportAchievementsIfNeeded];
        [self readFriendsIfDue];
        [self->_cloudSaves requestSync];
    });
}

- (void)progressChanged:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self available]) return;
        [self submitIfNeeded];
        [self reportAchievementsIfNeeded];
        [self->_cloudSaves requestSync];
    });
}

// Achievements follow from the progress record, so they are reported like the
// score: whenever the record is ahead of what Game Center holds. That also
// awards them for progress made offline or on another device.
- (void)reportAchievementsIfNeeded {
    GKLocalPlayer *player = GKLocalPlayer.localPlayer;
    if (!player.authenticated || _readingAchievements || _reportingAchievements) return;
    NSString *playerID = player.gamePlayerID;
    if (![_achievementsPlayer isEqualToString:playerID]) {
        _readingAchievements = YES;
        [GKAchievement loadAchievementsWithCompletionHandler:^(NSArray<GKAchievement *> *achievements, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_readingAchievements = NO;
                if (error) { NSLog(@"Game Center achievements: %@", error.localizedDescription); return; }
                self->_reportedPercent = [NSMutableDictionary dictionary];
                for (GKAchievement *achievement in achievements)
                    self->_reportedPercent[achievement.identifier] = @(achievement.percentComplete);
                self->_achievementsPlayer = playerID;
                [self reportAchievementsIfNeeded];
            });
        }];
        return;
    }
    NSMutableArray<GKAchievement *> *reports = [NSMutableArray array];
    for (AchievementProgress *progress in ProgressAchievements(ProgressSnapshot())) {
        if (progress.percent <= _reportedPercent[progress.identifier].doubleValue) continue;
        GKAchievement *report = [[GKAchievement alloc] initWithIdentifier:progress.identifier];
        report.percentComplete = progress.percent;
        report.showsCompletionBanner = YES;
        [reports addObject:report];
    }
    if (!reports.count) return;
    _reportingAchievements = YES;
    [GKAchievement reportAchievements:reports withCompletionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_reportingAchievements = NO;
            if (error) { NSLog(@"Game Center achievement report: %@", error.localizedDescription); return; }
            if (![playerID isEqualToString:self->_achievementsPlayer]) return;
            for (GKAchievement *report in reports) self->_reportedPercent[report.identifier] = @(report.percentComplete);
            // A result may have arrived during the upload.
            [self reportAchievementsIfNeeded];
        });
    }];
}

- (void)submitIfNeeded {
    GKLocalPlayer *player = GKLocalPlayer.localPlayer;
    if (_submitting || !player.authenticated || ![self available]) return;
    NSString *playerID = player.gamePlayerID;
    NSUInteger score = ProgressPilotScore();
    if (!score) return;
    if ([_submittedPlayer isEqualToString:playerID] && score <= _submitted) return;
    _submitting = YES;
    // The context carries the campaign mission the pilot has reached; friends read it back.
    [GKLeaderboard submitScore:(NSInteger)score context:ProgressCampaignTag() player:player leaderboardIDs:@[PilotLeaderboard]
              completionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_submitting = NO;
            if (error) {
                NSLog(@"Game Center score submission: %@", error.localizedDescription);
            } else {
                self->_submittedPlayer = playerID;
                self->_submitted = score;
            }
            // A result or an account change may have arrived during the upload.
            if (ProgressPilotScore() > score || ![playerID isEqualToString:GKLocalPlayer.localPlayer.gamePlayerID])
                [self submitIfNeeded];
        });
    }];
}

// Friends' Pilot Score entries say which mission each has reached. The list is
// read again when the menus come back, at most once a minute, and at once for
// another account.
- (void)readFriendsIfDue {
    GKLocalPlayer *player = GKLocalPlayer.localPlayer;
    if (!player.authenticated) {
        _friendsPlayer = nil;
        self.missionFriends = nil;
        return;
    }
    NSString *playerID = player.gamePlayerID;
    BOOL sameAccount = [_friendsPlayer isEqualToString:playerID];
    if (_readingFriends || (sameAccount && _friendsRead.timeIntervalSinceNow > -60)) return;
    if (!sameAccount) self.missionFriends = nil;
    _readingFriends = YES;
    _friendsPlayer = playerID;
    _friendsRead = NSDate.date;
    void (^finish)(NSArray<GKLeaderboardEntry *> *, NSError *) = ^(NSArray<GKLeaderboardEntry *> *entries, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_readingFriends = NO;
            if (error) NSLog(@"Game Center friends: %@", error.localizedDescription);
            else if ([playerID isEqualToString:GKLocalPlayer.localPlayer.gamePlayerID]) [self showFriendEntries:entries];
        });
    };
    [GKLeaderboard loadLeaderboardsWithIDs:@[PilotLeaderboard] completionHandler:^(NSArray<GKLeaderboard *> *boards, NSError *error) {
        if (!boards.count) { finish(nil, error); return; }
        [boards.firstObject loadEntriesForPlayerScope:GKLeaderboardPlayerScopeFriendsOnly timeScope:GKLeaderboardTimeScopeAllTime
                                                range:NSMakeRange(1, 100)
                                    completionHandler:^(GKLeaderboardEntry *own, NSArray<GKLeaderboardEntry *> *entries,
                                                        NSInteger total, NSError *entriesError) {
            finish(entries, entriesError);
        }];
    }];
}

// Entries arrive best score first, so each mission lists its strongest pilots first.
- (void)showFriendEntries:(NSArray<GKLeaderboardEntry *> *)entries {
    NSMutableArray<NSMutableArray<NSString *> *> *missions = [NSMutableArray array];
    for (NSUInteger i = 0; i < CampaignMissions().count; i++) [missions addObject:[NSMutableArray array]];
    NSString *own = GKLocalPlayer.localPlayer.gamePlayerID;
    for (GKLeaderboardEntry *entry in entries) {
        NSUInteger mission = CampaignIndexOfTag(entry.context);
        NSString *name = entry.player.displayName;
        if (mission < missions.count && name.length && ![entry.player.gamePlayerID isEqualToString:own])
            [missions[mission] addObject:name];
    }
    self.missionFriends = missions;
}

- (void)showLeaderboard {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self available]) {
            [self showNotice:L10n(@"score.unavailable") title:L10n(@"menu.leaderboards")];
            return;
        }
        if (self->_dashboard || self->_matchmaker) return;
        self->_requestedPanel = GameCenterPanelLeaderboard;
        [self startAuthentication];
        [self submitIfNeeded];
        [self openIfRequested];
    });
}

- (void)showMatchmaker {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self available] || !self->_matchmakingAllowed || self->_matchmaker || self->_match) return;
        self->_requestedPanel = GameCenterPanelMatchmaker;
        [self startAuthentication];
        [self openIfRequested];
    });
}

- (void)setMatchmakingAllowed:(BOOL)allowed {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_matchmakingAllowed = allowed;
        if (allowed) [self openIfRequested];
        else if (self->_requestedPanel == GameCenterPanelMatchmaker) self->_requestedPanel = GameCenterPanelNone;
    });
}

- (void)player:(GKPlayer *)player didAcceptInvite:(GKInvite *)invite {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self available] || self->_match) return;
        self->_invite = invite;
        if (self->_matchmaker.matchmakerDelegate == self) {
            [self dismissMatchmaker:self->_matchmaker then:^{ [self openIfRequested]; }];
        } else [self openIfRequested];
    });
}

- (void)openIfRequested {
    if (_dashboard || _matchmaker || !_view.window) return;
    BOOL invited = _invite && _matchmakingAllowed && !_match;
    GameCenterPanel panel = invited ? GameCenterPanelMatchmaker : _requestedPanel;
    if (panel == GameCenterPanelNone) return;
    BOOL multiplayer = panel == GameCenterPanelMatchmaker;
    NSString *title = L10n(multiplayer ? @"menu.game_center" : @"menu.leaderboards");
    NSString *unavailable = L10n(multiplayer ? @"net.game_center_unavailable" : @"score.unavailable");
#if TARGET_OS_IOS
    UIViewController *presenter = _view.window.rootViewController;
    if (!presenter) return;
    UIViewController *presented = presenter.presentedViewController;
    if (presented) {
        if (presented == _presentedSignIn && _authResolved) {
            // GameKit can complete authentication before the sign-in sheet closes.
            [presenter dismissViewControllerAnimated:YES completion:^{ [self openIfRequested]; }];
        }
        return;
    }
#endif
    if (_signIn) {
        GameCenterSignIn *controller = _signIn;
        _signIn = nil;
#if TARGET_OS_IOS
        _presentedSignIn = controller;
        [presenter presentViewController:controller animated:YES completion:nil];
#else
        GKDialogController *dialog = GKDialogController.sharedDialogController;
        dialog.parentWindow = _view.window;
        if (![dialog presentViewController:(NSViewController<GKViewController> *)controller]) {
            _requestedPanel = GameCenterPanelNone;
            _signIn = controller;
            [self showNotice:unavailable title:title];
        }
#endif
        return;
    }
    if (!GKLocalPlayer.localPlayer.authenticated) {
        if (!_authResolved) return;
        _requestedPanel = GameCenterPanelNone;
        if (multiplayer) _invite = nil;
        [self showNotice:L10n(multiplayer ? @"net.game_center_sign_in" : @"score.sign_in") title:title];
        return;
    }
    _requestedPanel = GameCenterPanelNone;
    if (multiplayer) {
        GKInvite *invite = _invite;
        _invite = nil;
        if (!GKLocalPlayer.localPlayer.multiplayerGamingRestricted) [self presentMatchmakerForInvite:invite];
        else [self showNotice:unavailable title:title];
        return;
    }
    _dashboard = [[GKGameCenterViewController alloc] initWithLeaderboardID:PilotLeaderboard
                 playerScope:GKLeaderboardPlayerScopeGlobal timeScope:GKLeaderboardTimeScopeAllTime];
    _dashboard.gameCenterDelegate = self;
#if TARGET_OS_IOS
    _dashboard.modalInPresentation = YES;
    [presenter presentViewController:_dashboard animated:YES completion:nil];
#else
    GKDialogController *dialog = GKDialogController.sharedDialogController;
    dialog.parentWindow = _view.window;
    if (![dialog presentViewController:_dashboard]) {
        _dashboard = nil;
        [self showNotice:unavailable title:title];
    }
#endif
}

- (void)gameCenterViewControllerDidFinish:(GKGameCenterViewController *)controller {
#if TARGET_OS_IOS
    [controller dismissViewControllerAnimated:YES completion:^{
        self->_dashboard = nil;
        [self openIfRequested];
    }];
#else
    [GKDialogController.sharedDialogController dismiss:controller];
    _dashboard = nil;
    [self openIfRequested];
#endif
}

- (void)presentMatchmakerForInvite:(GKInvite *)invite {
    if (invite) {
        if (!invite.isHosted && invite.playerGroup == PROTOCOL_VERSION)
            _matchmaker = [[GKMatchmakerViewController alloc] initWithInvite:invite];
    } else {
        GKMatchRequest *request = [GKMatchRequest new];
        request.minPlayers = request.maxPlayers = GameCenterPilotCount;
        request.playerGroup = PROTOCOL_VERSION;
        _matchmaker = [[GKMatchmakerViewController alloc] initWithMatchRequest:request];
    }
    if (_matchmaker) {
        _matchmaker.matchmakerDelegate = self;
#if TARGET_OS_IOS
        _matchmaker.modalInPresentation = YES;
        [_view.window.rootViewController presentViewController:_matchmaker animated:YES completion:nil];
        return;
#else
        GKDialogController *dialog = GKDialogController.sharedDialogController;
        dialog.parentWindow = _view.window;
        if ([dialog presentViewController:_matchmaker]) return;
#endif
    }
    _matchmaker = nil;
    [self showMultiplayerNotice:L10n(@"net.game_center_unavailable")];
}

- (void)dismissMatchmaker:(GKMatchmakerViewController *)controller then:(void (^)(void))completion {
    if (_matchmaker != controller || controller.matchmakerDelegate != self) return;
    controller.matchmakerDelegate = nil;
#if TARGET_OS_IOS
    [controller dismissViewControllerAnimated:YES completion:^{
        self->_matchmaker = nil;
        if (completion) completion();
    }];
#else
    [GKDialogController.sharedDialogController dismiss:controller];
    _matchmaker = nil;
    if (completion) completion();
#endif
}

- (void)matchmakerViewControllerWasCancelled:(GKMatchmakerViewController *)controller {
    [self dismissMatchmaker:controller then:^{ [self openIfRequested]; }];
}

- (void)matchmakerViewController:(GKMatchmakerViewController *)controller didFailWithError:(NSError *)error {
    NSLog(@"Game Center matchmaking: %@", error.localizedDescription);
    [self dismissMatchmaker:controller then:^{ [self showMultiplayerNotice:L10n(@"net.game_center_unavailable")]; }];
}

- (void)matchmakerViewController:(GKMatchmakerViewController *)controller didFindMatch:(GKMatch *)match {
    if (_matchmaker != controller || controller.matchmakerDelegate != self) return;
    void (^matchFound)(GameCenterMatch *) = self.matchFound;
    GameCenterMatch *session = _matchmakingAllowed && matchFound ? [[GameCenterMatch alloc] initWithMatch:match] : nil;
    if (!session) {
        [match disconnect];
        [self dismissMatchmaker:controller then:^{ [self showMultiplayerNotice:L10n(@"net.game_center_unavailable")]; }];
        return;
    }
    _match = session;
    [self dismissMatchmaker:controller then:^{ matchFound(session); }];
}

- (void)showMultiplayerNotice:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{ [self showNotice:message title:L10n(@"menu.game_center")]; });
}

- (void)showNotice:(NSString *)message title:(NSString *)title {
    if (!_view.window) return;
#if TARGET_OS_IOS
    UIViewController *presenter = _view.window.rootViewController;
    if (presenter.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:L10n(@"browser.back") style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
#else
    if (_view.window.attachedSheet) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = message;
    [alert addButtonWithTitle:L10n(@"browser.back")];
    [alert beginSheetModalForWindow:_view.window completionHandler:nil];
#endif
}
@end
