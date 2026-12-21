#import <UIKit/UIKit.h>
#import <SceneKit/SceneKit.h>
#import "ScreenTree.h"
#import "../car/Car.h"
#import "../economy/Economy.h"
#import "../game/Game.h"
#import "../track/Track.h"

NS_ASSUME_NONNULL_BEGIN

// MARK: - Shop artwork
// Cutouts shared by the workshop and the performance upgrade list.
UIImage * _Nullable ShopPartArtwork(CarPart part);
UIImage * _Nullable ShopUpgradeArtwork(UpgradeKind kind);

// MARK: - Skin
// Describes the controls' style, colours and system symbols.
@interface Skin : NSObject
@property(class, nonatomic, readonly) ScreenSkinStyle style;
@property(class, nonatomic, readonly) CGFloat cornerRadius;
+ (UIColor *)color:(NSString *)name;
+ (NSString *)symbol:(NSString *)icon;
+ (void)glow:(CALayer *)layer color:(UIColor *)color on:(BOOL)on;
@end

// MARK: - UI
// Shared type, colours and compositional helpers for every menu.
@interface UI : NSObject
@property(class, nonatomic, readonly) UIColor *cyan, *magenta, *amber, *ink, *panel, *dim;
+ (UIFont *)font:(CGFloat)size weight:(UIFontWeight)weight wide:(BOOL)wide;
+ (UIFont *)digits:(CGFloat)size weight:(UIFontWeight)weight;
+ (UIColor *)color:(simd_float3)color;
+ (UILabel *)label:(NSString *)text
              font:(UIFont *)font
             color:(UIColor *)color
             align:(NSTextAlignment)alignment;
+ (NSString *)time:(nullable NSNumber *)time;
+ (NSString *)ordinal:(NSInteger)number;
@end

// MARK: - UI composition
// Common menu colours and layout helpers.
// A select press triggers the same action as a tap on iPhone.
#if TARGET_OS_TV
#define RacePrimaryAction UIControlEventPrimaryActionTriggered
#else
#define RacePrimaryAction UIControlEventTouchUpInside
#endif

typedef NS_ENUM(NSInteger, RaceFeedbackStyle) {
    RaceFeedbackStyleLight, RaceFeedbackStyleMedium, RaceFeedbackStyleHeavy,
    RaceFeedbackStyleSoft, RaceFeedbackStyleRigid,
};

@interface UI (Components)
@property(class, nonatomic, readonly) UIColor *card, *cardRaised, *hairline, *faint, *green;
+ (UILabel *)caps:(NSString *)text size:(CGFloat)size color:(UIColor *)color;
+ (UILabel *)body:(NSString *)text size:(CGFloat)size color:(UIColor *)color;
+ (nullable UIImage *)symbol:(NSString *)name size:(CGFloat)size weight:(UIImageSymbolWeight)weight;
+ (void)haptic:(RaceFeedbackStyle)style intensity:(nullable NSNumber *)intensity;
+ (UIStackView *)stack:(NSArray<UIView *> *)views
                  axis:(UILayoutConstraintAxis)axis
               spacing:(CGFloat)spacing
             alignment:(UIStackViewAlignment)alignment;
+ (UIScrollView *)scrollColumn:(UIView *)content centered:(BOOL)centered;
+ (UIScrollView *)shopColumn:(UIView *)content;
+ (UIStackView *)columns:(UIView *)leading
                trailing:(UIView *)trailing
            leadingShare:(CGFloat)share
                 spacing:(CGFloat)spacing
               alignment:(UIStackViewAlignment)alignment;
@end

// MARK: - ScreenMenuItem
// One button of a menu, identified independently of its position.
@interface ScreenMenuItem : NSObject<NSCopying>
@property(nonatomic, readonly, copy) NSString *id, *title;
@property(nonatomic) BOOL enabled;
- (instancetype)initWithID:(NSString *)identifier title:(NSString *)title enabled:(BOOL)enabled;
@end

@class ScreenTreeView;
// MARK: - ScreenTreeDelegate
// Receives toolbar and menu choices from a screen tree.
@protocol ScreenTreeDelegate<NSObject>
#if TARGET_OS_TV
- (void)showCredits;
#endif
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action;
- (void)screen:(ScreenTreeView *)screen choose:(NSInteger)index of:(NSString *)identifier;
@end

// MARK: - ScreenTreeView
// Draws and binds a checked screen tree with UIKit.
#if TARGET_OS_TV
// Shared Kestrel couch-scale coordinates for UIKit chrome, not the 3D world.
void RaceLayoutTVView(UIView *content, UIView *host);
#endif
@interface ScreenTreeView : UIView
@property(nonatomic, weak, nullable) id<ScreenTreeDelegate> delegate;
@property(nonatomic, copy) NSDictionary<NSString *, id> *values;
#if TARGET_OS_TV
- (void)connectMenu:(NSString *)identifier toToolbarAction:(NSString *)action;
#endif
- (nullable UIButton *)primaryButton;
- (nullable UIButton *)buttonForMenu:(NSString *)identifier index:(NSInteger)index;
- (nullable instancetype)initNamed:(NSString *)name
                            values:(NSDictionary<NSString *, id> *)values
                             views:(NSDictionary<NSString *, UIView *> *)views;
