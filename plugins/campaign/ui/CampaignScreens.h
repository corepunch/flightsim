#pragma once

#import "UI.h"

// The campaign shop uses the same scene on desktop and touch devices.
@interface HangarScene : SKScene <ScreenInput>
@property (nonatomic) ScreenInsets contentInsets;
- (void)creditPackPriceReceived:(NSString *)price;
@property (nonatomic, copy) void (^buyCredits)(void (^completion)(NSInteger status));
- (void)showWithContinuation:(NSString *)continuation;
- (InputAction)handle:(InputAction)actions;
@end

@class HangarShelf;

@protocol HangarShelfDataSource <NSObject>
- (HangarShelfModel *)modelForHangarShelf:(HangarShelf *)shelf;
@end

@protocol HangarShelfDelegate <NSObject>
- (void)hangarShelf:(HangarShelf *)shelf didSelectItem:(int)identifier;
- (void)hangarShelf:(HangarShelf *)shelf didSelectSection:(HangarShelfSection *)section;
@end

@interface HangarShelf : SKNode
@property (nonatomic, weak) id<HangarShelfDataSource> dataSource;
@property (nonatomic, weak) id<HangarShelfDelegate> delegate;
@property (nonatomic) CGFloat offset;
- (void)reloadIn:(CGRect)area viewportWidth:(CGFloat)viewportWidth;
- (BOOL)containsCardsAt:(CGPoint)point;
- (void)selectAt:(CGPoint)point;
- (void)revealSelectedItem;
- (void)beginDrag;
- (void)dragToOffset:(CGFloat)offset;
- (void)endDragWithMomentum:(BOOL)momentum;
- (void)advanceScrolling;
@end

// MARK: - Briefing

typedef NS_ENUM(NSInteger, BriefingCommand) {
    BriefingCommandNone,
    BriefingCommandLaunch,      // fly selectedIndex
    BriefingCommandMainMenu,
    BriefingCommandFinishDebrief,
};

// Full-screen campaign UI drawn over the 3D view: the mission list, the
// briefing for one mission (story text, objectives, intel, and a tactical
// map that steps through the briefing captions) and the debriefing.
#if TARGET_OS_IOS || TARGET_OS_TV
typedef UIEdgeInsets BriefingInsets;
#else
typedef NSEdgeInsets BriefingInsets;
#endif
@interface Briefing : SKScene <ScreenInput>
@property (nonatomic) BriefingInsets contentInsets;
// Native iOS defaults to touch navigation even on large iPad viewports.
@property (nonatomic) BOOL touchNavigationEnabled;

@property (nonatomic, readonly) NSUInteger selectedIndex;
@property (nonatomic, readonly) int bonusTorpedoes;
@property (nonatomic, copy) void (^inviteRetry)(void);
@property (nonatomic, readonly) BOOL showingDebrief;            // results or the conversation after them

- (void)showListSelecting:(NSUInteger)index;
- (void)refreshProgress;
- (NSString *)debriefContinuation;
- (void)finishDebrief;
// The Game Center friends on each campaign mission, by mission; nil for none.
- (void)showFriends:(NSArray<NSArray<NSString *> *> *)friends;
// Releases the art and laid-out nodes while the screen is away; the next show rebuilds them.
- (void)unload;
- (void)showBriefing:(NSUInteger)index;
- (void)showBriefing:(NSUInteger)index page:(NSUInteger)page;   // opens on a later page
- (void)showRetryBriefing:(NSUInteger)index;
- (void)showDebrief:(NSUInteger)index success:(BOOL)success results:(NSArray<ObjectiveReadout *> *)results
              stars:(NSUInteger)stars points:(NSUInteger)points credits:(NSUInteger)credits campaignFinale:(BOOL)finale hangar:(BOOL)hangar;
// Pointer input arrives through <ScreenInput>: hover, click, and scroll
// (positive delta reveals text farther down; the point is the wheel or drag origin).
- (BriefingCommand)handle:(InputAction)actions;
- (void)tick:(double)time;

// Geometry of the current screen for inspection and interaction.
@property (nonatomic, readonly) SKLabelNode *speech;            // the caption's line, if one is up
@property (nonatomic, readonly) CGRect captionRect;
@property (nonatomic, readonly) NSString *backdropRoom;
- (CGRect)portraitRectForCharacter:(NSString *)name;
// Conservative head clearance in the shared portrait canvas's upper third.
- (CGRect)portraitFaceRegionForCharacter:(NSString *)name;
@property (nonatomic, readonly) BOOL captionOnRight;             // the speaker sits on the right
@property (nonatomic, readonly) NSArray<NSValue *> *missionRowRects;    // boxed CGRects
@property (nonatomic, readonly) CGRect missionRows;                  // the scrolling area the rows sit in

@end


#if TARGET_OS_IOS || TARGET_OS_TV
typedef UIEdgeInsets MainMenuInsets;
#else
typedef NSEdgeInsets MainMenuInsets;
#endif

typedef NS_ENUM(NSInteger, MainMenuCommand) {
    MainMenuCommandNone,
    MainMenuCommandCampaign,
    MainMenuCommandMissions,
    MainMenuCommandFreeFlight,
    MainMenuCommandLaunchFreeFlight,
    MainMenuCommandHangar,
    MainMenuCommandMultiplayer,
    MainMenuCommandGameCenter,
    MainMenuCommandLeaderboards,
    MainMenuCommandQuit,
};

