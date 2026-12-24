#import "Harbor.h"
#import "HAction.h"

NS_ASSUME_NONNULL_BEGIN

// Scene ownership and action resolution are independent of skin encoding.
// Every logical actor receives one instance, kept for all supported actions.
@protocol HCharacterVisual <NSObject>
@property(nonatomic,readonly) SCNNode *node;
@property(nonatomic,readonly) int footContacts;
@property(nonatomic,readonly) BOOL externalPack;
- (void)setVisible:(BOOL)visible;
- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity
            player:(BOOL)player deltaTime:(float)dt;
- (NSDictionary *)animationReceipt;
@end

@interface HSkinnedPerson (HCharacterVisual) <HCharacterVisual>
@end

// No argument means the normal independently authored USD library. An
// explicitly selected external pack is validated before any actor is created.
// Invalid external input fails the preview; never silently mix old bodies.
BOOL HPrepareCharacterVisuals(NSError **error);
BOOL HLocalCharacterPackRequested(void);
id<HCharacterVisual> _Nullable HMakeCharacterVisual(NSString *identity, NSString *appearance,
                                                   NSUInteger clothVariant);
NS_ASSUME_NONNULL_END
