#pragma once

#import <SpriteKit/SpriteKit.h>
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "Input.h"
#import "Net.h"
#import "Common.h"

// A screen's safe area, in scene points.
#if TARGET_OS_IOS || TARGET_OS_TV
typedef UIEdgeInsets ScreenInsets;
#else
typedef NSEdgeInsets ScreenInsets;
#endif
#if TARGET_OS_TV
static inline ScreenInsets TVInterfaceInsets(ScreenInsets insets, CGSize size) {
    CGFloat scale = TVInterfaceScale(size);
    return UIEdgeInsetsMake(insets.top / scale, insets.left / scale, insets.bottom / scale, insets.right / scale);
}
#endif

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

// MARK: - FrontEnd

@class NetAddress, LANServer, Loading, UIScreenView;

// What the front end may ask of the engine. The host implements it; the
// front end never touches the server, client, renderer or view.
@protocol UIServices <NSObject>
// Flies a level of the local campaign on our own server.
- (void)startLevel:(NSUInteger)index bonusTorpedoes:(int)bonus;
- (void)startFreeFlight:(NSString *)level;
- (void)shareInviteForRetry:(BOOL)retry completion:(void (^)(BOOL shared))completion;
// Joins someone else's game; the host reports progress with -setBrowserStatus:.
- (void)joinServer:(NetAddress *)address;
// Backs out of a join that has not reached the game yet.
- (void)cancelJoin;
// Explicit LAN hosting: a lobby first, then a match once friends have joined.
- (BOOL)hasHangarCreditPack;
- (void)fetchHangarCreditPrice:(void (^)(NSString *price))completion;
- (void)buyHangarCredits:(void (^)(NSInteger status))completion;
- (BOOL)allowCampaignMission:(NSUInteger)index;
- (BOOL)allowLANHosting;
- (BOOL)createLANGame;
- (void)startLANMatch;
- (void)closeMultiplayerSession;
- (void)startGameCenter;
- (void)showLeaderboards;
- (BOOL)hasGameCenterMultiplayer;
- (void)showGameCenterMatchmaker;
// The names of the Game Center friends who have reached each campaign mission,
// by mission. A new array replaces it when the friends' records are read again.
@property (readonly) NSArray<NSArray<NSString *> *> *missionFriends;
@property (nonatomic, readonly) NSArray<NSString *> *hostedPilots;
@property (nonatomic, readonly) BOOL hostingFailed;
@property (nonatomic, readonly) BOOL waitingForLANMatch;
// Shows a screen once the current one has played its exit animation.
- (void)present:(SKScene *)screen;
// Plays an exit of `seconds` (e.g. the main menu powering down), then quits.
- (void)quitAfter:(NSTimeInterval)seconds;
// Asks for the App Store rating sheet; YES once the request is on its way.
- (BOOL)requestRating;
// The slow drift through the sky behind see-through screens.
- (void)drawMenuBackdrop;
// Whether a LAN listing is our own listen server (left off the list).
- (BOOL)isOwnServer:(LANServer *)server;
// Starts LAN discovery for the server browser. It opens a broadcast socket and
// a Bonjour search, so a host without a network (a check) returns nil and the
// browser lists nothing.
- (LANBrowser *)makeLANBrowser;
@property (nonatomic, readonly) double time;
@property (nonatomic, readonly, copy) NSString *connectedServer;   // a remote host we are on, or nil
@end

// The front end: main menu, campaign (mission list, briefing, debrief),
// server browser, and the campaign record. It decides which screen shows and
// what each choice does; the host only says when the menus are up and
// reports level and connection events.
@interface FrontEnd : NSObject

- (instancetype)initWithSize:(CGSize)size services:(id<UIServices>)services;
@property (nonatomic, strong) Input *input;

// The screen the menus show now (for the host's reveal after loading).
@property (nonatomic, readonly) SKScene *currentScreen;
@property (nonatomic, readonly) NSUInteger levelCount;

// Menus are up: handle this frame's actions on the current screen.
- (void)frame:(InputAction)actions;

- (void)showMainMenu;
- (void)showFreeFlights;
- (void)showMissionsSelecting:(NSUInteger)index;
- (void)showBriefing:(NSUInteger)index page:(NSUInteger)page;
- (void)showBrowser;
- (void)showMatchResults:(LANMatchResult)result arena:(NSString *)arena hosting:(BOOL)hosting gameCenter:(BOOL)gameCenter;
- (void)showLANHost;
// Set up after boot, without presenting: the main menu, with the mission
// list ready behind it.
- (void)prepareAfterBoot;

