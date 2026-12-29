#pragma once
#import <SceneKit/SceneKit.h>
#import <TargetConditionals.h>
#import <simd/simd.h>
#import <math.h>

// MARK: - Platform

#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
typedef NSColor LCColor;
typedef NSImage LCImage;
static inline LCImage * _Nonnull LCWrapImage(CGImageRef _Nonnull image) {
    return [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
}
#else
#import <UIKit/UIKit.h>
typedef UIColor LCColor;
typedef UIImage LCImage;
static inline LCImage * _Nonnull LCWrapImage(CGImageRef _Nonnull image) {
    return [UIImage imageWithCGImage:image];
}
#endif

// MARK: - Wall dimensions

/// The ground floor and the upper bands must end at the supplied roof datum.
typedef struct {
    float street, upper;
    int upperCount;
} LCStoreys;

static inline LCStoreys LCLayoutStoreys(float height, int floors, float street) {
    if (floors <= 1) return (LCStoreys){height, 0, 0};
    return (LCStoreys){street, (height-street)/(floors-1), floors-1};
}

/// Rectangle in wall metres. Horizontal edges increase along the wall.
typedef struct { float l, r, b, t; } LCPanel;
typedef struct { LCPanel left, right, foot, head; } LCRemnants;

static inline bool LCPanelValid(LCPanel p) { return p.l < p.r && p.b < p.t; }
static inline LCPanel LCOverlap(LCPanel p, LCPanel q) {
    return (LCPanel){fmaxf(p.l,q.l),fminf(p.r,q.r),fmaxf(p.b,q.b),fminf(p.t,q.t)};
}

/// Full-height piers allow another opening to follow along the same wall.
static inline LCRemnants LCCutPanel(LCPanel wall, LCPanel hole) {
    LCPanel h = LCOverlap(wall,hole);
    if (!LCPanelValid(h)) return (LCRemnants){.right=wall};
    return (LCRemnants){
        {wall.l,h.l,wall.b,wall.t}, {h.r,wall.r,wall.b,wall.t},
        {h.l,h.r,wall.b,h.b}, {h.l,h.r,h.t,wall.t}
    };
}

// MARK: - Scene transforms

static inline float lc_clampf(float v, float a, float b) {
    return v < a ? a : (v > b ? b : v);
}

static inline float lc_dot(SCNVector3 a, SCNVector3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static inline SCNVector3 lc_sub(SCNVector3 a, SCNVector3 b) {
    return SCNVector3Make(a.x - b.x, a.y - b.y, a.z - b.z);
}

static inline SCNVector3 lc_cross(SCNVector3 a, SCNVector3 b) {
    return SCNVector3Make(a.y * b.z - a.z * b.y,
                          a.z * b.x - a.x * b.z,
                          a.x * b.y - a.y * b.x);
}

static inline float lc_length(SCNVector3 a) {
    return sqrtf(lc_dot(a, a));
}

static inline SCNVector3 lc_norm(SCNVector3 a) {
    float m = lc_length(a);
    if (m < 1e-8f) {
        return SCNVector3Make(0, 1, 0);
    }
    return SCNVector3Make(a.x / m, a.y / m, a.z / m);
}

static inline SCNVector3 lc_v(float x, float y, float z) {
    return SCNVector3Make(x, y, z);
}

// MARK: - Ambient contact shadows

// Axis-aligned solids in the local frame of one room or elevation.
typedef struct { simd_float3 low, high; } HarborAOBox;

static const float HarborContactRadius = 0.72f;

// Project nearby solids onto the cosine-weighted hemisphere. For each
// azimuth the tangential slab gives an interval of elevations. Integrate
// sin²(elevation) analytically, keeping the strongest occluder per sector
// so meeting walls and overlapping trim cannot double-darken the contact.
static inline float HarborContactVisibility(simd_float3 point, simd_float3 normal,
                                            const HarborAOBox * _Nullable solids, int count) {
    const float radius = HarborContactRadius;
    const float radius2 = radius*radius;
    static const float invCos[] = {1.035276f,1.414214f,3.863703f,-3.863703f,-1.414214f,-1.035276f,
                                  -1.035276f,-1.414214f,-3.863703f,3.863703f,1.414214f,1.035276f};
    int up = fabsf(normal.x) > .5f ? 0 : fabsf(normal.y) > .5f ? 1 : 2;
    int x = (up+1)%3, y = (up+2)%3;
    float blocked[12] = {0};
    point += normal*0.003f;
    for (int i=0; i<count; ++i) {
        simd_float3 a = solids[i].low-point, b = solids[i].high-point;
        float bottom = normal[up] > 0 ? a[up] : -b[up];
        float top = normal[up] > 0 ? b[up] : -a[up];
        if (top <= 0 || bottom >= radius) continue;
        if (a[x] >= radius || b[x] <= -radius || a[y] >= radius || b[y] <= -radius) continue;
        bottom = fmaxf(0,bottom);
        for (int j=0; j<12; ++j) {
            float u = invCos[j], v = invCos[(j+9)%12];
            float near = fmaxf(0,fmaxf((u>0?a[x]:b[x])*u,(v>0?a[y]:b[y])*v));
            float far = fminf((u>0?b[x]:a[x])*u,(v>0?b[y]:a[y])*v);
            if (near >= far || near >= radius) continue;
            float high = fminf(top*top/(top*top+near*near),1-near*near/radius2);
            float low = fmaxf(bottom*bottom/(bottom*bottom+far*far),bottom*bottom/radius2);
            float fade = 1-(near*near+bottom*bottom)/radius2;
            blocked[j] = fmaxf(blocked[j],(high-low)*fmaxf(0,fade));
        }
    }
    float sum = 0;
    for (int j=0; j<12; ++j) sum += blocked[j];
    return 1-0.82f*sum/12;
}

// MARK: - Building specifications

NS_ASSUME_NONNULL_BEGIN

/// A door the caller places. x is the centre along the street face.
@interface LCDoorSpec : NSObject
@property (nonatomic) float x;
@property (nonatomic) float width;
@property (nonatomic) float height;
+ (instancetype)doorAtX:(float)x;
@end

/// What a tactics map (or any other caller) asks the generator to build.
/// Openings you leave unset stay where the facade photo painted them.
@interface LCBuildingSpec : NSObject
@property (nonatomic) float width;
@property (nonatomic) float depth;
@property (nonatomic) int floors;
@property (nonatomic) float floorHeight;
@property (nonatomic) uint32_t seed;
/// Texture name, with or without the .jpg suffix. The shaft uses this plate.
@property (nonatomic, copy) NSString *facade;
/// Ground-floor shop photo. Empty leaves a plain ground floor.
@property (nonatomic, copy, nullable) NSString *shop;
/// Side-wall tile. Empty picks a wall from the seed.
@property (nonatomic, copy, nullable) NSString *side;
@property (nonatomic) float garageX;
@property (nonatomic) float garageWidth;
@property (nonatomic) BOOL hasGarage;
/// nil keeps photo doors. An empty list keeps none.
@property (nonatomic, copy, nullable) NSArray<LCDoorSpec *> *doors;
+ (instancetype)spec;
@end

NS_ASSUME_NONNULL_END

// MARK: - Random sequences

NS_ASSUME_NONNULL_BEGIN

@interface LCRandom : NSObject
@property (nonatomic, readonly) uint32_t seed;
- (instancetype)initWithSeed:(uint32_t)seed;
- (float)unit;
- (float)fBetween:(float)a and:(float)b;
- (int)iBetween:(int)a and:(int)b;
- (BOOL)chance:(float)probability;
@end

NS_ASSUME_NONNULL_END

// MARK: - Photo records

NS_ASSUME_NONNULL_BEGIN

/// How a photo is used on a building. Panels keep their aspect ratio.
/// Strips stack as floor bands. Walls tile on the hidden sides.
typedef NS_ENUM(NSInteger, LCTextureRole) {
    LCTextureRoleShop = 0,
    LCTextureRoleShutter,
    LCTextureRoleUpper,
    LCTextureRoleStrip,
    LCTextureRoleOffice,
    LCTextureRoleIndustrial,
    LCTextureRoleIndustrialSide,
    LCTextureRoleWall,
    LCTextureRoleChurch,
    LCTextureRolePub,
    LCTextureRoleCivic,
    LCTextureRoleAd,
    LCTextureRoleService,
    LCTextureRoleCount
};

/// A feature drawn on a facade photo. u runs left to right. v is SceneKit's,
/// 0 at the bottom of the image. The rect is the part that extrudes.
typedef NS_ENUM(int, LCFeatureKind) {
    LCFeatureWindow = 0,
    LCFeatureBalcony,
    LCFeatureDoor,
    LCFeatureMarquee,
    LCFeatureGarage
};

typedef NS_ENUM(int, LCMarqueeFinish) {
    LCMarqueeSmooth, LCMarqueeRibbed, LCMarqueeWeathered, LCMarqueeFinishCount
};

typedef struct {
    float u0;
    float v0;
    float u1;
    float v1;
    float depth;
    int kind;
    LCMarqueeFinish finish;
    uint32_t edgeRGB;
} LCFeatureMark;

/// The same measured photograph drives wall cuts, damage and materials.
@interface LCPhotoRecord : NSObject
+ (NSArray<LCPhotoRecord *> *)recordsInDirectory:(NSString *)path;
- (instancetype)initWithEntry:(NSDictionary *)entry directory:(NSString *)directory;
- (instancetype)initWithRecord:(LCPhotoRecord *)record;
/// Immutable authored calibration grid used for whole-bay geometry/UVs.
/// Legacy photographs use their actual file dimensions; reduced rasters
/// retain the surveyed original calibration independently of pixel density.
@property (nonatomic, readonly) vector_float2 pixelSize;
/// Actual packaged diffuse pixel dimensions, never display points.
@property (nonatomic, readonly) vector_float2 rasterSize;
@property (nonatomic, readonly, copy) NSString *path;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) LCTextureRole role;
/// Preferred tile width in meters. 0 means "not a side tile".
@property (nonatomic, readonly) float tileMeters;
/// Shop and garage atlases stack this many strips. 1 means the whole picture.
@property (nonatomic, readonly) int rows;
/// Explicit photographed floor rectangles (pixel edges) and exact feature indices, top to bottom.
@property (nonatomic, readonly, copy) NSArray<NSDictionary *> *floorStrips;
@property (nonatomic, readonly) int featureCount;
- (LCFeatureMark)featureAtIndex:(int)index;
- (BOOL)hasFeatureKind:(LCFeatureKind)kind;
@end

NS_ASSUME_NONNULL_END

// MARK: - Textures

NS_ASSUME_NONNULL_BEGIN

@interface LCTexture : LCPhotoRecord
/// Material-only renderer path. An already-sized opaque upright sRGB JPEG
/// is bound directly; other sources keep the oriented/resized/backdrop raster.
/// Does not compute the legacy texture average or create a retained LCTexture.
+ (SCNMaterial *)materialForRecord:(LCPhotoRecord *)record;
/// True only if the material still contains the original ImageIO raster.
+ (SCNMaterial *)materialForRecord:(LCPhotoRecord *)record usesOriginal:(BOOL * _Nullable)original;
/// Display aspect of one used slice. Shop atlases report the strip, not the whole file.
@property (nonatomic, readonly) float aspect;
@property (nonatomic, readonly, copy) LCColor *averageColor;
@property (nonatomic, readonly) SCNMaterial *material;
@end

@interface LCTextureCatalog : NSObject
@property (nonatomic, readonly) NSUInteger count;
+ (nullable instancetype)catalogFromDirectory:(NSString *)path;
- (BOOL)hasRole:(LCTextureRole)role;
- (nullable LCTexture *)textureWithRole:(LCTextureRole)role random:(LCRandom *)rng;
- (nullable LCTexture *)textureNamed:(NSString *)name;
- (NSString *)summary;
@end

NS_ASSUME_NONNULL_END

// MARK: - Materials

NS_ASSUME_NONNULL_BEGIN

/// Preserve existing SceneKit shader stages while extending one section or body.
NSString *LCShaderExtension(NSString * _Nullable source, NSString * _Nullable section,
                            NSString * _Nullable declarations, NSString *body);
/// Interpret vertex visibility as sky/ambient only (painted: RGB albedo, A visibility).
void LCUseVertexVisibility(SCNMaterial *material, BOOL painted);

@interface LCPalette : NSObject

@property (nonatomic, readonly) SCNMaterial *tar;
@property (nonatomic, readonly) NSArray<SCNMaterial *> *marqueeFinishes;
+ (NSArray<SCNMaterial *> *)marqueeFinishesWithSteel:(SCNMaterial *)steel ribbed:(SCNMaterial *)ribbed;
@property (nonatomic, readonly) SCNMaterial *sidewalk;
@property (nonatomic, readonly) SCNMaterial *earth;
@property (nonatomic, readonly) SCNMaterial *curb;
@property (nonatomic, readonly) SCNMaterial *fireEscape;
@property (nonatomic, readonly) SCNMaterial *iron;
@property (nonatomic, readonly) SCNMaterial *wood;
@property (nonatomic, readonly) SCNMaterial *steel;
@property (nonatomic, readonly) SCNMaterial *concrete;
@property (nonatomic, readonly) SCNMaterial *door;
@property (nonatomic, readonly) SCNMaterial *antenna;
@property (nonatomic, readonly) SCNMaterial *hydrant;
@property (nonatomic, readonly) SCNMaterial *bin;
@property (nonatomic, readonly) SCNMaterial *lineYellow;
@property (nonatomic, readonly) SCNMaterial *lineWhite;
@property (nonatomic, readonly) SCNMaterial *lampPole;
@property (nonatomic, readonly) SCNMaterial *lampHead;
@property (nonatomic, readonly) SCNMaterial *fallback;
@property (nonatomic, readonly, copy) NSArray<SCNMaterial *> *billboards;

+ (LCColor *)horizon;
+ (LCColor *)skyTop;
+ (LCColor *)fogColor;
#if TARGET_OS_OSX
- (LCImage *)skyImage;
#endif
- (SCNMaterial *)masonryTinted:(nullable LCColor *)facade;
/// Photo roofing and canopy sheet, loaded from the texture directory.
- (void)loadSurfacesFromDirectory:(nullable NSString *)directory;

@end

NS_ASSUME_NONNULL_END

// MARK: - Photo layouts

/// Catalogue dimensions, in metres. The face is centred at x=0 and looks
/// along +Z. Positive projection puts the first band in front of the upper wall.
typedef struct {
    float width, depth, ground, band, projection;
    int bays, copies, firstRow;
    LCPanel garage;
} LCPhotoLayout;

// MARK: - Footprints

NS_ASSUME_NONNULL_BEGIN

/// Triangulated survey with optional gable peaks on its boundary edges.
typedef struct {
    uint32_t start, end, ridge;
} LCWall;

typedef struct {
    NSData *points, *walls, *roofTriangles;
    NSUInteger outlineCount;
    NSInteger front, tint;
    float height, rise, halfSpan;
    simd_float2 ridgeCenter, ridgeNormal;
} LCFootprint;

typedef struct {
    simd_float3 position, normal;
    simd_float2 uv, detailUV;
} LCSurfaceVertex;

typedef struct {
    NSMutableData *vertices, *indices;
} LCSurface;

typedef NS_ENUM(NSUInteger, LCFinish) {
    LCFront, LCSide, LCEntrance, LCFinishCount
};

typedef float (^LCGround)(simd_float2 position);
/// Append to shared material batches. The roof photo spans the full map.
void LCBuildFootprint(LCFootprint plan, float mapWidth, LCGround ground,
                      LCSurface *roofs, LCSurface walls[_Nonnull LCFinishCount]);

NS_ASSUME_NONNULL_END

// MARK: - Scene mesh construction

NS_ASSUME_NONNULL_BEGIN

/// Outward faces of an axis-aligned box. +Z is the street side of a building.
typedef NS_ENUM(int, LCFace) {
    LCFaceFront = 0,
    LCFaceBack,
    LCFaceRight,
    LCFaceLeft,
    LCFaceTop,
    LCFaceBottom
};

@interface LCMeshBuilder : NSObject

- (NSInteger)addMaterial:(SCNMaterial *)material;

/// CCW quad. If the winding does not face `expected`, it is flipped.
/// UVs stay attached to their corners.
- (void)addQuadA:(SCNVector3)a
               b:(SCNVector3)b
               c:(SCNVector3)c
               d:(SCNVector3)d
             uvA:(CGPoint)uvA
             uvB:(CGPoint)uvB
             uvC:(CGPoint)uvC
             uvD:(CGPoint)uvD
        material:(NSInteger)material
        expected:(SCNVector3)expected;

- (void)addTriangleA:(SCNVector3)a
                   b:(SCNVector3)b
                   c:(SCNVector3)c
                 uvA:(CGPoint)uvA
                 uvB:(CGPoint)uvB
                 uvC:(CGPoint)uvC
            material:(NSInteger)material
            expected:(SCNVector3)expected;

/// Grid on one face of the box [min, max]. Each cell gets UV 0–1.
/// `mirrorOdd` flips U on odd columns so neighboring photo tiles meet on the same edge.
- (void)addFace:(LCFace)face
           minX:(float)minX
           maxX:(float)maxX
           minY:(float)minY
           maxY:(float)maxY
           minZ:(float)minZ
           maxZ:(float)maxZ
         tilesU:(int)tilesU
         tilesV:(int)tilesV
       material:(NSInteger)material
        invertU:(BOOL)invertU
      mirrorOdd:(BOOL)mirrorOdd;

- (void)addBoxMin:(SCNVector3)lo max:(SCNVector3)hi material:(NSInteger)material;

- (SCNGeometry *)geometry;

@end

NS_ASSUME_NONNULL_END

// MARK: - Rolling shutters

NS_ASSUME_NONNULL_BEGIN
/// The curtain starts at local y=0. Subdivide it horizontally at slat boundaries.
@interface LCRollingShutter : NSObject
@property(nonatomic, readonly) SCNNode *node;
- (instancetype)initWithNode:(SCNNode *)node height:(float)height;
- (void)setOpen:(float)fraction;
@end
NS_ASSUME_NONNULL_END

// MARK: - Scene surfaces

NS_ASSUME_NONNULL_BEGIN

SCNNode *LCSurfaceNode(NSData *vertices, NSData *indices, SCNMaterial *material, BOOL detail);

NS_ASSUME_NONNULL_END

// MARK: - Buildings and surveyed meshes

@class LCTextureCatalog, LCRegionalBuilding;
@class LCPalette;
@class LCRandom;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, LCArchetype) {
    LCArchetypeTenement = 0,
    LCArchetypeOffice,
    LCArchetypeTower,
    LCArchetypeWarehouse,
    LCArchetypePub,
    LCArchetypeChurch,
    LCArchetypeCivic
};

