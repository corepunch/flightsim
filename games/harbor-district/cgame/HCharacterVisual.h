#import "Harbor.h"
#import "HAction.h"

NS_ASSUME_NONNULL_BEGIN

// Scene ownership and action resolution are independent of skin encoding.
// Every logical actor receives one playback, kept for all supported actions.
@protocol HCharacterVisual <NSObject>
@property(nonatomic,readonly,nullable) SCNNode *node;
@property(nonatomic,readonly) int footContacts;
@property(nonatomic,readonly) BOOL externalPack;
- (void)setVisible:(BOOL)visible;
- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity
            player:(BOOL)player deltaTime:(float)dt;
- (NSDictionary *)animationReceipt;
@optional
- (BOOL)suspendPresentation;
- (BOOL)resumePresentation;
- (float)presentationScale;
- (float)presentationHeight;
@property(nonatomic,readonly,nullable) NSArray<SCNMaterial *> *materialInstances;
@end

// Publish only an accepted pose at the caller's current physical anchor.
void HCharacterPresentAction(id<HCharacterVisual> visual, SCNNode *root, HCharacterAction action,
                             NSString *identity, BOOL player, BOOL visible, float dt);

@interface HSkinnedPerson (HCharacterVisual) <HCharacterVisual>
+ (nullable instancetype)make:(NSString *)appearance clothVariant:(NSUInteger)variant presented:(BOOL)presented;
@end

// Stock imports and failed lookups belong to one visual library.
@interface HStockCharacterRecipes : NSObject
- (nullable HSkinnedPerson *)characterWithAppearance:(NSString *)appearance
                                       clothVariant:(NSUInteger)variant presented:(BOOL)presented;
@end

// The player is a role. A civilian slot has a fixed motion family.
NSArray<NSString *> *HPlayableMotionFamilies(NSString *appearance);

// Own the selected and validated character library for the lifetime of a
// session/presentation. The immutable launch choice does not keep a pack
// resident after the last owner closes. Invalid explicit input never falls
// back to the stock cast.
@interface HCharacterVisualLibrary : NSObject
- (BOOL)prepareForCommandQueue:(id<MTLCommandQueue>)queue;
- (void)commitSkinning;
- (void)waitForSkinning;
@property(nonatomic,readonly) BOOL localPackRequested;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (nullable instancetype)initWithError:(NSError **)error;
- (nullable id<HCharacterVisual>)characterWithIdentity:(NSString *)identity
                                    appearance:(NSString *)appearance clothVariant:(NSUInteger)clothVariant;
- (nullable id<HCharacterVisual>)characterWithIdentity:(NSString *)identity
                 appearance:(NSString *)appearance clothVariant:(NSUInteger)clothVariant presented:(BOOL)presented;
@end
NS_ASSUME_NONNULL_END