// Level events from the host.
- (void)fillLoadingCard:(Loading *)card level:(NSUInteger)index;
- (NSString *)bannerForLevel:(NSUInteger)index;
- (void)levelStarted:(NSUInteger)index remote:(BOOL)remote;
// Flight has begun: the menus release their art until they are shown again.
- (void)flightStarted;
- (void)levelEnded:(NSUInteger)index success:(BOOL)success results:(NSArray<NSString *> *)results remote:(BOOL)remote outOfAmmo:(BOOL)outOfAmmo;
// The level was left (aborted, restarted elsewhere, disconnected): back to the list.
- (void)levelLeft:(NSUInteger)index;

// Server browser lines.
- (void)setBrowserStatus:(NSString *)status;

@end

// MARK: - Loading

// Opaque full-screen overlay shown while a mission (or the game itself) is
// built on a background queue: title card, progress bar, status line and a
// rotating tip. Game drives it from the render loop with -tick:.
@interface Loading : SKScene <ScreenInput>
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

// MARK: - Control guide

// Native controller glyphs and a wrapping binding guide, shared by loading,
// pause and settings. Compact guides show the six essentials before launch.
SKNode *UIInputGlyph(NSString *symbol, NSString *text, CGFloat size);
@interface UIControlGuide : SKNode
- (instancetype)initWithGuide:(InputGuide *)guide width:(CGFloat)width compact:(BOOL)compact;
@property (nonatomic, readonly) CGFloat height;
@end

// MARK: - MainMenu

// Declarative settings content. The form owns row heights, padding, alignment,
// responsive stacking and slider interaction; screens supply only content.
@interface UISettingItem : NSObject
@property (nonatomic) BOOL enabled;
+ (instancetype)choice:(NSString *)title value:(NSString *)value detail:(NSString *)detail action:(void (^)(void))action;
+ (instancetype)slider:(NSString *)title value:(float)value minimum:(float)minimum maximum:(float)maximum
                step:(float)step text:(NSString *(^)(float))text change:(void (^)(float))change;
+ (instancetype)action:(NSString *)title value:(NSString *)value action:(void (^)(void))action;
@end

@interface UISettingsForm : SKNode
- (instancetype)initWithItems:(NSArray<UISettingItem *> *)items width:(CGFloat)width;
- (instancetype)initWithItems:(NSArray<UISettingItem *> *)items width:(CGFloat)width compact:(BOOL)compact;
@property (nonatomic) NSUInteger selectedIndex;
@property (nonatomic, readonly) CGFloat height;
@property (nonatomic, readonly) NSArray<NSValue *> *rowRects, *controlRects, *titleRects;
@property (nonatomic, readonly) BOOL dragging;
- (BOOL)clickAt:(CGPoint)point; // YES after an action that refreshes content
- (void)beginAt:(CGPoint)point;
- (void)dragTo:(CGPoint)point;
- (void)endDrag;
- (void)hoverAt:(CGPoint)point;
- (BOOL)adjust:(NSInteger)direction;
@end

// Content starts in the center; overflow keeps its top reachable by scrolling.
CGPoint UIScrollContentPosition(CGRect region, CGSize contentSize, CGFloat offset);

@class UIHover;

// Horizontal composition aligns measured child bounds vertically at the centre.
// Explicit bounds reserve stable slots for changing content such as progress bars.
@interface UIHorizontalStack : SKNode
@property (nonatomic) CGFloat spacing;
@property (nonatomic) SKLabelHorizontalAlignmentMode horizontalAlignmentMode;
// Centre by default; top and bottom alignment can be selected explicitly.
@property (nonatomic) SKLabelVerticalAlignmentMode verticalAlignmentMode;
// A positive width shares the remaining space between multiline labels.
@property (nonatomic) CGFloat maximumWidth;
@property (nonatomic, readonly) CGSize contentSize;
- (void)addArrangedNode:(SKNode *)node;
- (void)addArrangedNode:(SKNode *)node layoutBounds:(CGRect)bounds;
- (void)setLayoutBounds:(CGRect)bounds forArrangedNode:(SKNode *)node;
// Sets the local line to centre on while reserving the node's full layout bounds.
- (void)setVerticalCenter:(CGFloat)center forArrangedNode:(SKNode *)node;
// Refresh after text, font, size or wrapping changes. The stack's origin is its
// vertical centre; horizontal alignment chooses its leading, centre or trailing edge.
- (void)layout;
@end

// Arranges visible children from the top left and reports their combined size.
@interface UIVerticalStack : SKNode
@property (nonatomic) CGFloat spacing;
@property (nonatomic, copy) NSArray<SKNode *> *arrangedNodes;
@property (nonatomic, readonly) CGSize contentSize;
- (void)layout;
@end

// A data source supplies items. The template configures or creates a row for each item.
typedef SKNode * (^UIRowTemplate)(id item, SKNode *reusableRow, CGFloat width);
@interface UIDataList : UIVerticalStack
- (instancetype)initWithRowTemplate:(UIRowTemplate)rowTemplate;
@property (nonatomic, copy) NSArray *items;
@property (nonatomic) CGFloat maximumWidth;
@end