/// One low-poly block. Local origin is the center of the street facade, on the ground.
/// +X is along the street, +Y is up, +Z points at the camera. The mass goes to z = -depth.
@interface LCBuilding : NSObject
@property (nonatomic, readonly) SCNNode *node;
@property (nonatomic, readonly) float width;
@property (nonatomic, readonly) float depth;
@property (nonatomic, readonly) float height;
@property (nonatomic, readonly) float crown;
@property (nonatomic, readonly, copy) NSString *kindName;
@property (nonatomic, readonly, copy) NSString *blurb;
@property (nonatomic, readonly, copy) NSString *debugLine;

+ (instancetype)buildingOfArchetype:(LCArchetype)archetype
                            catalog:(LCTextureCatalog *)catalog
                            palette:(LCPalette *)palette
                             random:(LCRandom *)rng
                        fireEscape:(BOOL)fireEscape;

/// Build one block from a caller spec. Photo windows stay. A listed door,
/// garage, or marquee replaces the photo's copy of that feature.
+ (instancetype)buildingWithSpec:(LCBuildingSpec *)spec
                         catalog:(LCTextureCatalog *)catalog
                         palette:(LCPalette *)palette;

/// A rectangular survey uses the catalogue podium and rooftop with fitted upper photographs.
+ (nullable instancetype)buildingWithSurvey:(LCRegionalBuilding *)survey
                            catalog:(LCTextureCatalog *)catalog
                            palette:(LCPalette *)palette;