@end

// MARK: - ScreenController
// A menu screen binds a tree, takes its actions and supplies its view content.
@interface ScreenController : UIViewController<ScreenTreeDelegate>
@property(nonatomic, readonly, nullable) ScreenTreeView *screen;
- (nullable UIButton *)defaultActionButton;
- (BOOL)activateDefaultAction;
- (void)show:(NSString *)name
      values:(NSDictionary<NSString *, id> *)values
       views:(NSDictionary<NSString *, UIView *> *)views;
@end

// MARK: - BackdropView
// The deep blue-black menu backdrop with a faint glow.
@interface BackdropView : UIView
@end

// Shared TV focus indicator. Selection and primary-action colors remain independent.
@interface RaceFocusButton : UIButton
@end
UIButton *RaceMakeButton(UIButtonType type);

// MARK: - GlowButton
// A thumb-sized button, filled for the main action and outlined otherwise.
@interface GlowButton : RaceFocusButton
@property(nonatomic, copy, nullable) void (^onTap)(void);
- (instancetype)initWithTitle:(NSString *)title tint:(UIColor *)tint filled:(BOOL)filled size:(CGFloat)size;
- (void)setTitleText:(NSString *)title;
- (void)restyleTint:(UIColor *)tint filled:(BOOL)filled;
@end

// MARK: - TrackMapView
// Draws a track outline and its racer dots.
@interface TrackMapView : UIView
@property(nonatomic, strong) UIColor *lineColor;
- (void)setTrack:(TrackPath *)path every:(NSInteger)stride;
- (void)setDots:(NSData *)items;
@end

// MARK: - CircleButton
// A round icon button for back, settings and close.
@interface CircleButton : RaceFocusButton
@property(nonatomic, copy, nullable) void (^onTap)(void);
- (instancetype)initWithSymbol:(NSString *)symbol size:(CGFloat)size;
@end

// MARK: - CreditsPill
// Displays the current credit balance in a compact pill.
#if TARGET_OS_TV
@interface CreditsPill : RaceFocusButton
#else
@interface CreditsPill : UIView
#endif
+ (CGFloat)width:(NSInteger)value;
- (void)show:(NSInteger)value;
@end

// MARK: - ClassBadge
// Displays a car's performance class and index.
@interface ClassBadge : UIView
- (void)set:(CarSpec *)spec;
- (void)setClass:(CarClass)carClass text:(NSString *)text;
@end

// MARK: - StatBars
// Draws a car's ratings and optional upgrade preview.
@interface StatBars : UIView
@property(nonatomic, strong) UIColor *tint;
- (instancetype)initWithCompact:(BOOL)compact showsComparison:(BOOL)showsComparison;
- (void)set:(NSArray<NSNumber *> *)ratings
     preview:(nullable NSArray<NSNumber *> *)preview
  comparison:(nullable NSArray<NSNumber *> *)comparison
        tint:(nullable UIColor *)tint
    animated:(BOOL)animated;
@end

// MARK: - CardView
// A framed menu card that owns its content inset.
@interface CardView : UIView
- (instancetype)initWithRaised:(BOOL)raised;
- (void)fillWith:(UIView *)content inset:(CGFloat)inset;
@end

// MARK: - TileButton
// An icon and title tile with a tap callback.
@interface TileButton : RaceFocusButton
@property(nonatomic, copy, nullable) void (^onTap)(void);
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint;
@end

// MARK: - PageDots
// Indicates the selected page of a horizontally scrolling gallery.
@interface PageDots : UIView
- (void)setCount:(NSInteger)count current:(NSInteger)current;
@end

// MARK: - SegmentSwitch
// A compact selectable row of text segments.
@interface SegmentSwitch : UIControl
@property(nonatomic, readonly) NSInteger selectedIndex;
@property(nonatomic, copy, nullable) void (^onChange)(NSInteger index);
- (instancetype)initWithTitles:(NSArray<NSString *> *)titles;
- (void)select:(NSInteger)index notify:(BOOL)notify;
@end

// MARK: - SheetController
// Presents a centered modal sheet and confirmation actions.
@interface SheetController : UIViewController
@property(nonatomic, copy, nullable) void (^onDismiss)(void);
- (instancetype)initWithContent:(UIView *)content;
- (void)closeThen:(nullable void (^)(void))action;
+ (instancetype)confirmTitle:(NSString *)title
                     message:(NSString *)message
                     confirm:(NSString *)confirm
                        tint:(UIColor *)tint
                      cancel:(nullable NSString *)cancel
                      action:(void (^)(void))action;
@end

// MARK: - Toast
// Shows a temporary message over a view.
@interface Toast : NSObject
+ (void)show:(NSString *)text in:(UIView *)view color:(UIColor *)color;
@end