// A reusable checkbox and wrapping text row.
@interface UIStatusRow : UIHorizontalStack
- (instancetype)initWithFont:(NSString *)font size:(CGFloat)size;
- (void)showText:(NSString *)text status:(ObjectiveStatus)status color:(SKColor *)color;
- (void)layoutWithWidth:(CGFloat)width;
@end

// The HUD and debrief place this widget at their available top-left corner.
// It lays out the heading and every objective, including wrapped labels.
@interface UIObjectiveList : UIVerticalStack
- (instancetype)initWithTitle:(NSString *)title fontSize:(CGFloat)size;
@property (nonatomic, copy) NSArray<ObjectiveReadout *> *items;
@property (nonatomic) CGFloat maximumWidth;
@end

// Shows the career total and marks points earned from the current result.
@interface UIResultScore : UIHorizontalStack
- (instancetype)initWithTotal:(NSUInteger)total earned:(NSUInteger)points fontSize:(CGFloat)size width:(CGFloat)width;
@end

// Draws a ReportModel (Common.h) as a column `width` wide, hanging from its
// origin. Debrief, campaign end and match results are this view with different
// models; the view owns every size, gap and colour.
@interface UIReportView : SKNode
- (instancetype)initWithReport:(ReportModel *)report width:(CGFloat)width compact:(BOOL)compact;
@property (nonatomic, readonly) ReportModel *report;
@property (nonatomic, readonly) CGSize contentSize;
// The node drawn for the first block of a kind, for a screen's entrance effects.
- (SKNode *)nodeForKind:(ReportBlockKind)kind;
@end

// A translucent shade over the live menu sky.
SKNode *UIResultsBackdrop(CGSize size);

// Framed entries shared by game browsers, rosters and match results. Geometry
// and typography belong to the row; the caller supplies content and selection.
@interface UIListRow : SKNode
- (instancetype)initWithRect:(CGRect)rect title:(NSString *)title detail:(NSString *)detail
                     compact:(BOOL)compact selected:(BOOL)selected;
@property (nonatomic, readonly) CGRect rect;
@property (nonatomic, readonly) SKShapeNode *plate;
@property (nonatomic, readonly) SKLabelNode *titleLabel, *detailLabel;
- (void)registerHover:(UIHover *)hover;
@end

// Draws a ListModel (Common.h) in a region: the heading on top, then the rows,
// then the message (which has the region to itself when there are no rows).
// A scrolling list keeps full-height rows and shows the window around the
// selection; a fitted list shows every row, in columns and shorter if it must.
typedef NS_ENUM(NSInteger, UIListStyle) { UIListScrolling, UIListFitted };
@interface UIListView : SKNode
- (instancetype)initWithList:(ListModel *)list region:(CGRect)region style:(UIListStyle)style compact:(BOOL)compact;
@property (nonatomic, readonly) ListModel *list;
@property (nonatomic, readonly) CGRect rowsRect;                        // the rows drawn, together
@property (nonatomic, readonly) NSArray<NSValue *> *rowRects;           // boxed, one per row drawn
@property (nonatomic, readonly) NSArray<SKLabelNode *> *titleLabels;
@property (nonatomic, readonly) SKLabelNode *messageLabel;
// The entry under a point in the view's coordinates, or NSNotFound.
- (NSUInteger)entryAt:(CGPoint)point;
- (void)registerHover:(UIHover *)hover;
@end

// Draws a MissionListModel (Common.h) as full-width rows hanging from the top
// of `region`, in content coordinates for a TextViewport.
@interface UIMissionRows : SKNode
- (instancetype)initWithList:(MissionListModel *)list region:(CGRect)region compact:(BOOL)compact;
@property (nonatomic, readonly) NSArray<NSValue *> *rowRects;       // boxed, one per mission
@end

// Draws a MonitorModel's header lines across [left, right] under `top`; the
// page's content goes below `contentTop`.
@interface UIMonitorHeader : SKNode
- (instancetype)initWithMonitor:(MonitorModel *)monitor left:(CGFloat)left right:(CGFloat)right top:(CGFloat)top;
@property (nonatomic, readonly) SKLabelNode *titleLabel, *locationLabel, *channelLabel, *counterLabel;
@property (nonatomic, readonly) CGFloat contentTop;
@end

// Clips a report and shows a scrollbar when its content extends below the region.
@interface TextViewport : SKNode
- (instancetype)initWithRect:(CGRect)rect content:(SKNode *)content;
@property (nonatomic, readonly) CGRect rect;
@property (nonatomic, readonly) CGFloat limit;   // how far the content can scroll; 0 if it fits
@property (nonatomic, readonly) SKNode *content;
- (void)showOffset:(CGFloat)offset;
@end

// A centered, wrapping status message constrained to a screen's content area.
@interface UIEmptyState : SKNode
- (instancetype)initWithRegion:(CGRect)region text:(NSString *)text compact:(BOOL)compact;
@property (nonatomic, readonly) SKLabelNode *label;
@end

