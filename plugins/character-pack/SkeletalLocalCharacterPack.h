#import "SkeletalCharacterMotion.h"
#import "../mesh/Mesh.h"
#import <TargetConditionals.h>

#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface SkeletalLocalDrawElement : NSObject
@property(nonatomic,readonly) NSData *indices; // U16 triangle indices
@property(nonatomic,readonly) NSUInteger indexCount;
@property(nonatomic,readonly,nullable) id textureContents;
@property(nonatomic,readonly) BOOL textured;
@property(nonatomic,readonly) simd_float4 baseColor;
@property(nonatomic,readonly) BOOL doubleSided;
@property(nonatomic,readonly) BOOL alphaBlend;
@end

@interface SkeletalLocalDirectDrawData : NSObject
@property(nonatomic,readonly) id<MTLBuffer> vertexBuffer; // float3 position, float3 normal; 24-byte stride
@property(nonatomic,readonly) NSUInteger vertexCount;
@property(nonatomic,readonly) NSData *staticVertexData; // interleaved float2 UV + color
@property(nonatomic,readonly) NSUInteger staticVertexStride; // 12 for unorm8 RGBA, 24 for float4 RGBA
@property(nonatomic,readonly) BOOL colorsAreUnorm8;
@property(nonatomic,readonly) NSArray<SkeletalLocalDrawElement *> *elements;
@property(nonatomic,readonly) NSData *worldPose;
@property(nonatomic,readonly) double scale;
@property(nonatomic,readonly) float supportY;
@property(nonatomic,readonly) float placementY;
@property(nonatomic,weak,readonly,nullable) id<MeshShadowPose> shadowPose;
@end

typedef void (^SkeletalSupportVisit)(uint16_t vertex, float weight);

// Explicit owner-local preview backend. All data remains outside the game
// bundle; the caller owns the authorized location, appearance family and
// required semantic actions. No source game identity or game-world logic.
@interface SkeletalLocalCharacter : NSObject <MeshShadowPose>
@property(nonatomic,readonly,nullable) SCNNode *node;
// Element-aligned draw slots. Equal recipes can reference the same mutable
// material within this actor; no mutable material is shared across actors.
@property(nonatomic,readonly,nullable) NSArray<SCNMaterial *> *materials;
@property(nonatomic,readonly) int footContacts;
// Character-local scene-space joints (metres, +Y up), matching the skinned mesh and including actor scale.
@property(nonatomic,readonly) NSArray<NSString *> *posedJointNames;
- (BOOL)copyPosedJointPositions:(simd_float3 *)positions capacity:(NSUInteger)capacity;
// Mesh support indices and their influence from one joint, including zero.
// Used during bind calibration, with no second copy of the skin streams.
- (void)enumerateSupportForJoint:(NSUInteger)joint usingBlock:(SkeletalSupportVisit)visit;
// Authored height in metres, including any requested uniform scale.
@property(nonatomic,readonly) double height;
// Retire an obsolete visual while retaining the exact logical pose/timeline.
// A suspended character has neither node nor per-instance materials; it must
// be resumed before drawing. Hidden requests can still advance its clock.
- (BOOL)suspendPresentation;
- (BOOL)resumePresentation;
- (void)setVisible:(BOOL)visible;
- (BOOL)applyRequest:(SkeletalMotionRequest)request deltaTime:(double)dt;
- (NSDictionary *)animationReceipt;
- (double)verticalMotionDuration:(NSString *)semantic;
- (BOOL)beginDirectPresentation;
- (void)selectDirectPresentation;
- (nullable SkeletalLocalDirectDrawData *)directDrawData;
@end

// Source-scale procedural motion binds before any pose is requested.
enum { SkeletalOutsolePoints = 6 };
typedef struct {
    float floorY, backZ, frontZ;
    // Bind-space (forward, height) contacts under heel, sole and toe pitch.
    simd_float2 outsole[2][SkeletalOutsolePoints];
} SkeletalBindSupport;
@protocol SkeletalLocalGroundMotion <SkeletalGroundMotion>
- (BOOL)bindRig:(SkeletalOffsetRig *)rig basis:(simd_double4x4)basis support:(SkeletalBindSupport)support;
@optional
// Packed XYZ bind positions, and each support vertex's influence from a joint.
- (BOOL)bindSkin:(NSData *)positions
         support:(void (^)(NSUInteger joint, SkeletalSupportVisit visit))support;
@end

// MARK: - Clip-driven ground motion

// One immutable bank shared by every actor that walks with it.
@interface SkeletalGroundClips : NSObject
- (nullable instancetype)initWithURL:(NSURL *)url SHA256:(NSString *)checksum;
@end

// Idle, gaits, stops and pivots from a clip bank, with planted feet. Joint
// names in the bank select rig joints. Inputs are the resolved actor in rig
// space (+Z forward, metres), set before each advance.
@interface SkeletalGroundClipMotion : NSObject <SkeletalLocalGroundMotion>
- (instancetype)initWithClips:(SkeletalGroundClips *)clips;
@property(nonatomic) simd_float3 position;
@property(nonatomic) float yaw, speed;
@property(nonatomic) float turn; // Signed turn the controls still want.
@property(nonatomic) LocomotionSupportQuery _Nullable supportQuery;
@property(nonatomic) void * _Nullable supportContext;
@property(nonatomic,readonly) unsigned plantedMask;
@end

@interface SkeletalLocalPack : NSObject
// Select the scene's queue before mounting any characters. CPU-only clients
// can continue to evaluate a pack without a renderer.
- (BOOL)prepareForCommandQueue:(id<MTLCommandQueue>)queue;
- (void)commitSkinning;
// Only needed when another queue (e.g. photo capture) consumes the scene.
- (void)waitForSkinning;
@property(nonatomic,readonly) BOOL comparisonOnly;
// Shared immutable skin source only: vertex offset table, influences and any
// per-joint decode ranges. Excludes rendered streams, textures and animations.
@property(nonatomic,readonly) NSUInteger retainedSkinInfluenceBytes;
@property(nonatomic,readonly) NSArray<NSString *> *appearanceKeys;
- (nullable instancetype)initWithURL:(NSURL *)url;
- (nullable instancetype)initWithURL:(NSURL *)url manifestSHA256:(nullable NSString *)checksum;
// Verify exact model order and skeleton against an independently authored cast.
- (BOOL)matchesAppearance:(NSString *)appearance variants:(NSArray<NSString *> *)variants rig:(NSString *)rig;
// In addition to ordinary looping locomotion, all required action names
// denote finite non-distance authored clips.
- (BOOL)validateAppearance:(NSString *)appearance family:(nullable NSString *)family
              requiredClips:(NSArray<NSString *> *)required;
- (nullable SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance
                                                     variant:(NSUInteger)variant
                                                    identity:(NSString *)identity
                                                targetHeight:(double)height;
// Start a distant actor with playback only. Attach its node as it approaches.
- (nullable SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance
                                                     variant:(NSUInteger)variant
                                                    identity:(NSString *)identity
                                                   presented:(BOOL)presented;
- (nullable SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance
                                                     variant:(NSUInteger)variant
                                                    identity:(NSString *)identity
                                                   presented:(BOOL)presented
                                                groundMotion:(nullable id<SkeletalLocalGroundMotion>)motion;
// Keep this profile at its source scale for both geometry and playback.
- (nullable SkeletalLocalCharacter *)characterForAppearance:(NSString *)appearance
                                                     variant:(NSUInteger)variant
                                                    identity:(NSString *)identity;
@end
NS_ASSUME_NONNULL_END