// MARK: - HUDView
// Displays racing readouts, map, messages and control instructions.
@interface HUDView : UIView
- (void)setTrack:(TrackPath *)path;
- (void)update:(HUDState *)state;
- (void)flash:(NSString *)text color:(UIColor *)color hold:(NSTimeInterval)hold;
- (void)announce:(NSString *)text color:(UIColor *)color hold:(NSTimeInterval)hold;
- (void)setControlHint:(NSString *)text;
- (void)setHintVisible:(BOOL)visible;
@end

// MARK: - ResultLine
// One coloured title and value in a race result panel.
@interface ResultLine : NSObject<NSCopying>
@property(nonatomic, copy) NSString *title, *value;
@property(nonatomic, strong) UIColor *color;
- (instancetype)initWithTitle:(NSString *)title value:(NSString *)value color:(UIColor *)color;
@end

// MARK: - PanelRow
// A standing row in a race panel.
@interface PanelRow : NSObject
@property(nonatomic, readonly, copy) NSString *left, *right;
@property(nonatomic, readonly) BOOL highlight;
- (instancetype)initWithLeft:(NSString *)left right:(NSString *)right highlight:(BOOL)highlight;
@end

// MARK: - PanelView
// Landscape pause and results overlay with a fixed action row.
@interface PanelView : UIView
- (instancetype)initWithTitle:(NSString *)title
                     subtitle:(nullable NSString *)subtitle
                         rows:(NSArray<PanelRow *> *)rows
                        money:(NSArray<ResultLine *> *)money
                      buttons:(NSArray<GlowButton *> *)buttons;
- (instancetype)initWithTitle:(NSString *)title
                     subtitle:(nullable NSString *)subtitle
                         rows:(NSArray<PanelRow *> *)rows
                        money:(NSArray<ResultLine *> *)money
                        story:(nullable CareerLine *)story
                      buttons:(NSArray<GlowButton *> *)buttons;
@end

// MARK: - Career dialogue
// Presents a single speaker and their portrait in a briefing or result.
@interface CareerDialogueView : UIView
- (instancetype)initWithLine:(CareerLine *)line compact:(BOOL)compact;
@end

// MARK: - TrackMaps
// Caches track paths and creates small circuit maps.
@interface TrackMaps : NSObject
+ (TrackPath *)path:(TrackDefinition *)definition;
+ (TrackDefinition *)definition:(NSInteger)track;
+ (TrackMapView *)map:(NSInteger)track size:(CGFloat)size;
@end

// MARK: - RaceLauncher
// Starts circuit events and street challenges from a menu.
@class OwnedCar;
@interface RaceLauncher : NSObject
+ (nullable NSString *)lockReason:(CircuitEvent *)event;
+ (void)circuit:(CircuitEvent *)event car:(OwnedCar *)car from:(UIViewController *)controller;
+ (void)street:(Challenger *)challenger car:(OwnedCar *)car from:(UIViewController *)controller;
@end

// MARK: - MenuViewController
// Shows the main menu and selected car.
@interface MenuViewController : ScreenController
@end

// MARK: - EventsViewController
// Shows circuit events and street challenges.
@interface EventsViewController : ScreenController
@end

// MARK: - GarageViewController
// Lets the player configure a garage build.
@interface GarageViewController : ScreenController
- (instancetype)initWithBuild:(GarageBuild *)build onApply:(void (^)(GarageBuild *build))onApply;
@end

// MARK: - OnlineViewController
// Browses LAN races and connects to hosts.
@interface OnlineViewController : ScreenController
@end

// MARK: - LobbyViewController
// Shows and controls a connected network race lobby.
@interface LobbyViewController : ScreenController
- (instancetype)initWithClient:(RaceClient *)client;
@end

// MARK: - ShowroomView
// Displays and pages through car designs in a studio scene.
@interface ShowroomView : SCNView<UIGestureRecognizerDelegate>
@property(nonatomic, readonly) NSInteger index;
@property(nonatomic, copy, nullable) void (^onIndexChange)(NSInteger index);
@property(nonatomic, copy, nullable) void (^onSettle)(NSInteger index);
- (instancetype)initWithShowsStudio:(BOOL)showsStudio;
- (void)setCars:(NSArray<CarDesign *> *)designs selected:(NSInteger)selected;
- (void)update:(CarDesign *)design at:(NSInteger)index;
- (void)scrollTo:(NSInteger)index animated:(BOOL)animated;
@end

// MARK: - TuneViewController
// Lets the player purchase performance upgrades.
@interface TuneViewController : ScreenController
@end

// MARK: - DealerViewController
// Shows the dealer catalogue and buys cars.
@interface DealerViewController : ScreenController
@end

// MARK: - SettingsViewController
// Edits player and game settings.
@interface SettingsViewController : ScreenController<UITextFieldDelegate>
@end

NS_ASSUME_NONNULL_END