// The engine's flight options and fixed bindings, reused in the menu and pause.
// The title stays visible while the body scrolls on small screens.
@interface ControlsPanel : SKNode <ScreenInput>
@property (nonatomic, strong) Input *input;
@property (nonatomic) BOOL touchNavigationEnabled;
@property (nonatomic) BOOL showsSoundSetting;
- (void)layoutForSize:(CGSize)size insets:(ScreenInsets)insets;
- (BOOL)handle:(InputAction)actions; // YES when Back is chosen
@property (nonatomic, readonly) CGRect scrollRect;
@property (nonatomic, readonly) NSArray<NSValue *> *settingRects; // in scrollContent's coordinates
@property (nonatomic, readonly) CGFloat scrollOffset;
@property (nonatomic, readonly) SKNode *scrollContent;
@property (nonatomic, readonly) UISettingsForm *form;
- (void)showBindings;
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

// MARK: - MonitorSignal

// Briefing monitor interference, optionally keeping transparent surroundings.
SKShader *UIMonitorSignalShader(BOOL preserveAlpha);

// MARK: - PauseMenu

typedef NS_ENUM(NSInteger, PauseCommand) {
    PauseCommandNone, PauseCommandResume, PauseCommandSound,
    PauseCommandRestart, PauseCommandMissions
};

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

// MARK: - ScreenHost

// Which screen is up, and the change from one to the next: the outgoing
// screen plays its exit (UIMotionScene) before the next one is installed; if
// another change arrives meanwhile, the newest wins. Frame thread only.
@interface ScreenHost : NSObject

// `install` puts a screen on the view (the host hops to the main thread) and
// then removes `cover` (the backdrop that hid the gap) from the old one.
- (instancetype)initWithScreen:(SKScene *)first install:(void (^)(SKScene *screen, SKNode *cover))install;

@property (nonatomic, readonly) SKScene *shown;
// Called with the incoming screen just before its entrance, to give it what it
// needs to lay out as it will be shown (the view's safe area). A screen that
// has to lay out again once it is on the view rebuilds without its entrance.
@property (nonatomic, copy) void (^prepare)(SKScene *screen);
// YES while a screen is playing its exit; input should be held back.
@property (nonatomic, readonly) BOOL changing;

// The incoming screen's backdrop (-motionBackdropWithSize:), if it has one,
// is added under the outgoing screen's content while that content animates away.
- (void)present:(SKScene *)next time:(double)now;
// Runs `then` after `seconds` of exit animation, on a later -pump:.
- (void)after:(NSTimeInterval)seconds then:(void (^)(void))then time:(double)now;
// Call once per frame.
- (void)pump:(double)now;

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

// MARK: - UITheme

typedef struct { CGFloat r, g, b; } UIRGB;

// The interface theme, from Resources/UI/theme.json:
//
//   { "style":   "neon",                               UISkinStyle; optional
//     "colors":  { "ink": [0.55, 0.95, 0.85], … },     linear 0..1 RGB
//     "fonts":   { "interface": "Oxanium-Regular", … },  PostScript names
//     "metrics": { "cornerRadius": 10, … },
//     "motion":  "full",                                UIMotionStyle; optional
//     "gunsight": "crosshair" }                         UIGunsightStyle; optional
//
// The roles: ink (phosphor text and outlines), accent (the filled button and
// the highlighted choice), amber (emphasis), red
// (danger); panel, background and map fills; the console variant's steel,
// copper edge and glass; menu night/title for the main menu. Fonts: mono and
// monoBold for cockpit telemetry, interface/interfaceBold/body/bodyMedium for
// the front end. UIStyle below names each one (UIInk, UIInterfaceFont, …).
//
// A missing key logs once and draws magenta / Menlo / 0, so it is easy to
// spot; Tools/validate_strings.py checks that the file has every key UIStyle uses.
// Thread-safe; loads once on first use.

// How much the front end moves. A game picks its style with "motion" in its
// UI/theme.json; the system "reduce motion" setting turns it down to none.
typedef NS_ENUM(NSInteger, UIMotionStyle) {
    UIMotionStyleFull,   // the default: decode, glitch, scan sweeps, beam-drawn panels
    UIMotionStyleFade,   // entrances fade in with the same timing; nothing scrambles or sweeps
    UIMotionStyleNone,   // everything appears in place
};

// The chase view's gunsight. A game picks it with "gunsight" in its UI/theme.json.
typedef NS_ENUM(NSInteger, UIGunsightStyle) {
    UIGunsightCrosshair,     // the default: a crosshair far down the line of fire, as a shooter draws one
    UIGunsightRingAndBead,   // a metal ring ahead of the cowling and a bead on a post beyond it
};