/// 0 is closed, 1 is fully raised. No effect when the spec has no garage.
- (void)setGarageOpen:(float)open;
@end


typedef struct {
    __unsafe_unretained NSData * _Nonnull data;
    NSUInteger offset;
    BOOL failed;
} LCMeshReader;

BOOL LCReadMeshBytes(LCMeshReader *reader, void *target, NSUInteger size);
NSData * _Nullable LCReadMeshData(LCMeshReader *reader, NSUInteger size);
uint8_t LCReadMeshByte(LCMeshReader *reader);
uint16_t LCReadMeshShort(LCMeshReader *reader);
uint32_t LCReadMeshUInt(LCMeshReader *reader);
float LCReadMeshFloat(LCMeshReader *reader);
float LCReadMeshMeters(LCMeshReader *reader);
vector_float2 LCReadMeshPosition(LCMeshReader *reader);
vector_float3 LCReadMeshPoint(LCMeshReader *reader);
NSError *LCMeshReadError(void);

typedef struct { NSInteger columns, rows; } LCSurveyGrid;
BOOL LCSurveyGridInit(LCSurveyGrid *grid, vector_float2 origin);
static inline NSInteger LCSurveyGridCount(LCSurveyGrid grid) { return grid.columns * grid.rows; }
static inline NSInteger LCSurveyGridStride(LCSurveyGrid grid) { return grid.columns * 20 + 1; }
static inline NSInteger LCSurveyGridSamples(LCSurveyGrid grid) { return LCSurveyGridStride(grid) * (grid.rows * 20 + 1); }
static inline NSInteger LCSurveyGridKey(LCSurveyGrid grid, NSInteger x, NSInteger z) { return z * grid.columns + x; }