// Takes pointer input through <ScreenInput>.
@interface MainMenu : SKScene <ScreenInput>
@property (nonatomic, strong) Input *input;
@property (nonatomic) BOOL touchNavigationEnabled;

// Insets are in scene points. When used as a SceneKit overlay, the host
// supplies its view's safe area. In a standalone SKView the scene reads it.
@property (atomic) MainMenuInsets contentInsets;
@property (nonatomic, readonly) ControlsPanel *controlsPanel;

// The rows are MainMenuModel's; the facts say which mission the campaign row resumes.
// Showing resets the highlight and plays the entrance; refreshing keeps both.
- (void)showFacts:(MainMenuFacts)facts;
- (void)refreshFacts:(MainMenuFacts)facts;
- (void)showFreeFlights:(MenuModel *)menu;
@property (nonatomic, readonly) NSString *selectedFreeFlight;
// Releases the painting and nodes while the menu is away; the next show rebuilds them.
- (void)unload;
- (MainMenuCommand)handle:(InputAction)actions;
// Exit by switching off like a tube (for quitting). Returns its length.
- (NSTimeInterval)motionPowerDown;

@end


// MARK: - PauseMenu

// The in-flight pause menu: UI/screens/pause.json with PauseMenuModel
// (Common.h) as the data source of its title, hint and buttons. Choices map
// to commands by identifier: resume, sound, restart, missions; controls opens
// the engine's flight preferences within this screen.
@interface PauseMenu : SKScene <ScreenInput>
@property (nonatomic, strong) Input *input;
@property (atomic) ScreenInsets contentInsets;
@property (nonatomic, readonly) UIScreenView *screen;
@property (nonatomic, readonly) ControlsPanel *controlsPanel;
- (void)showRemote:(BOOL)remote freeFlight:(BOOL)freeFlight;
- (PauseCommand)handle:(InputAction)actions;
@end


// MARK: - ServerBrowser

typedef NS_ENUM(NSInteger, BrowserCommand) { BrowserCommandNone, BrowserCommandJoin, BrowserCommandBack, BrowserCommandCreate };

// The multiplayer screen: create a game or select a discovered host.
// Up/Down pick, Return confirms, Esc goes back.
// Takes pointer input through <ScreenInput>.
@interface ServerBrowser : SKScene <ScreenInput>

@property (nonatomic, readonly) LANServer *selected;
@property (nonatomic, readonly, copy) NSString *status;
@property (nonatomic, readonly) CGRect serverRows;
// The safe area in scene points, from the host; a standalone SKView's own wins.
@property (atomic) ScreenInsets contentInsets;

- (void)showServers:(NSArray<LANServer *> *)servers;
- (BrowserCommand)handle:(InputAction)actions;
- (void)setStatus:(NSString *)status;

@end

// MARK: - LANGame

typedef NS_ENUM(NSInteger, LANGameStage) { LANGameSetup, LANGameLobby, LANGameResults };
typedef NS_ENUM(NSInteger, LANGameCommand) { LANGameCommandNone, LANGameCommandConfirm, LANGameCommandBack, LANGameCommandSettings };

// Creation, waiting for friends and results use the same responsive screen.
@interface LANGame : SKScene <ScreenInput>
@property (nonatomic, copy) void (^invitePilot)(void);
@property (atomic) ScreenInsets contentInsets;
@property (nonatomic, readonly) LANGameStage stage;
@property (nonatomic, readonly) CGRect bodyRect;
@property (nonatomic, readonly) LANMatchSettings settings;
@property (nonatomic, readonly) BOOL hosting, editingLobby;
@property (nonatomic, readonly) NSArray<NSValue *> *pilotRects;
@property (nonatomic, readonly) UISettingsForm *settingsForm;
@property (nonatomic, readonly) SKLabelNode *statusLabel;
- (void)showSetup;
- (void)showPilots:(NSArray<NSString *> *)pilots;
- (void)showGuestLobby:(LANServer *)server;
- (void)showResults:(LANMatchResult)result arena:(NSString *)arena points:(NSUInteger)points hosting:(BOOL)hosting gameCenter:(BOOL)gameCenter;
- (void)refreshProgress;
- (LANGameCommand)handle:(InputAction)actions;
@end


// MARK: - Loading

// Opaque full-screen overlay shown while a mission (or the game itself) is
// built on a background queue: title card, progress bar, status line and a
// rotating tip. Game drives it from the render loop with -tick:.
@interface Loading : SKScene <UILoading>
@property (nonatomic, strong) Input *input;
@property (atomic) ScreenInsets contentInsets;

// kicker: small line above the title ("MISSION 03"), detail: line under it.
- (void)showTitle:(NSString *)title kicker:(NSString *)kicker detail:(NSString *)detail;
// progress 0..1; the bar eases toward it so coarse steps still look smooth.
- (void)setProgress:(float)progress status:(NSString *)status;
// YES once the displayed bar has caught up with a progress of 1.
@property (nonatomic, readonly) BOOL barFull;
// Opaque artwork under the outgoing menu while it animates into this card.
- (SKNode *)motionBackdropWithSize:(CGSize)size;
// Host enables this only when the mission and the displayed bar are ready.
@property (nonatomic) BOOL readyToStart;
- (BOOL)consumeStartRequest;
// Fades the whole card out over `seconds`, starting at the next tick.
- (void)fadeOut:(double)seconds;
// YES while fading or after the fade finished.
@property (nonatomic, readonly) BOOL fading;
@property (nonatomic, readonly) BOOL faded;
- (void)tick:(double)time;

@end