UIRGB UIThemeColor(NSString *name);
NSString *UIThemeFont(NSString *name);
CGFloat UIThemeMetric(NSString *name);
// "motion": "full" (default), "fade" or "none"; see UIMotionStyle.
UIMotionStyle UIThemeMotion(void);
// "gunsight": "crosshair" (default) or "ringAndBead"; see UIGunsightStyle.
UIGunsightStyle UIThemeGunsight(void);

// MARK: - UIStyle

// The palette, fonts and metrics, from Resources/UI/theme.json (see UITheme above).
#define UIInk UIThemeColor(@"ink")
#define UIAmber UIThemeColor(@"amber")
#define UIRed UIThemeColor(@"red")
#define UIBlue UIThemeColor(@"blue")
#define UIFriendly UIThemeColor(@"friendly")
#define UIHUDNeutral UIThemeColor(@"hudNeutral")
#define UIPickup UIThemeColor(@"pickup")
#define UIShield UIThemeColor(@"shield")
#define UIReticle UIThemeColor(@"reticle")
#define UIBoost UIThemeColor(@"boost")
#define UIYellow UIThemeColor(@"yellow")
#define UIBackground UIThemeColor(@"background")
#define UIPanel UIThemeColor(@"panel")
#define UIMap UIThemeColor(@"map")
#define UIBlack UIThemeColor(@"black")
#define UIWhite UIThemeColor(@"white")
#define UIField UIThemeColor(@"field")
#define UIConsoleSteel UIThemeColor(@"consoleSteel")
#define UIConsoleEdge UIThemeColor(@"consoleEdge")
#define UIConsoleGlass UIThemeColor(@"consoleGlass")
#define UIMenuNight UIThemeColor(@"menuNight")
#define UIMenuTitle UIThemeColor(@"menuTitle")
#define UIMonoFont UIThemeFont(@"mono")
#define UIMonoBoldFont UIThemeFont(@"monoBold")
#define UIInterfaceFont UIThemeFont(@"interface")
#define UIInterfaceBoldFont UIThemeFont(@"interfaceBold")
#define UIBodyFont UIThemeFont(@"body")
#define UIBodyMediumFont UIThemeFont(@"bodyMedium")
#define UICornerRadius UIThemeMetric(@"cornerRadius")

static inline SKColor *UIColorWithOpacity(UIRGB color, CGFloat opacity) {
    return [SKColor colorWithRed:color.r green:color.g blue:color.b alpha:opacity];
}

static inline SKLabelNode *UIMonoLabel(CGFloat size, SKColor *color, SKLabelHorizontalAlignmentMode horizontal,
                                      SKLabelVerticalAlignmentMode vertical) {
    SKLabelNode *label = [SKLabelNode labelNodeWithFontNamed:UIMonoFont];
    label.fontSize = size;
    label.fontColor = color;
    label.horizontalAlignmentMode = horizontal;
    label.verticalAlignmentMode = vertical;
    return label;
}

static inline SKLabelNode *UIInterfaceLabel(CGFloat size, SKColor *color, SKLabelHorizontalAlignmentMode horizontal,
                                           SKLabelVerticalAlignmentMode vertical) {
    SKLabelNode *label = UIMonoLabel(size, color, horizontal, vertical);
    label.fontName = UIInterfaceFont;
    return label;
}

// Font and wrapping changes can offset SpriteKit's nominal centre. Align the
// measured glyph bounds, including multi-line setting titles and hints.
static inline void UICenterLabelVertically(SKLabelNode *label, CGFloat y) {
    label.position = PointAdd(label.position, CGPointMake(0, y - CGRectGetMidY(label.frame)));
}

// Action surfaces, readouts, and their hover outlines share rounded corners.
static inline CGPathRef UICreateRoundedControlPath(CGRect rect) CF_RETURNS_RETAINED {
    CGFloat radius = MAX(0, MIN(UICornerRadius, MIN(CGRectGetWidth(rect), CGRectGetHeight(rect)) / 2));
    return CGPathCreateWithRoundedRect(rect, radius, radius, NULL);
}

static inline SKShapeNode *UIRoundedShape(CGRect rect, SKColor *stroke, SKColor *fill) {
    CGPathRef path = UICreateRoundedControlPath(rect);
    SKShapeNode *shape = [SKShapeNode shapeNodeWithPath:path];
    CGPathRelease(path);
    shape.strokeColor = stroke;
    shape.fillColor = fill;
    shape.lineWidth = 1;
    return shape;
}

static inline SKLabelNode *UIButtonLabel(NSString *text, CGFloat fontSize, CGPoint at) {
    SKLabelNode *label = UIInterfaceLabel(fontSize, UIColorWithOpacity(UIInk, 1), SKLabelHorizontalAlignmentModeCenter,
                                   SKLabelVerticalAlignmentModeCenter);
    label.fontName = UIInterfaceBoldFont;
    label.position = at;
    label.text = text;
    UICenterLabelVertically(label, at.y);
    return label;
}