typedef struct { vector_float3 a, b, c; } LCMeshTriangle;
BOOL LCMeshTriangleHeight(LCMeshTriangle triangle, vector_float2 point, float *height);
NSData * _Nullable LCContourTriangles(const vector_float2 *points, NSUInteger count);
uint32_t LCFacadeMix(NSInteger seed);
/// Set an optional override at startup, before reading either catalogue.
void LCSetBuildingTextureDirectory(NSURL *directory);
NSURL *LCBuildingTextureDirectory(void);
NSURL *LCBuildingTextureFile(NSString *name);

enum {
    LCMeshStride = 32,
    LCMeshStone = 33,
    LCMeshSidewalk = 2,
    LCMeshPavers = 35,
    LCMeshCycleway = 37,
    LCMeshWindowRecess = 28,
    LCMeshEntrance = 29,
    LCMeshStreetWindow = 49,
    LCMeshGreenPaintedTrim = 50, // existing shared green painted surface
    LCMeshOrange = 52,
    LCMeshGroundConcrete = 53,
    LCMeshYellowPaint = 54,
    LCMeshWarning = 55,
    LCMeshSoil = 56,
    LCMeshLetters = 57,
    LCMeshHand = 58,
    LCMeshWalk = 59,
    LCMeshBrick = 60,
    LCMeshPaverWalk = 61,
    LCMeshWoodWalk = 62,
    LCMeshAggregate = 63,
    LCMeshJoint = 64,
    LCMeshAsphaltWalk = 66,
    LCMeshSlabWalk = 67,
    LCMeshAsphaltLot = 68,
    LCMeshNaturalWalk = 69,
    LCMeshVerge = 70,
    LCMeshLawn = 71,
    LCMeshSand = 72,
    LCMeshWater = 73,
    LCMeshStreetArt = 75,
    LCMeshShelterPoster = 81,
    LCMeshDeckLight = 82,
    LCMeshHotelSkyline = 89,
    LCMeshBikeLane = 90,
    LCMeshMarqueeStart = 91,
    LCMeshGuardCap = 97,
    LCMeshHistoricBrickSkyline = 100,
    LCMeshApartmentSkyline = 103,
    LCMeshFittedFacadeStart = 104,
};

@interface LCMeshGroup : NSObject
@property(nonatomic, readonly) NSInteger slot;
@property(nonatomic, readonly) NSData *indices;
- (instancetype)initWithSlot:(NSInteger)slot indices:(NSData *)indices;
@end

@interface LCMesh : NSObject
@property(nonatomic, readonly) NSData *vertices;
@property(nonatomic, readonly) NSData *colors;
@property(nonatomic, readonly) NSArray<LCMeshGroup *> *groups;
- (instancetype)initWithVertices:(NSData *)vertices colors:(NSData *)colors groups:(NSArray<LCMeshGroup *> *)groups;
@end

@interface LCMeshBatch : NSObject
@property(nonatomic, readonly) uint32_t vertexCount;
- (uint32_t)vertex:(vector_float3)p normal:(vector_float3)n uv:(vector_float2)uv color:(vector_float4)color;
- (uint32_t)vertex:(vector_float3)p normal:(vector_float3)n uv:(vector_float2)uv light:(float)light;
// Edit the semantic fourth color channel before taking an immutable snapshot.
- (void)setColorW:(float)value atVertex:(uint32_t)index;
- (void)appendTriangles:(NSData *)triangles slot:(NSInteger)slot offset:(uint32_t)offset;
- (void)triangle:(NSInteger)slot;
- (void)triangle:(NSInteger)slot a:(uint32_t)a b:(uint32_t)b c:(uint32_t)c;
- (void)quad:(NSInteger)slot;
/// Finish vertex edits first. Rewrites indices in place and invalidates prior vertex IDs.
- (void)mergeMatchingVertices;
/// Consume the current stores into an immutable mesh and reset this batch for reuse.
/// Unlike `mesh`, this does not snapshot-copy the bulk vertex, color, or index bytes.
- (nullable LCMesh *)finishMesh;
- (nullable LCMesh *)mesh;
@end

typedef NS_ENUM(NSInteger, LCBuildingUse) {
    LCBuildingUseEnclosed, LCBuildingUseRetail, LCBuildingUseShelter, LCBuildingUseFuel,
    LCBuildingUseGarage, LCBuildingUseHotel = 6, LCBuildingUseSkybridge, LCBuildingUseApartments,
    LCBuildingUseVilla, LCBuildingUseBungalow, LCBuildingUseCottage, LCBuildingUseShack
};

// Survey code 5 is reserved and must be rejected before casting to the enum.
static inline BOOL LCBuildingUseValid(NSInteger code) {
    return (code >= LCBuildingUseEnclosed && code <= LCBuildingUseGarage) ||
           (code >= LCBuildingUseHotel && code <= LCBuildingUseShack);
}

static inline BOOL LCDetachedUse(LCBuildingUse use) { return use >= LCBuildingUseVilla && use <= LCBuildingUseShack; }

typedef NS_ENUM(NSInteger, LCBuildingStyle) {
    LCBuildingStyleTenement, LCBuildingStyleStucco, LCBuildingStyleOffice, LCBuildingStyleFactory,
    LCBuildingStyleWeathered, LCBuildingStyleModern, LCBuildingStyleVilla, LCBuildingStyleHistoric,
    LCBuildingStyleArtDeco, LCBuildingStyleGrandHotel, LCBuildingStyleGothic,
    LCBuildingStyleClassicalCivic, LCBuildingStyleMarketHall, LCBuildingStyleHeritage,
    LCBuildingStyleModernGlass, LCBuildingStyleSeasideHotel, LCBuildingStyleIndustrialLandmark,
    LCBuildingStyleIndustrialStack, LCBuildingStyleIndustrialSilo, LCBuildingStyleMaritime,
    LCBuildingStyleMaritimeLantern, LCBuildingStyleCivicClock
};

static inline BOOL LCBuildingLandmarkSolid(LCBuildingStyle style) {
    return style==LCBuildingStyleIndustrialStack || style==LCBuildingStyleIndustrialSilo ||
           style==LCBuildingStyleMaritimeLantern || style==LCBuildingStyleCivicClock;
}
static inline BOOL LCBuildingLandmarkMargins(LCBuildingStyle style) {
    return style==LCBuildingStyleArtDeco || style==LCBuildingStyleGrandHotel ||
           style==LCBuildingStyleClassicalCivic || style==LCBuildingStyleHeritage ||
           style==LCBuildingStyleModernGlass || style==LCBuildingStyleSeasideHotel || style==LCBuildingStyleMaritime;
}

typedef NS_ENUM(NSInteger, LCBuildingRecess) {
    LCBuildingRecessFlush, LCBuildingRecessArcade, LCBuildingRecessInset
};