// SpriteKit does not consistently truncate single-line labels using
// preferredMaxLayoutWidth. Fit the actual glyph bounds, without shrinking type.
static inline void UIFitControlLabel(SKLabelNode *label, CGFloat width) {
    NSString *text = label.text ?: @"";
    while (CGRectGetWidth(label.frame) > MAX(1, width) && text.length) {
        NSRange last = [text rangeOfComposedCharacterSequenceAtIndex:text.length - 1];
        text = [text substringToIndex:last.location];
        label.text = text.length ? [text stringByAppendingString:@"…"] : @"";
    }
}

// SpriteKit centres a multiline label's block; paragraph alignment centres
// each individual line inside that block.
void UISetCenteredButtonText(SKLabelNode *label, NSString *text);
// Preserve SpriteKit's glyph layout when a readout still displays the same value.
BOOL UISetLabelText(SKLabelNode *label, NSString *text);
void UIFitMultilineButtonLabel(SKLabelNode *label, NSString *text, NSUInteger lines, CGFloat height);

// Readouts use a slightly stronger edge than action controls.
static inline SKShapeNode *UIReadoutPanel(CGRect rect, SKColor *stroke, SKColor *fill) {
    SKShapeNode *panel = UIRoundedShape(rect, stroke, fill);
    panel.lineWidth = 1.5;
    return panel;
}

static inline void UISetRoundedBar(SKShapeNode *bar, CGFloat width, CGFloat height) {
    CGPathRef path = UICreateRoundedControlPath(CGRectMake(0, 0, MAX(0, width), height));
    bar.path = path;
    CGPathRelease(path);
}

// MARK: - UISkin

// How the theme draws its controls: "style" ("neon", the default, or
// "heritage") and the "accent" colour in UI/theme.json. The styles are
// ScreenSkinStyle's (ScreenTree.h), the same list Arcline picks from. Every
// button, row and panel on every screen is one of these, so a game changes
// its look in its theme and nowhere else.
typedef ScreenSkinStyle UISkinStyle;
UISkinStyle UIThemeStyle(void);
#define UIAccent UIThemeColor(@"accent")
#define UISelectionCyan UIThemeColor(@"selectionCyan")

typedef NS_ENUM(NSInteger, UIButtonLook) {
    UIButtonQuiet,      // an outline tinted with the ink: an ordinary choice
    UIButtonAccent,     // an outline tinted with the accent: a value that can change
    UIButtonFilled,     // the accent itself: the main action, or the highlighted choice
};
// The skin's button, with its label centred on up to `lines` lines.
SKShapeNode *UISkinButton(CGRect rect, NSString *text, UIButtonLook look, CGFloat fontSize, NSUInteger lines);
// The same surface without a label, for a control that draws its own content.
SKShapeNode *UISkinSurface(CGRect rect, UIButtonLook look);
SKShapeNode *UISkinSurfaceWithAccent(CGRect rect, UIButtonLook look, UIRGB accent);
SKShapeNode *UISkinToolbarFocusRing(CGRect control, UIRGB accent);
// The skin's card: the surface behind a row, a panel or a group of readouts.
// The selected card takes the accent.
SKShapeNode *UISkinCard(CGRect rect, BOOL selected);
SKShapeNode *UISkinCardWithAccent(CGRect rect, BOOL selected, UIRGB accent);
// A capsule holding a value, such as the credits in a toolbar. Its origin is its centre.
SKNode *UISkinPill(NSString *text, CGFloat height);
SKNode *UISkinPillWithAccent(NSString *text, CGFloat height, UIRGB accent);
SKNode *UISkinPillWithColors(NSString *text, CGFloat height, UIRGB accent, UIRGB textColor);
CGFloat UISkinPillWidth(NSString *text, CGFloat height);
// A shade of the background that is full at its top edge and gone at its
// bottom: it keeps controls readable over art without boxing them in.
// Its origin is its bottom left corner.
SKSpriteNode *UISkinScrim(CGSize size, CGFloat opacity);
// The same shade turned on its side: full at its left edge and gone at its right,
// behind a column of controls that stands on a painting.
SKSpriteNode *UISkinSideScrim(CGSize size, CGFloat opacity);
// The colour of text on a filled button.
SKColor *UISkinOnAccent(void);

// MARK: - UIMotion

// Motion for the front end: one vocabulary of timings, curves and effects so
// every screen powers up, changes and powers down the same way. Screens are
// rebuilt from scratch on each change, so effects are fire-and-forget actions
// attached to the freshly built nodes, and everything starts from its final
// layout (an effect only ever offsets, scales, hides or rewrites a node).

typedef NS_ENUM(NSInteger, UICurve) {
    UICurveLinear,
    UICurveOut,        // cubic ease-out: things arriving
    UICurveIn,         // cubic ease-in: things leaving
    UICurveInOut,
    UICurveOutExpo,    // fast snap that settles: beams, lock-ons
    UICurveOutBack,    // slight overshoot: selection nudges
};