typedef NS_ENUM(NSInteger, LCBuildingRoofFinish) {
    LCBuildingRoofUnknown, LCBuildingRoofZinc, LCBuildingRoofSlate, LCBuildingRoofTile,
    LCBuildingRoofGlass, LCBuildingRoofPlanted
};

typedef NS_ENUM(NSInteger, LCBuildingFacadeProfile) {
    LCBuildingFacadeStandard, LCBuildingFacadeMetal, LCBuildingFacadeMasonry, LCBuildingFacadePaint
};

typedef NS_ENUM(NSInteger, LCBuildingAdvertising) {
    LCBuildingAdvertisingNone, LCBuildingAdvertisingMapped, LCBuildingAdvertisingStreetFacing
};

typedef NS_ENUM(NSInteger, LCBuildingShopKind) {
    LCBuildingShopRetail, LCBuildingShopDining, LCBuildingShopHotel, LCBuildingShopBakery,
    LCBuildingShopServices
};

enum {
    LCBuildingOpeningService = 30, LCBuildingOpeningShutter = 32, LCBuildingOpeningShopShutter = 33,
    LCBuildingOpeningRevolving, LCBuildingOpeningOpenPassage, LCBuildingOpeningSliding
};

@class LCPlate, LCPhotoRecord, LCPhotoSource;

@interface LCBuildingSupport : NSObject
@property(nonatomic, readonly) vector_float2 center, along, extent;
@property(nonatomic, readonly) float ground;
@end

@interface LCBuildingRun : NSObject
@property(nonatomic, readonly) float left, right;
@property(nonatomic, readonly) NSInteger count;
@property(nonatomic, readonly) NSData *clearance;
@end

@interface LCBuildingOpening : NSObject
@property(nonatomic, readonly) float left, right, sill;
@property(nonatomic, readonly) NSInteger layout;
@end

typedef struct {
    float left, right, depth, soffit, post, rise;
    unsigned count;
    vector_float2 supports[4]; // x along frontage, actual terrain elevation
} LCHousePorch;

@interface LCBuildingFront : NSObject
@property(nonatomic, readonly) LCHousePorch porch;
@property(nonatomic, readonly) vector_float2 core;
@property(nonatomic, readonly) float lintel;
@property(nonatomic, readonly) LCBuildingRecess recess;
@property(nonatomic, readonly) NSArray<LCBuildingOpening *> *openings;
@property(nonatomic, readonly) BOOL hasCore;
@end

@interface LCBuildingShop : NSObject
- (nullable instancetype)initWithReader:(LCMeshReader *)reader;
@property(nonatomic, readonly) LCBuildingShopKind kind;
@property(nonatomic, readonly) NSString *name;
@property(nonatomic, readonly) float end;
@end

@interface LCBuildingWall : NSObject
@property(nonatomic, readonly) vector_float2 start, along, groundAtEnds;
@property(nonatomic, readonly) float width, base, top;
@property(nonatomic, readonly, nullable) NSNumber *facingRoof;
@property(nonatomic, readonly) vector_float4 light;
@property(nonatomic, readonly) BOOL serviceWall, utilityWall, mainFront, streetFront;
@property(nonatomic, readonly) LCBuildingAdvertising advertising;
@property(nonatomic, readonly) NSArray<LCBuildingShop *> *shops;
@property(nonatomic, readonly, nullable) LCBuildingFront *front;
@property(nonatomic, readonly) NSArray<LCBuildingRun *> *runs;
@property(nonatomic, readonly, nullable) LCPlate *plate;
- (instancetype)initFrom:(vector_float2)start to:(vector_float2)end base:(float)base top:(float)top plate:(LCPlate *)plate;
- (NSInteger)firstFloor:(LCRegionalBuilding *)plan;
- (BOOL)hasBase:(LCRegionalBuilding *)plan;
- (NSRange)roofBand:(LCRegionalBuilding *)plan;
- (NSRange)exposure:(LCRegionalBuilding *)plan floor:(NSInteger)floor;
@end

@interface LCBuildingRoof : NSObject
@property(nonatomic, readonly) LCBuildingRoofFinish finish;
@property(nonatomic, readonly) NSData *vertices;
@end

@interface LCBuildingFacade : NSObject
@property(nonatomic, readonly) LCBuildingFacadeProfile profile;
@property(nonatomic, readonly) vector_float3 color;
@property(nonatomic, readonly) NSArray<LCBuildingShop *> *shops;
@end

@interface LCRegionalBuilding : NSObject
/// Optional surveyed terrain for ground-level wall art; standalone models use their street datum.
@property(nonatomic,copy,nullable) LCGround siteGround;
/// The standalone catalog viewer adds its own surveyed crown, vents and HVAC.
@property(nonatomic) BOOL suppliesRoofEquipment;
- (nullable instancetype)initWithReader:(LCMeshReader *)reader;
@property(nonatomic, readonly, nullable) LCBuildingRoof *roofDetails;
@property(nonatomic, readonly, nullable) LCBuildingFacade *facade;
@property(nonatomic, readonly) float bottom, top, street, streetHeight, storey, parapetHeight;
@property(nonatomic, readonly) NSInteger seed, floors, wear, stripe;
/// Appearance only; the stable building seed still owns geometry, doors and simulation.
@property(nonatomic, readonly) uint32_t facadeVariation;
@property(nonatomic, readonly) LCPhotoSource *photographicSource;
@property(nonatomic, readonly) LCBuildingStyle style;
/// Optional authored district-art portfolio ID; 0 preserves surveyed/default appearance.
@property(nonatomic, readonly) uint8_t districtArt;
@property(nonatomic, readonly) LCBuildingUse use;
@property(nonatomic, readonly) BOOL open, usesHistoricBrick;
@property(nonatomic, readonly) NSArray<LCBuildingSupport *> *supports;
@property(nonatomic, readonly) NSData *outline, *roof;
@property(nonatomic, readonly) NSArray<LCBuildingWall *> *walls;
@property(nonatomic, readonly) vector_float3 low, high;
- (nullable instancetype)initWithContour:(NSData *)contour walls:(NSArray<LCBuildingWall *> *)walls
                                  height:(float)height floors:(NSInteger)floors ground:(float)ground seed:(NSInteger)seed;
- (float)floorBase:(NSInteger)level;
- (NSInteger)floorIndexAt:(float)y;
@end

@interface LCRegionalPlans : NSObject
@property(nonatomic,copy,nullable) LCGround siteGround;
@property(nonatomic, readonly) vector_float2 low;
- (nullable instancetype)initWithData:(NSData *)data error:(NSError * _Nullable * _Nullable)error;
/// Independent editable decode for authoring and standalone catalogue clients.
- (nullable NSArray<LCRegionalBuilding *> *)plansForKey:(NSInteger)key error:(NSError * _Nullable * _Nullable)error;
/// Runtime immutable view. Consumers retain the returned array while using its
/// plans; the index shares that exact decode without owning its lifetime.
- (nullable NSArray<LCRegionalBuilding *> *)residentPlansForKey:(NSInteger)key error:(NSError * _Nullable * _Nullable)error;
@end