// How a screen came to be rebuilt; screens pick their effects from this.
typedef NS_ENUM(NSInteger, UITransition) {
    UITransitionNone,     // relayout (resize): no motion
    UITransitionIntro,    // the screen powers up
    UITransitionPage,     // same screen, next page of content
    UITransitionSelect,   // the highlighted item moved
};

static const NSTimeInterval UIMotionQuick = 0.14;
static const NSTimeInterval UIMotionBase = 0.28;
static const NSTimeInterval UIMotionSlow = 0.55;

// Front-end scenes that play an entrance when the host shows them and an
// exit before it takes them down.
@protocol UIMotionScene <NSObject>
// Called just before the scene goes on screen: rebuild and play the entrance.
- (void)motionEnter;
// Start the exit and return how long it runs, in scene time.
- (NSTimeInterval)motionExit;
@optional
// What the scene shows behind its content as it enters, at full opacity.
// ScreenHost lays it under the outgoing screen while that one exits, so the
// view behind the overlays never shows through between two screens. A scene
// that has one shows its own backdrop at full opacity from its first frame.
- (SKNode *)motionBackdropWithSize:(CGSize)size;
@end

// The style in force: the ui_motion cvar, else none when motion is reduced
// (ui_reduceMotion, then the system setting), else the theme's.
UIMotionStyle UIMotionCurrentStyle(void);
// Anything short of full motion: screens skip their own flourishes (drifting
// art, selection kicks) and the effects below fade or jump to their end state.
BOOL UIMotionReduced(void);
// The ui_timescale cvar plays all front-end motion that many times slower.
double UIMotionTimeScale(void);

SKAction *UIEased(SKAction *action, UICurve curve);
SKAction *UIAfter(NSTimeInterval delay, SKAction *action);

// Reparent node under a holder positioned at pivot (in the parent's space),
// keeping its place in the draw order, so it can scale around pivot.
SKNode *UIMotionPivot(SKNode *node, CGPoint pivot);

// Slide in from offset while fading up.
void UIMotionSlideIn(SKNode *node, CGVector offset, NSTimeInterval delay, NSTimeInterval duration);
// Strobe up to full opacity like a tube striking.
void UIMotionFlickerIn(SKNode *node, NSTimeInterval delay);
// Monospaced text resolves left to right out of scrambled glyphs.
void UIMotionDecode(SKLabelNode *label, NSTimeInterval delay, NSTimeInterval duration);
// Wrapped text types on at charsPerSecond without reflowing (unrevealed
// characters are laid out but clear). Returns when the last one lands.
NSTimeInterval UIMotionTypeOn(SKLabelNode *label, NSTimeInterval delay, CGFloat charsPerSecond);
// Dialogue adds a phosphor block caret and a brief carriage-return trail at
// wrapped and explicit line breaks. Uses the same finish/skip controls.
NSTimeInterval UIMotionDialogueTypeOn(SKLabelNode *label, NSTimeInterval delay, CGFloat charsPerSecond);
// Adjust the block and return trail within a scene's paragraph baseline.
void UIMotionOffsetDialogueCaret(SKLabelNode *label, CGFloat y);
// Draws ranges (NSValue of NSRange) of the label's text in color, and keeps
// them while the text types on. Call after setting text, before typing.
void UIMotionHighlight(SKLabelNode *label, NSArray<NSValue *> *ranges, SKColor *color);
BOOL UIMotionIsTyping(SKLabelNode *label);
void UIMotionFinishTyping(SKLabelNode *label);
// Chromatic split and flicker. Intro resolves the label; a burst is a short
// disturbance on a label that stays visible.
void UIMotionGlitchIn(SKLabelNode *label, NSTimeInterval delay, NSTimeInterval duration, SKColor *split);
void UIMotionGlitchBurst(SKLabelNode *label, NSTimeInterval duration, CGFloat strength, SKColor *split);

// A bright line with a fading trail crosses rect (upward or downward).
void UIMotionSweep(SKNode *parent, CGRect rect, SKColor *color, BOOL downward,
                   NSTimeInterval delay, NSTimeInterval duration);
// A glowing horizontal beam drawn across [x0, x1] at y; grows from x0.
SKSpriteNode *UIMotionBeam(SKNode *parent, CGFloat x0, CGFloat x1, CGFloat y, SKColor *color);

// Panels are drawn by a beam: it runs along the top edge from the anchored
// side, then the panel drops open beneath it. Returns the panel's holder
// (pivoted on its top edge) and, through ready, when content can appear.
SKNode *UIMotionDrawPanel(SKNode *panel, CGRect rect, SKColor *beam, BOOL fromRight,
                          NSTimeInterval delay, NSTimeInterval *ready);