typedef struct { float l, r, b, t; } LCFacadeRect;
typedef struct { LCFacadeRect rect; float depth; BOOL arched; } LCFacadeCut;
// The opening is architectural. Its fitted joinery can change without moving the sill,
// head, reveals or wall. Closed timber panels have no breakable panes.
typedef NS_ENUM(uint8_t, LCWindowFinish) { LCWindowOriginal, LCWindowBoarded, LCWindowRefitted };
typedef struct { LCFacadeRect rect; float depth; BOOL measured; LCWindowFinish finish; } LCWindowBay;
typedef struct { LCWindowFinish finish; NSInteger floor; float center, radius; } LCWindowRepairRun;
LCWindowRepairRun LCWindowRepairForWall(LCRegionalBuilding *plan, LCBuildingWall *wall);
LCWindowFinish LCWindowFinishInRun(LCWindowRepairRun run, NSInteger floor, LCFacadeRect opening);
typedef struct { vector_float2 start, along; LCFacadeRect rect; } LCWindowBayID;
typedef NS_ENUM(NSInteger, LCFacadeEdge) { LCFacadeEdgeLeft, LCFacadeEdgeRight, LCFacadeEdgeHead, LCFacadeEdgeBase };
typedef struct { LCFacadeEdge edge; vector_float3 origin, across, up; } LCFacadeReveal;

static inline float LCFacadeRectWidth(LCFacadeRect rect) { return rect.r - rect.l; }
static inline float LCFacadeRectHeight(LCFacadeRect rect) { return rect.t - rect.b; }
static inline vector_float2 LCFacadeRectCenter(LCFacadeRect rect) { return (vector_float2){(rect.l + rect.r) / 2, (rect.b + rect.t) / 2}; }
static inline BOOL LCFacadeRectContains(LCFacadeRect rect, vector_float2 point) {
    return point.x > rect.l && point.x < rect.r && point.y > rect.b && point.y < rect.t;
}
void LCFacadeCutReveals(LCFacadeCut cut, void (^emit)(LCFacadeReveal surface));
void LCFacadeBandSubtract(LCFacadeRect *remaining, LCFacadeCut cut,
                          void (^panel)(LCFacadeRect rect),
                          void (^spandrel)(vector_float2 a, vector_float2 b, float top));
vector_float2 LCWindowGlassCode(NSInteger exposure, NSInteger shift, NSInteger wear);
BOOL LCBuildingWallWindow(LCBuildingWall *wall, vector_float2 point, LCRegionalBuilding *plan, LCWindowBay *bay);
void LCWindowBayBars(LCWindowBay bay, void (^emit)(LCFacadeRect rect, BOOL vertical));
NSData *LCWindowBayPanes(LCWindowBay bay);
NSData *LCWindowBayKey(LCWindowBay bay, LCBuildingWall *wall);
NSValue *LCFacadeRectKey(LCFacadeRect rect);
static inline LCFacadeRect LCFacadeRectValue(NSValue *box) {
    LCFacadeRect rect;
    [box getValue:&rect size:sizeof(rect)];
    return rect;
}

typedef NS_ENUM(NSInteger, LCBuildingDetail) {
    LCBuildingDetailSkyline, LCBuildingDetailFlat, LCBuildingDetailClose
};
typedef NS_ENUM(uint8_t, LCBuildingFacadeRenderStyle) {
    LCBuildingFacadeRenderStylePhoto = 0,
    LCBuildingFacadeRenderStyleProceduralUpper = 1,
};
LCBuildingDetail LCBuildingDetailLevel(LCBuildingDetail previous, float distance);
typedef NSDictionary<NSData *, NSSet<NSValue *> *> LCBuildingDamage;

@interface LCBuildingOutput : NSObject
@property(nonatomic, readonly, nullable) LCMesh *shell, *upper, *street, *balconies;
@end

@interface LCGarage : NSObject
@property(nonatomic, readonly) vector_float2 center, inward, across;
@property(nonatomic, readonly) float width, depth, lintel;
@property(nonatomic, readonly, nullable) NSNumber *exit, *maxHeight;
@property(nonatomic, readonly, nullable) NSString *access;
- (nullable instancetype)initWithDictionary:(NSDictionary *)record;
@end

LCBuildingOutput *LCBuildingGenerate(NSArray<LCRegionalBuilding *> *plans, NSArray<NSNumber *> *levels,
                                    LCBuildingDamage * _Nullable broken, NSArray<LCGarage *> * _Nullable garages);
LCBuildingOutput *LCBuildingGenerateWithFacadeStyle(NSArray<LCRegionalBuilding *> *plans, NSArray<NSNumber *> *levels,
                                    LCBuildingDamage * _Nullable broken, NSArray<LCGarage *> * _Nullable garages,
                                    LCBuildingFacadeRenderStyle style);
LCBuildingOutput *LCBuildingGenerateAtDetail(NSArray<LCRegionalBuilding *> *plans, LCBuildingDetail detail);
NSDictionary *LCArchitectureCatalog(void);
NSArray<NSDictionary *> *LCFittedFacades(void);
NSArray<NSNumber *> *LCFacadeChoices(NSInteger skyline, NSInteger floors);
NSArray<NSNumber *> *LCFacadeRow(NSInteger skyline, NSInteger floors);
NSInteger LCFacadeNamed(NSString *name);
NSInteger LCMeshFittedWindowStart(void);
NSInteger LCMeshBayStart(void);
NSInteger LCMeshPanelStart(void);
NSInteger LCMeshWeatheredPlaster(void);
NSInteger LCMeshCleanPlaster(void);
NSInteger LCMeshPlasterTrim(void);
NSInteger LCMeshElevationStart(void);
NSInteger LCMeshPhotoPierStart(void);
BOOL LCMeshIsPhotoPier(NSInteger slot);
NSInteger LCMeshLandmarkAshlar(void);
NSInteger LCMeshLandmarkStainedGlass(void);
NSInteger LCMeshLandmarkClock(void);
// Eight source-exact 512² decal pages preserve the original 1024×2048 ink
// chart. Page zero retains the old reserved slot; all other roles append.
#define LCStreetArtPageCount 8
NSInteger LCStreetArtPageForIndex(NSInteger index);
NSInteger LCMeshStreetArtPageStart(void);
NSInteger LCMeshStreetArtPageSlot(NSInteger page, BOOL overpaint);
NSInteger LCStreetArtPageForSlot(NSInteger slot);
BOOL LCMeshIsStreetArt(NSInteger slot);
BOOL LCMeshIsStreetArtOverpaint(NSInteger slot);
vector_float2 LCStreetArtAtlasUV(NSInteger slot, vector_float2 pageUV);
NSInteger LCMeshMaterialCount(void);
// Additional materials are only for the actual front of an authored illuminated fascia.
NSArray<NSNumber *> *LCNightMarqueeSources(void);
NSDictionary * _Nullable LCNightMarqueeProfile(NSInteger sourceSlot);
NSInteger LCNightMarqueeSlot(NSInteger sourceSlot);
BOOL LCMeshIsFittedFacade(NSInteger slot);
BOOL LCMeshIsFittedWindow(NSInteger slot);
BOOL LCMeshIsStorefront(NSInteger slot);
BOOL LCMeshIsElevation(NSInteger slot);

@interface LCPhotoSource : NSObject {
    __weak SCNMaterial *_masonryMaterial;
    __weak id _originalRaster;
}
@property(nonatomic, readonly) LCPhotoRecord *record;
@property(nonatomic, readonly) BOOL landmarkOnly;
@property(nonatomic, readonly) NSInteger levels, slot, masonrySlot;
@property(nonatomic, readonly) float aspect;
@end

@interface LCPhotoSource (Materials)
/// Return an independent wall material and let its live original feed a pier crop.
- (SCNMaterial *)makeElevationMaterial;
- (SCNMaterial *)makeElevationMaterialUsingOriginal:(BOOL * _Nullable)original;
@property(nonatomic, readonly) SCNMaterial *masonryMaterial;
@end
@interface LCPhotoTile : NSObject
@property(nonatomic, readonly) LCPhotoSource *source;
@property(nonatomic, readonly) LCFacadeRect area;
@property(nonatomic, readonly) float coverage, anchor, vertical, verticalOrigin;
@property(nonatomic, readonly) NSInteger floorStrip;
@property(nonatomic, readonly) BOOL masonry;
@end
NSArray<LCPhotoSource *> *LCPhotoElevationCatalog(void);
NSString *LCPhotoSeries(NSString *name);
/// The chosen complete photographed source is stable across wall, storey and LOD.
LCPhotoSource *LCSelectPhotoElevationSource(LCRegionalBuilding *plan);
NSArray<LCPhotoSource *> *LCPhotoElevationChoices(LCRegionalBuilding *plan, LCBuildingRun *run, NSRange floors);
/// All named finishes reference the existing shared photo catalogue.
NSDictionary * _Nullable LCDistrictArtProfile(uint8_t identifier);
NSString * _Nullable LCDistrictArtFamilyBlind(NSString *family);
NSInteger LCArchitecturePanelNamed(NSString *name);
NSArray<LCPhotoTile *> *LCPhotoElevationTiles(LCRegionalBuilding *plan, LCBuildingRun *run, NSRange floors);
LCPlate *LCPhotoElevationPlate(LCPhotoTile *tile, LCBuildingDetail detail);
LCPlate *LCPhotoElevationPlateForWall(LCPhotoTile *tile, LCBuildingDetail detail, LCWindowRepairRun repair, NSInteger floor);
LCPlate *LCPhotoElevationPlateInArea(LCPhotoTile *tile, LCBuildingDetail detail, LCFacadeRect area, NSInteger slot);

typedef struct { NSInteger slot; vector_float2 origin, size; } LCPlatePhoto;
typedef struct { LCWindowBay bay; LCPlatePhoto photo; NSInteger lining; BOOL through; } LCPlateOpening;
typedef struct { LCFacadeRect door; float depth; } LCPlateBalcony;
typedef struct { LCFacadeRect rect; float depth; LCPlatePhoto print; NSInteger paint; uint32_t edgeRGB; vector_float2 miter; } LCPlateSign;
typedef struct {
    NSInteger slot, lining, row, floorStrip;
    float tile, coverage, anchor, vertical;
    NSInteger signPaint;
    BOOL replaceDoors, replaceGarage, signsOnly, skyline;
    LCWindowRepairRun repair;
    NSInteger floor;
} LCPlateOptions;

@interface LCPlate : NSObject
@property(nonatomic) LCPlatePhoto photo, doorPrint;
@property(nonatomic) BOOL hasDoorPrint;
@property(nonatomic, readonly) NSMutableData *openings, *balconies, *signs;
- (void)insertBay:(LCWindowBay)bay photo:(LCPlatePhoto)photo lining:(NSInteger)lining area:(LCFacadeRect)area;
- (void)insert:(LCFacadeRect)rect depth:(float)depth photo:(LCPlatePhoto)photo lining:(NSInteger)lining area:(LCFacadeRect)area;
@end

LCPlateOptions LCPlateDefaults(NSInteger slot);
LCFacadeRect LCPlateFeatureRect(LCFeatureMark mark, LCPlatePhoto photo, LCFacadeRect area);
LCPlateSign LCPlateFeatureSign(LCFeatureMark mark, LCPlatePhoto photo, LCFacadeRect area, NSInteger paint);
LCPlate *LCPhotoRecordPlate(LCPhotoRecord *record, LCFacadeRect area, LCPlateOptions options, NSData * _Nullable reserved);
LCPlatePhoto LCPlateCrop(LCPlatePhoto photo, LCFacadeRect rect, LCFacadeRect area);

typedef struct { NSInteger index; float left, bottom, width, height; } LCBuildingMural;
BOOL LCBuildingWallMural(LCBuildingWall *wall, LCRegionalBuilding *plan, LCBuildingMural *mural);
BOOL LCBuildingWallOverpaint(LCBuildingWall *wall, LCRegionalBuilding *plan, LCBuildingMural primary, LCBuildingMural *tag);
BOOL LCBuildingWallGhostSign(LCBuildingWall *wall, LCRegionalBuilding *plan, LCBuildingMural *sign);

float LCParkingCeiling(LCRegionalBuilding * _Nonnull plan, NSInteger floor);

// MARK: - Elevation geometry

@class LCWallContacts;
typedef struct {
    __unsafe_unretained LCRegionalBuilding *plan;
    __unsafe_unretained LCBuildingWall *wall;
    __unsafe_unretained LCMeshBatch *shell, *upper, *street, *balconies;
    __unsafe_unretained LCBuildingDamage * _Nullable broken;
    __unsafe_unretained LCWallContacts * _Nullable contacts;
    LCBuildingDetail detail;
    float projection;
    LCBuildingFacadeRenderStyle facadeRenderStyle;
} LCElevation;

// Shared geometry of an exposed opaque industrial service wall, in local metres.
typedef struct {
    float footing, top, ventBottom, pitch, rib;
    NSInteger count;
} LCIndustrialServiceLayout;
BOOL LCIndustrialBayHasVent(LCRegionalBuilding *plan, LCBuildingWall *wall, LCIndustrialServiceLayout layout, NSInteger bay);
BOOL LCIndustrialServiceWallLayout(LCRegionalBuilding *plan, LCBuildingWall *wall, LCIndustrialServiceLayout * _Nullable out);
BOOL LCIndustrialServiceWallEligible(LCRegionalBuilding *plan, LCBuildingWall *wall);
BOOL LCIndustrialServiceWallDraw(LCElevation e);
BOOL LCIndustrialBlindWallDraw(LCElevation e);

static inline BOOL LCClose(LCElevation e) { return e.detail == LCBuildingDetailClose; }
static inline float LCClamp(float x, float a, float b) { return fminf(b, fmaxf(a, x)); }
vector_float3 LCWorld(LCElevation e, vector_float3 p);
vector_float3 LCOrigin(LCElevation e);
float LCShade(LCElevation e, vector_float3 p, vector_float3 n);
void LCEmitFace(LCElevation e, LCMeshBatch *batch, NSInteger slot, vector_float3 a, vector_float3 b,
            vector_float3 c, vector_float3 d, vector_float3 normal, vector_float2 size, vector_float2 origin,
            vector_float4 tint);
void LCPanelMesh(LCElevation e, LCMeshBatch *batch, NSInteger slot, float l, float r, float b, float t,
                 float z, vector_float2 uvSize, vector_float2 uvOrigin, vector_float4 tint);