// The reverse, on a holder from UIMotionDrawPanel. Removes it when done.
NSTimeInterval UIMotionClosePanel(SKNode *holder, CGRect rect, SKColor *beam, BOOL toRight);

// Reveal node top-down behind a scan line, clipped to rect.
void UIMotionWipe(SKNode *node, CGRect rect, SKColor *line, NSTimeInterval delay, NSTimeInterval duration);
// Fade out with a stutter and drift, then remove (for content being replaced).
NSTimeInterval UIMotionDismiss(SKNode *node, CGVector drift, NSTimeInterval duration);
// A tube switching off: the stage collapses to a line, then a point.
NSTimeInterval UIMotionPowerDown(SKNode *stage, CGSize size);

// Pointer hover for a screen's buttons: each lights up as the pointer
// arrives and dims as it leaves. Register buttons on every rebuild.
@interface UIHover : NSObject
// The latest pointer position, applied at the next -updateInScene:; (-1, -1)
// when it leaves the view. Same thread as the screen (see ScreenInput in Input.h).
- (void)queuePointAtFraction:(CGPoint)point;
- (void)reset;
// button's children must be laid out in the same space as rect.
- (void)addButton:(SKNode *)button rect:(CGRect)rect accent:(UIRGB)accent;
// Lights a custom outline instead of the rounded action shape. Pass a path of
// the caller's own, never one read back from a node on screen: reading a live
// shape node's path races the renderer.
- (void)addButton:(SKNode *)button rect:(CGRect)rect accent:(UIRGB)accent outline:(CGPathRef)outline;
- (void)addButton:(SKNode *)button rect:(CGRect)rect accent:(UIRGB)accent outline:(CGPathRef)outline
    hoverChanged:(void (^)(BOOL hovered))changed;
// Render thread, once per frame.
- (void)updateInScene:(SKScene *)scene;
@end

// MARK: - UIScreen

// A screen drawn from its tree (UI/screens/<name>.json, ScreenTree.h): the
// toolbar, the grids, and a view for each List, Menu and Report. A scene
// builds one on every rebuild with its values, receives actions through the
// delegate, and puts its own content only into the frames of View nodes.
// This is the only place a toolbar is made, so no scene can restyle one.
@class UIScreenView;
@protocol UIScreenDelegate <NSObject>
// A toolbar button was chosen; `action` is the one its node names.
- (void)screen:(UIScreenView *)screen performAction:(NSString *)action;
@optional
// A row of the List, or a button of the Menu, with this "id" was chosen.
- (void)screen:(UIScreenView *)screen chooseItem:(NSUInteger)index of:(NSString *)identifier;
@end

@interface UIScreenView : SKNode
// `values` holds a string for each "$name" text, a number for each "$name"
// flag, and for each data source what its view draws: a ListModel for a List,
// MenuChoices for a Menu, a ReportModel for a Report, a string for a Readout.
// nil when the tree is missing or breaks the language. Add it at the origin.
+ (instancetype)screenNamed:(NSString *)name size:(CGSize)size insets:(ScreenInsets)insets
                     values:(NSDictionary<NSString *, id> *)values delegate:(id<UIScreenDelegate>)delegate;
+ (instancetype)screenNamed:(NSString *)name size:(CGSize)size insets:(ScreenInsets)insets
                     values:(NSDictionary<NSString *, id> *)values accent:(UIRGB)accent delegate:(id<UIScreenDelegate>)delegate;
@property (nonatomic, readonly) BOOL compact;
@property (nonatomic, readonly) CGRect bar, body;       // the toolbar's plate and the region under it
// The frame of the node with this "id", or of the button with this "action";
// CGRectNull when there is none or it is hidden.
- (CGRect)frameOf:(NSString *)name;
// What draws the node with this "id": a UIListView, a UIReportView, or the Menu's buttons.
- (SKNode *)viewOf:(NSString *)identifier;

// Pointer input, in the screen's coordinates. A click on a button, a row or a
// menu choice reaches the delegate and returns YES.
- (BOOL)activateAt:(CGPoint)point;
- (BOOL)activateAction:(NSString *)action;
- (void)focusAction:(NSString *)action;
// Enabled toolbar actions in reading order, with wrap at either end.
- (NSString *)toolbarActionAfter:(NSString *)action step:(NSInteger)step;
- (void)beginAt:(CGPoint)point;
- (void)endPress;
// Scrolls the Report under the point; NO when there is none there.
- (BOOL)scrollBy:(CGFloat)delta at:(CGPoint)point;
- (void)registerHover:(UIHover *)hover;

// The toolbar's parts, for a scene's entrance.
@property (nonatomic, readonly) NSArray<SKNode *> *controls;    // its buttons, leading first
@property (nonatomic, readonly) SKLabelNode *titleLabel, *kickerLabel;
// The buttons drop in from above in turn and the title decodes.
- (void)revealAfter:(NSTimeInterval)delay;
@end