void LCFacadePanel(LCElevation e, float l, float r, float b, float t, float z);
void LCEmitSide(LCElevation e, LCMeshBatch *batch, NSInteger slot, float x, float b, float t, float z, float end, vector_float2 light);
void LCSlab(LCElevation e, LCMeshBatch *batch, NSInteger slot, float l, float r, float y, float z, float end, vector_float2 light);
void LCPost(LCElevation e, float l, float r, float b, float t, float z, float end, NSInteger slot);
void LCGroundFront(LCElevation e);
NSInteger LCBlindWallSlot(LCRegionalBuilding *plan);
vector_float2 LCFacadeOrigin(LCRegionalBuilding *plan, NSInteger facade);
void LCHouseFlue(LCElevation e);
void LCRoof(LCMeshBatch *batch, LCRegionalBuilding *plan);
void LCRoofAtDetail(LCMeshBatch *batch, LCRegionalBuilding *plan, LCBuildingDetail detail);

// Regional flat-roof equipment shares the built roof footprint and photo palette.
typedef NS_ENUM(NSInteger,LCRoofDeviceKind) { LCRoofVent,LCRoofAirHandler,LCRoofTank };
typedef struct { vector_float2 center,axis,half; LCRoofDeviceKind kind; } LCRoofDevice;
BOOL LCRoofEquipmentFits(LCRegionalBuilding *plan,LCRoofDevice device);
NSData *LCRoofEquipmentPlan(LCRegionalBuilding *plan);
void LCRoofEquipmentDraw(LCMeshBatch *batch,LCRegionalBuilding *plan,LCBuildingDetail detail);
void LCRoofFittings(LCElevation e, LCBuildingRoof *roof, LCBuildingFront *front);
void LCParkingBays(LCElevation e);
void LCParkingColumns(LCMeshBatch *batch, LCRegionalBuilding *plan, LCBuildingDetail detail, NSArray<LCGarage *> *garages);
void LCPlateMarquee(LCElevation e, LCPlateSign sign);
NSInteger LCHouseVillaFamily(LCRegionalBuilding *plan);
NSInteger LCHouseRoofSlot(LCRegionalBuilding *plan);
vector_float2 LCHouseRoofUV(LCRegionalBuilding *plan,vector_float3 p,vector_float3 n);
NSInteger LCHouseTrimSlot(LCRegionalBuilding *plan);
NSInteger LCHouseWallSlot(LCRegionalBuilding *plan);
void LCHouseElevation(LCElevation e);
void LCHouseWindowBays(LCRegionalBuilding *plan, LCBuildingWall *wall, NSInteger floor,
                      void (^emit)(LCWindowBay window, NSUInteger sequence));
BOOL LCHouseWindow(LCBuildingWall *wall, vector_float2 point, LCRegionalBuilding *plan, LCWindowBay *bay);
void LCDrawWindowRepair(LCElevation e, LCMeshBatch *batch, LCWindowBay bay, float depth, NSSet * _Nullable damage);
void LCPlateSurface(LCElevation e, LCPlate *plate, LCFacadeRect area, LCMeshBatch *batch);
void LCUpperPhotoSurface(LCElevation e, LCPlate *plate, LCFacadeRect area);
void LCBalcony(LCElevation e, LCFacadeRect door, float depth);
void LCLedge(LCElevation e, LCMeshBatch *batch, float l, float r, float y, float depth,
             float thickness, float z, NSInteger slot, void (^ _Nullable front)(void));
void LCLining(LCElevation e, LCFacadeCut cut, LCMeshBatch *batch, NSInteger slot, float z, float contact,
              vector_float2 (^ _Nullable uv)(vector_float3 point, vector_float3 normal));
#define LC2(x, y) ((vector_float2){x, y})
#define LC3(x, y, z) ((vector_float3){x, y, z})
#define LC4(x, y, z, w) ((vector_float4){x, y, z, w})
#define LCWHITE LC4(1, 1, 1, 1)
#define LCZERO LC2(0, 0)
#define LCUNIT LC2(1, 1)

@interface LCWallContacts : NSObject
@end

void LCFinishWall(LCElevation e);
vector_float2 LCBlindUV(LCElevation e, float x, float y);
NSInteger LCMasonrySlot(LCElevation e);
void LCContactBox(LCElevation e, vector_float3 low, vector_float3 high);
void LCPlainPanel(LCElevation e, LCMeshBatch *batch, NSInteger slot, float l, float r, float b, float t, float z);
void LCBlindPanel(LCElevation e, NSInteger slot, float l, float r, float b, float t, float z);
void LCFin(LCElevation e, LCMeshBatch *batch, NSInteger slot, float l, float r, float b, float t,
           float z, float end, float contact);
void LCLedgeAO(LCElevation e, LCMeshBatch *batch, float l, float r, float y, float depth,
               float thickness, float z, NSInteger slot, BOOL bakedShadow, const vector_float3 * _Nullable paint, vector_float2 miter, void (^ _Nullable front)(void));
void LCSubtractOpening(LCElevation e, LCFacadeCut cut, LCFacadeRect *remaining, float z);
// MARK: - Street photographs

@interface LCStorefrontPhoto : LCPhotoRecord
@property(nonatomic, readonly) NSInteger slot;
@property(nonatomic, readonly) float sourceAspect;
@end
typedef struct {
    NSInteger slot;
    LCFacadeRect area;
    LCWindowBay window;
    LCPlateSign marquee;
    vector_float2 uvOrigin, uvSize;
} LCStreetTile;
NSArray<LCStorefrontPhoto *> *LCStorefronts(NSString *trade);
LCStorefrontPhoto *LCStorefrontSelect(LCRegionalBuilding *plan, NSInteger index, NSString *trade);
/// Outward distances from the surveyed structural wall; cap includes the face.
typedef struct { float face, cap, bandHeight; NSInteger finish; } LCGroundSection;
typedef struct { LCGroundSection section; vector_float2 turns; } LCStreetCourse;
LCGroundSection LCGroundSectionForGrid(NSInteger grid);
NSInteger LCGroundMaterialStart(void);
NSDictionary *LCGroundSwatch(NSInteger slot);
SCNMaterial *LCGroundSectionMaterial(NSInteger slot);
NSArray<SCNMaterial *> *LCGroundSectionMaterials(void);
SCNMaterial *LCMasonrySwatch(NSString *path,NSString *name,CGRect pixels);
LCGroundSection LCStreetCladding(LCRegionalBuilding *plan, LCBuildingWall *wall);
LCStreetCourse LCStreetCourseForWall(LCRegionalBuilding *plan, LCBuildingWall *wall);
/// Solid quadrilateral cross-sections including mitered returns and open door recesses.
void LCStreetVolumes(LCRegionalBuilding *plan, LCBuildingWall *wall,
                     void (^box)(const vector_float2 *corners, float bottom, float top));
void LCCladGroundFront(LCElevation e, LCStreetCourse course, NSData *tiles);
float LCStreetProjection(LCRegionalBuilding *plan, LCBuildingWall *wall);
NSData *LCStreetTiles(LCRegionalBuilding *plan, LCBuildingWall *wall);
NSInteger LCPlanBaseSkyline(LCRegionalBuilding *plan);
NSInteger LCPlanFacadeImage(LCRegionalBuilding *plan);
void LCRoofAccess(LCElevation e, vector_float2 core);
NS_ASSUME_NONNULL_END
