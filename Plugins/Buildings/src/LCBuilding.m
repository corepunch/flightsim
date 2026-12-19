#import "LCFacade.h"
#import "LCRollingShutter.h"
#import "LCBuilding.h"
#import "LCTextureCatalog.h"
#import "LCPalette.h"
#import "LCRandom.h"
#import "LCMeshBuilder.h"
#import "LCMath.h"

static NSString *LCKindName(LCArchetype archetype) {
    switch (archetype) {
        case LCArchetypeTenement: return @"tenement";
        case LCArchetypeOffice: return @"office";
        case LCArchetypeTower: return @"tower";
        case LCArchetypeWarehouse: return @"warehouse";
        case LCArchetypePub: return @"pub";
        case LCArchetypeChurch: return @"church";
        case LCArchetypeCivic: return @"block";
    }
    return @"block";
}

static void LCPaint(SCNGeometry *geo, SCNMaterial *material, int slots) {
    NSMutableArray *mats = [NSMutableArray arrayWithCapacity:(NSUInteger)slots];
    for (int i = 0; i < slots; i++) {
        [mats addObject:material];
    }
    geo.materials = mats;
}

static CGPoint LCRoofUV(SCNVector3 p) {
    return CGPointMake(p.x / 2.0, p.z / 2.0);
}

@interface LCBuilding ()
@property (nonatomic, readwrite, strong) SCNNode *node;
@property (nonatomic, readwrite) float width;
@property (nonatomic, readwrite) float depth;
@property (nonatomic, readwrite) float height;
@property (nonatomic, readwrite) float crown;
@property (nonatomic, readwrite, copy) NSString *kindName;
@property (nonatomic, readwrite, copy) NSString *blurb;
@property (nonatomic, readwrite, copy) NSString *debugLine;
@end

@implementation LCBuilding {
    LCTextureCatalog *_catalog;
    LCPalette *_palette;
    LCRandom *_rng;
    LCTexture *_podiumTex;
    LCTexture *_shaftTex;
    LCTexture *_sideTex;
    int _bays;
    int _copies;
    float _groundH;
    float _bandH;
    float _parapetH;
    BOOL _fireEscape;
    BOOL _awning;
    BOOL _canopy;
    BOOL _water;
    BOOL _billboard;
    BOOL _penthouse;
    BOOL _bulkhead;
    BOOL _antenna;
    BOOL _steeple;
    BOOL _industrialSide;
    int _acCount;
    int _vents;
    float _top;
    float _podiumOut;
    float _podiumSide;
    LCBuildingSpec *_spec;
    LCRollingShutter *_garageShutter;
    LCPanel _garage;
    // Front panels, so features extrude from the matching slice of the photo.
    float _frontX0[16];
    float _frontX1[16];
    float _frontY0[16];
    float _frontY1[16];
    float _frontV0[16];
    float _frontV1[16];
    float _frontZ[16];
    int _frontSource[16];
    int _frontCount;
}

#pragma mark - Factory

+ (instancetype)buildingOfArchetype:(LCArchetype)archetype
                            catalog:(LCTextureCatalog *)catalog
                            palette:(LCPalette *)palette
                             random:(LCRandom *)rng
                        fireEscape:(BOOL)fireEscape {
    LCBuilding *building = [[LCBuilding alloc] init];
    building->_catalog = catalog;
    building->_palette = palette;
    building->_rng = rng;
    building->_fireEscape = fireEscape;
    building.width = 10.f;
    building.depth = 12.f;
    building->_bandH = 8.f;
    building->_copies = 1;
    building->_parapetH = 0.85f;
    building.kindName = LCKindName(archetype);
    switch (archetype) {
        case LCArchetypeTenement: [building configureTenement]; break;
        case LCArchetypeOffice: [building configureOffice]; break;
        case LCArchetypeTower: [building configureTower]; break;
        case LCArchetypeWarehouse: [building configureWarehouse]; break;
        case LCArchetypePub: [building configurePub]; break;
        case LCArchetypeChurch: [building configureChurch]; break;
        case LCArchetypeCivic: [building configureCivic]; break;
    }
    [building finishProps];
    [building assemble];
    return building;
}

+ (instancetype)buildingWithSpec:(LCBuildingSpec *)spec
                         catalog:(LCTextureCatalog *)catalog
                         palette:(LCPalette *)palette {
    LCBuilding *building = [[LCBuilding alloc] init];
    building->_catalog = catalog;
    building->_palette = palette;
    uint32_t seed = spec.seed == 0 ? 1 : spec.seed;
    building->_rng = [[LCRandom alloc] initWithSeed:seed];
    building->_spec = spec;
    int floors = spec.floors < 1 ? 1 : spec.floors;
    float storey = spec.floorHeight > 2.2f ? spec.floorHeight : 3.3f;
    BOOL shop = spec.shop.length > 0;
    building.kindName = shop ? @"tenement" : (spec.hasGarage ? @"warehouse" : @"block");
    building.width = spec.width > 4.f ? spec.width : 12.f;
    building.depth = spec.depth > 4.f ? spec.depth : 11.f;
    LCTexture *facade = [catalog textureNamed:spec.facade];
    if (!facade) {
        facade = [catalog textureWithRole:LCTextureRoleUpper random:building->_rng]
            ?: [catalog textureWithRole:LCTextureRoleOffice random:building->_rng];
    }
    building->_shaftTex = facade;
    if (shop) {
        building->_podiumTex = [catalog textureNamed:spec.shop]
            ?: [catalog textureWithRole:LCTextureRoleShop random:building->_rng];
        building->_bays = building->_podiumTex ? 1 : 0;
    }
    building->_sideTex = [catalog textureNamed:spec.side];
    [building finishProps];
    LCStoreys layout = LCLayoutStoreys(floors * storey, floors, storey);
    BOOL podium = building->_podiumTex != nil;
    int bands = podium ? layout.upperCount : floors;
    building->_groundH = podium ? layout.street : 0;
    building->_copies = facade && facade.aspect < 2.2f ? MIN(1, bands) : bands;
    building->_bandH = building->_copies == 1 ? bands * storey : storey;
    building->_podiumOut = podium ? 1.15f : 0.7f;
    building->_podiumSide = 0.16f;
    building->_parapetH = 0.85f;
    if (spec.hasGarage) {
        float width = fminf(spec.garageWidth > 1.4f ? spec.garageWidth : 3.1f, building.width - 0.7f);
        float limit = fmaxf(0, (building.width - width) / 2 - 0.35f);
        float x = lc_clampf(spec.garageX, -limit, limit);
        building->_garage = (LCPanel){x-width/2, x+width/2, 0, fminf(2.7f,storey-0.2f)};
    }
    [building assemble];
    return building;
}

- (void)setGarageOpen:(float)open {
    [_garageShutter setOpen:open];
}

- (int)clampTiles:(float)span tile:(float)tile hi:(int)hi {
    if (tile < 0.4f) {
        tile = 0.4f;
    }
    int n = (int)lroundf(span / tile);
    if (n < 1) n = 1;
    if (n > hi) n = hi;
    return n;
}

#pragma mark - Archetypes

- (void)configureTenement {
    BOOL found = NO;
    for (int attempt = 0; attempt < 32 && !found; attempt++) {
        BOOL wantShop = [_rng chance:0.84f];
        LCTexture *podium = nil;
        if (wantShop) {
            podium = [_rng chance:0.36f]
                ? [_catalog textureWithRole:LCTextureRoleShutter random:_rng]
                : [_catalog textureWithRole:LCTextureRoleShop random:_rng];
            if (!podium) {
                podium = [_catalog textureWithRole:LCTextureRoleShop random:_rng];
            }
        }
        BOOL asStrip = [_rng chance:0.30f];
        LCTexture *stripTry = [_catalog textureWithRole:LCTextureRoleStrip random:_rng];
        if (stripTry && stripTry.aspect < 1.4f) {
            asStrip = NO;
        }
        LCTexture *shaft = nil;
        if (asStrip) {
            shaft = [_catalog textureWithRole:LCTextureRoleStrip random:_rng];
            if (!shaft) asStrip = NO;
        }
        if (!shaft) {
            shaft = [_catalog textureWithRole:LCTextureRoleUpper random:_rng];
        }
        if (!shaft) {
            shaft = [_catalog textureWithRole:LCTextureRoleOffice random:_rng];
        }
        if (!shaft) {
            break;
        }

        float groundH = 0;
        float width = 0;
        int bays = 0;
        if (podium) {
            BOOL wideStrip = podium.aspect > 2.4f;
            groundH = wideStrip ? [_rng fBetween:3.15f and:3.7f] : [_rng fBetween:3.55f and:4.5f];
            float bayW = groundH * podium.aspect;
            float minBay = wideStrip ? 8.f : 3.5f;
            float maxBay = wideStrip ? 16.5f : 12.5f;
            if (bayW < minBay || bayW > maxBay) continue;
            int maxBays = wideStrip ? 1 : (bayW < 6.2f ? 3 : (bayW < 9.f ? 2 : 1));
            bays = [_rng iBetween:1 and:maxBays];
            width = bayW * (float)bays;
        } else {
            width = [_rng fBetween:7.5f and:14.f];
        }
        if (width < 6.f || width > 26.f) continue;

        float bandH = 0;
        int copies = 1;
        if (asStrip) {
            bandH = width / shaft.aspect;
            if (bandH < 2.15f || bandH > 6.5f) continue;
            int minC = (int)ceilf(7.0f / bandH);
            int maxC = (int)floorf(18.f / bandH);
            if (minC < 1) minC = 1;
            if (maxC < minC) continue;
            copies = [_rng iBetween:minC and:maxC];
        } else {
            bandH = width / shaft.aspect;
            if (bandH < 6.0f || bandH > 24.f) continue;
        }

        _podiumTex = podium;
        _shaftTex = shaft;
        _bays = bays;
        _groundH = podium ? groundH : 0;
        _bandH = bandH;
        _copies = copies;
        self.width = width;
        found = YES;
    }
    if (!found) {
        _shaftTex = [_catalog textureWithRole:LCTextureRoleUpper random:_rng]
            ?: [_catalog textureWithRole:LCTextureRoleOffice random:_rng];
        _podiumTex = [_catalog textureWithRole:LCTextureRoleShop random:_rng];
        self.width = 10.f;
        _bays = _podiumTex ? 1 : 0;
        _groundH = _podiumTex ? lc_clampf(self.width / _podiumTex.aspect, 3.4f, 5.2f) : 0;
        _copies = 1;
        _bandH = _shaftTex ? lc_clampf(self.width / _shaftTex.aspect, 7.f, 16.f) : 9.f;
    }
    self.depth = [_rng fBetween:8.4f and:14.5f];
    _parapetH = [_rng fBetween:0.7f and:1.15f];
    _awning = (_podiumTex != nil && _podiumTex.role == LCTextureRoleShop
               && ![_podiumTex hasFeatureKind:LCFeatureMarquee] && [_rng chance:0.6f]);
    _water = [_rng chance:0.62f];
    _billboard = [_rng chance:0.24f];
    _penthouse = [_rng chance:0.16f];
    _antenna = [_rng chance:0.5f];
    _acCount = [_rng iBetween:1 and:4];
    _vents = [_rng iBetween:0 and:1];
}

- (void)configureOffice {
    LCTexture *strip = [_catalog textureWithRole:LCTextureRoleStrip random:_rng];
    BOOL stacked = strip && strip.aspect > 2.2f && [_rng chance:0.72f];
    if (stacked) {
        float bandH = [_rng fBetween:2.7f and:4.4f];
        float width = lc_clampf(bandH * strip.aspect, 8.f, 16.f);
        bandH = width / strip.aspect;
        int minC = (int)ceilf(11.f / bandH);
        int maxC = (int)floorf(22.f / bandH);
        if (minC < 2) minC = 2;
        if (maxC < minC) maxC = minC;
        _shaftTex = strip;
        _copies = [_rng iBetween:minC and:maxC];
        _bandH = bandH;
        self.width = width;
    } else {
        LCTexture *plate = [_catalog textureWithRole:LCTextureRoleOffice random:_rng] ?: strip;
        _shaftTex = plate;
        _copies = 1;
        float width = [_rng fBetween:9.f and:16.f];
        float bandH = plate ? width / plate.aspect : 14.f;
        if (bandH < 9.f || bandH > 26.f) {
            float target = [_rng fBetween:12.f and:20.f];
            width = plate ? lc_clampf(target * plate.aspect, 8.f, 18.f) : width;
            bandH = plate ? width / plate.aspect : target;
        }
        self.width = width;
        _bandH = bandH;
    }
    self.depth = [_rng fBetween:10.f and:16.f];
    _parapetH = [_rng fBetween:0.75f and:1.2f];
    _penthouse = [_rng chance:0.5f];
    _antenna = [_rng chance:0.6f];
    _billboard = [_rng chance:0.14f];
    _acCount = [_rng iBetween:2 and:6];
    _vents = [_rng iBetween:0 and:2];
    _water = [_rng chance:0.08f];
    _fireEscape = NO;
}

- (void)configureTower {
    LCTexture *strip = [_catalog textureWithRole:LCTextureRoleStrip random:_rng];
    if (strip && strip.aspect < 1.4f) {
        // One whole tall facade, not a stacked floor band.
        float width = lc_clampf(24.f * strip.aspect, 8.f, 13.f);
        _shaftTex = strip;
        _copies = 1;
        _bandH = width / strip.aspect;
        self.width = width;
    } else if (strip) {
        float bandH = [_rng fBetween:2.8f and:4.1f];
        float width = lc_clampf(bandH * strip.aspect, 7.5f, 12.5f);
        bandH = width / strip.aspect;
        int copies = [_rng iBetween:7 and:11];
        if (copies * bandH > 52.f) {
            copies = (int)(52.f / bandH);
        }
        if (copies < 5) copies = 5;
        _shaftTex = strip;
        _copies = copies;
        _bandH = bandH;
        self.width = width;
    } else {
        LCTexture *plate = [_catalog textureWithRole:LCTextureRoleOffice random:_rng];
        _shaftTex = plate;
        _copies = 1;
        float width = plate ? lc_clampf(22.f * plate.aspect, 8.f, 14.f) : 10.f;
        _bandH = plate ? width / plate.aspect : 28.f;
        self.width = width;
    }
    self.depth = [_rng fBetween:10.f and:15.f];
    _parapetH = [_rng fBetween:0.85f and:1.35f];
    _penthouse = [_rng chance:0.8f];
    _antenna = YES;
    _billboard = [_rng chance:0.3f];
    _acCount = [_rng iBetween:3 and:6];
    _vents = [_rng iBetween:1 and:3];
    _fireEscape = NO;
    _water = NO;
}

- (void)configureWarehouse {
    _industrialSide = YES;
    LCTexture *front = [_catalog textureWithRole:LCTextureRoleIndustrial random:_rng];
    _shaftTex = front;
    _copies = 1;
    float width = 18.f;
    float bandH = 6.5f;
    if (front) {
        float wantH = [_rng fBetween:5.0f and:8.0f];
        width = wantH * front.aspect;
        if (width > 30.f) width = 30.f;
        if (width < 8.f) width = 8.f;
        bandH = width / front.aspect;
        if (bandH > 12.f) {
            bandH = 12.f;
            width = bandH * front.aspect;
        }
        if (bandH < 3.5f) {
            bandH = 3.5f;
            width = bandH * front.aspect;
        }
    }
    self.width = width;
    _bandH = bandH;
    self.depth = width < 12.f ? [_rng fBetween:6.5f and:11.f] : [_rng fBetween:12.f and:20.f];
    _parapetH = [_rng fBetween:0.4f and:0.8f];
    _canopy = [_rng chance:0.62f];
    _acCount = [_rng iBetween:0 and:2];
    _vents = [_rng iBetween:2 and:5];
    _antenna = [_rng chance:0.35f];
    _billboard = [_rng chance:0.1f];
    _water = [_rng chance:0.12f];
    _fireEscape = NO;
}

- (void)configurePub {
    LCTexture *front = [_catalog textureWithRole:LCTextureRolePub random:_rng]
        ?: [_catalog textureWithRole:LCTextureRoleShop random:_rng];
    _shaftTex = front;
    _copies = 1;
    float bandH = [_rng fBetween:4.4f and:6.0f];
    float width = front ? bandH * front.aspect : 12.f;
    width = lc_clampf(width, 7.f, 18.f);
    if (front) {
        bandH = width / front.aspect;
        bandH = lc_clampf(bandH, 3.6f, 7.5f);
    }
    self.width = width;
    _bandH = bandH;
    self.depth = [_rng fBetween:7.5f and:12.f];
    _parapetH = [_rng fBetween:0.4f and:0.7f];
    _acCount = [_rng iBetween:0 and:2];
    _vents = [_rng iBetween:0 and:1];
    _antenna = [_rng chance:0.2f];
    _fireEscape = NO;
    _water = NO;
    _billboard = NO;
    _penthouse = NO;
}

- (void)configureChurch {
    LCTexture *front = [_catalog textureWithRole:LCTextureRoleChurch random:_rng]
        ?: [_catalog textureWithRole:LCTextureRoleCivic random:_rng];
    _shaftTex = front;
    _copies = 1;
    float bandH = [_rng fBetween:11.f and:16.f];
    float width = front ? lc_clampf(bandH * front.aspect, 8.f, 20.f) : 12.f;
    if (front) {
        bandH = width / front.aspect;
    }
    self.width = width;
    _bandH = bandH;
    self.depth = [_rng fBetween:10.f and:16.f];
    _parapetH = [_rng fBetween:0.55f and:0.9f];
    _steeple = YES;
    _fireEscape = NO;
    _water = NO;
    _billboard = NO;
    _penthouse = NO;
    _antenna = NO;
    _acCount = 0;
}

- (void)configureCivic {
    LCTexture *front = [_catalog textureWithRole:LCTextureRoleCivic random:_rng]
        ?: [_catalog textureWithRole:LCTextureRoleOffice random:_rng]
        ?: [_catalog textureWithRole:LCTextureRoleUpper random:_rng];
    _shaftTex = front;
    _copies = 1;
    float bandH = [_rng fBetween:10.f and:18.f];
    float width = front ? lc_clampf(bandH * front.aspect, 7.f, 18.f) : 11.f;
    if (front) {
        bandH = width / front.aspect;
        if (bandH > 26.f) {
            bandH = 22.f;
            width = bandH * front.aspect;
        }
    }
    self.width = width;
    _bandH = bandH;
    self.depth = [_rng fBetween:9.f and:15.f];
    _parapetH = [_rng fBetween:0.65f and:1.05f];
    _water = [_rng chance:0.4f];
    _penthouse = [_rng chance:0.28f];
    _antenna = [_rng chance:0.45f];
    _billboard = [_rng chance:0.16f];
    _acCount = [_rng iBetween:1 and:3];
    _vents = [_rng iBetween:0 and:2];
    if (_fireEscape) {
        _fireEscape = [_rng chance:0.55f];
    }
}

- (void)finishProps {
    if (_bandH < 0.5f) _bandH = 3.2f;
    if (_shaftTex && [_shaftTex hasFeatureKind:LCFeatureGarage]) {
        _canopy = NO;
    }
    if (self.width < 5.6f || self.depth < 5.6f) _water = NO;
    if (self.width < 6.2f) _billboard = NO;
    if (self.width < 7.f || self.depth < 7.f) _penthouse = NO;
    if (_steeple) {
        _penthouse = NO;
        _bulkhead = NO;
        _water = NO;
    } else if (_penthouse) {
        _bulkhead = NO;
    } else if (self.width > 6.2f && self.depth > 6.2f && [_rng chance:0.7f]) {
        _bulkhead = YES;
    }
    if (_industrialSide && [_rng chance:0.82f]) {
        _sideTex = [_catalog textureWithRole:LCTextureRoleIndustrialSide random:_rng];
    }
    if (!_sideTex) {
        _sideTex = [_catalog textureWithRole:LCTextureRoleWall random:_rng];
    }

    // Step the shop (or the lowest floor) out into the sidewalk so the mass
    // is not one slab. Balconies are hung later, on the photo's own balcony bays.
    BOOL church = [self.kindName isEqualToString:@"church"];
    BOOL pub = [self.kindName isEqualToString:@"pub"];
    BOOL warehouse = [self.kindName isEqualToString:@"warehouse"];
    if (church) {
        _podiumOut = [_rng fBetween:0.35f and:0.6f];
        _podiumSide = 0.08f;
    } else if (pub) {
        _podiumOut = [_rng fBetween:0.75f and:1.2f];
        _podiumSide = 0.1f;
    } else if (warehouse) {
        _podiumOut = [_rng fBetween:0.45f and:0.85f];
        _podiumSide = 0.08f;
    } else if (_podiumTex != nil) {
        _podiumOut = [_rng fBetween:0.95f and:1.5f];
        _podiumSide = [_rng fBetween:0.14f and:0.28f];
    } else {
        _podiumOut = [_rng fBetween:0.65f and:1.2f];
        _podiumSide = [_rng fBetween:0.08f and:0.18f];
    }
}

#pragma mark - Shell

- (void)recordFrontX0:(float)x0 x1:(float)x1 y0:(float)y0 y1:(float)y1 v0:(float)v0 v1:(float)v1 z:(float)z source:(int)source {
    if (_frontCount >= 16 || x1 <= x0 + 0.05f || y1 <= y0 + 0.05f || v1 <= v0) {
        return;
    }
    int i = _frontCount++;
    _frontX0[i] = x0;
    _frontX1[i] = x1;
    _frontY0[i] = y0;
    _frontY1[i] = y1;
    _frontV0[i] = v0;
    _frontV1[i] = v1;
    _frontZ[i] = z;
    _frontSource[i] = source;
}

static void LCPhotoPanel(LCMeshBuilder *mesh, LCPanel p, float z, NSInteger mat, LCPanel uv) {
    if (!LCPanelValid(p)) return;
    [mesh addQuadA:lc_v(p.l,p.b,z) b:lc_v(p.r,p.b,z) c:lc_v(p.r,p.t,z) d:lc_v(p.l,p.t,z)
               uvA:CGPointMake(uv.l,1-uv.b) uvB:CGPointMake(uv.r,1-uv.b)
               uvC:CGPointMake(uv.r,1-uv.t) uvD:CGPointMake(uv.l,1-uv.t)
          material:mat expected:lc_v(0,0,1)];
}

- (BOOL)replaces:(int)kind {
    return (_spec.doors && kind == LCFeatureDoor) ||
           (_spec.marquees && kind == LCFeatureMarquee) ||
           (_spec.hasGarage && kind == LCFeatureGarage);
}

/// Erase the original printed features before placing their replacements.
/// Keep original UVs everywhere else, including areas around the open bay.
- (void)addFrontPanel:(LCMeshBuilder *)mesh minX:(float)x0 maxX:(float)x1
                 minY:(float)y0 maxY:(float)y1 z:(float)z material:(NSInteger)mat
                   v0:(float)v0 v1:(float)v1 {
    LCPanel wall = {x0,x1,y0,y1};
    if (!LCPanelValid(wall) || mat < 0) return;
    if (!_spec) {
        LCPhotoPanel(mesh,wall,z,mat,(LCPanel){0,1,v0,v1});
        return;
    }
    typedef struct { LCPanel rect; BOOL patch; } Piece;
    Piece first = {wall,NO};
    NSMutableData *pieces = [NSMutableData dataWithBytes:&first length:sizeof(first)];
    LCTexture *photo = y0 == 0 && _podiumTex ? _podiumTex : _shaftTex;
    float w = x1-x0, h = (y1-y0)/(v1-v0);
    // Cut the garage last so it also removes any overlapping repair.
    for (int i=0; i<=photo.featureCount; ++i) {
        BOOL garage = i == photo.featureCount;
        LCPanel hole = _garage;
        if (!garage) {
            LCFeatureMark m = [photo featureAtIndex:i];
            if (![self replaces:m.kind]) continue;
            hole = (LCPanel){x0+w*m.u0,x0+w*m.u1,y0+h*(m.v0-v0),y0+h*(m.v1-v0)};
        }
        if (!LCPanelValid(LCOverlap(wall,hole))) continue;
        NSMutableData *next = [NSMutableData data];
        const Piece *source = pieces.bytes;
        for (NSUInteger j=0; j<pieces.length/sizeof(Piece); ++j) {
            Piece p = source[j];
            LCRemnants parts = LCCutPanel(p.rect,hole);
            Piece split[] = {{parts.left,p.patch},{parts.right,p.patch},{parts.foot,p.patch},
                             {parts.head,p.patch},{LCOverlap(p.rect,hole),YES}};
            for (int k=0; k<(garage ? 4 : 5); ++k) {
                if (LCPanelValid(split[k].rect)) [next appendBytes:&split[k] length:sizeof(Piece)];
            }
        }
        pieces = next;
    }
    NSInteger patch = -1;
    const Piece *source = pieces.bytes;
    for (NSUInteger i=0; i<pieces.length/sizeof(Piece); ++i) {
        LCPanel p = source[i].rect;
        LCPanel uv = {(p.l-x0)/w,(p.r-x0)/w,v0+(p.b-y0)/h,v0+(p.t-y0)/h};
        if (source[i].patch) {
            if (patch < 0) patch = [mesh addMaterial:_sideTex.material ?: _palette.concrete];
            uv = (LCPanel){0,(p.r-p.l)/4,0,(p.t-p.b)/4};
        }
        LCPhotoPanel(mesh,p,z,source[i].patch ? patch : mat,uv);
    }
}

- (void)addCheeks:(LCMeshBuilder *)mesh
               y0:(float)y0
               y1:(float)y1
             outZ:(float)outZ
             side:(float)side
              mat:(NSInteger)mat {
    if (y1 <= y0 + 0.05f || outZ < 0.08f) {
        return;
    }
    float half = self.width * 0.5f;
    float cheek = fmaxf(side, 0.1f);
    // Sit just outside the side wall and a centimetre proud of the shop face.
    [mesh addBoxMin:lc_v(half - 0.02f, y0, -0.03f)
                max:lc_v(half + cheek, y1, outZ + 0.015f)
           material:mat];
    [mesh addBoxMin:lc_v(-half - cheek, y0, -0.03f)
                max:lc_v(-half + 0.02f, y1, outZ + 0.015f)
           material:mat];
}

- (void)addStreetCap:(LCMeshBuilder *)mesh
                   y:(float)y0
              height:(float)h
                outZ:(float)outZ
                side:(float)side
                 mat:(NSInteger)mat {
    float half = self.width * 0.5f + fmaxf(side, 0.1f) + 0.04f;
    float y1 = y0 + h;
    [mesh addBoxMin:lc_v(-half, y0, -0.05f) max:lc_v(half, y1, outZ) material:mat];
    float ret = fminf(0.7f, self.depth * 0.2f);
    [mesh addBoxMin:lc_v(half - 0.1f, y0, -ret) max:lc_v(half + 0.05f, y1, 0.02f) material:mat];
    [mesh addBoxMin:lc_v(-half - 0.05f, y0, -ret) max:lc_v(-half + 0.1f, y1, 0.02f) material:mat];
}

/// A closed rectangular wall. Front and back own the corners. The sides
/// stop on their inner faces, so the outside corner is one arris.
- (void)addRoofRing:(LCMeshBuilder *)mesh
                y0:(float)y0
                y1:(float)y1
            outerX:(float)outerX
           outerZF:(float)zFront
           outerZB:(float)zBack
         thickness:(float)t
               mat:(NSInteger)mat {
    if (y1 <= y0 + 0.01f || t < 0.04f || outerX < t + 0.2f) {
        return;
    }
    [mesh addBoxMin:lc_v(-outerX, y0, zFront - t) max:lc_v(outerX, y1, zFront) material:mat];
    [mesh addBoxMin:lc_v(-outerX, y0, zBack) max:lc_v(outerX, y1, zBack + t) material:mat];
    float z0 = zBack + t;
    float z1 = zFront - t;
    if (z1 <= z0 + 0.05f) {
        return;
    }
    [mesh addBoxMin:lc_v(-outerX, y0, z0) max:lc_v(-outerX + t, y1, z1) material:mat];
    [mesh addBoxMin:lc_v(outerX - t, y0, z0) max:lc_v(outerX, y1, z1) material:mat];
}

- (void)addFrontCourse:(LCMeshBuilder *)mesh
                      y:(float)y0
                 height:(float)h
               frontOut:(float)frontOut
                  sides:(BOOL)sides
                    mat:(NSInteger)mat {
    float half = self.width * 0.5f;
    float y1 = y0 + h;
    [mesh addBoxMin:lc_v(-half - 0.03f, y0, -0.03f)
                max:lc_v(half + 0.03f, y1, frontOut)
           material:mat];
    if (!sides) {
        return;
    }
    float sideOut = fmaxf(0.05f, frontOut * 0.5f);
    [mesh addBoxMin:lc_v(half - 0.02f, y0, -self.depth)
                max:lc_v(half + sideOut, y1, 0.02f)
           material:mat];
    [mesh addBoxMin:lc_v(-half - sideOut, y0, -self.depth)
                max:lc_v(-half + 0.02f, y1, 0.02f)
           material:mat];
}

- (SCNNode *)addBoxWidth:(CGFloat)w
                  height:(CGFloat)h
                  length:(CGFloat)l
                  center:(SCNVector3)center
                material:(SCNMaterial *)material
                      to:(SCNNode *)parent {
    SCNBox *box = [SCNBox boxWithWidth:w height:h length:l chamferRadius:0];
    LCPaint(box, material, 6);
    SCNNode *node = [SCNNode nodeWithGeometry:box];
    node.position = center;
    [parent addChildNode:node];
    return node;
}

- (void)addFireEscape:(LCMeshBuilder *)mesh mat:(NSInteger)mat yTop:(float)yTop {
    float half = self.width * 0.5f;
    float x0 = half - 0.02f;
    float x1 = half + 1.02f;
    float z1 = -0.25f;
    float z0 = fmaxf(-self.depth + 0.5f, -3.15f);
    if (z0 > z1 - 1.0f) {
        z0 = z1 - 1.0f;
    }
    float y = _groundH > 1.5f ? _groundH + 0.2f : 3.05f;
    float limit = yTop - 0.5f;
    while (y < limit) {
        [mesh addBoxMin:lc_v(x0, y, z0) max:lc_v(x1, y + 0.08f, z1) material:mat];
        float postTop = y + 1.02f;
        float xs[2] = {x0 + 0.05f, x1 - 0.08f};
        float zs[2] = {z0 + 0.05f, z1 - 0.08f};
        for (int i = 0; i < 2; i++) {
            for (int j = 0; j < 2; j++) {
                [mesh addBoxMin:lc_v(xs[i], y + 0.08f, zs[j])
                            max:lc_v(xs[i] + 0.06f, postTop, zs[j] + 0.06f)
                       material:mat];
            }
        }
        float rails[2] = {y + 0.5f, y + 0.96f};
        for (int r = 0; r < 2; r++) {
            float ry = rails[r];
            [mesh addBoxMin:lc_v(x1 - 0.06f, ry, z0) max:lc_v(x1, ry + 0.045f, z1) material:mat];
            [mesh addBoxMin:lc_v(x0, ry, z1 - 0.055f) max:lc_v(x1, ry + 0.045f, z1) material:mat];
            [mesh addBoxMin:lc_v(x0, ry, z0) max:lc_v(x1, ry + 0.045f, z0 + 0.055f) material:mat];
        }
        y += 3.15f;
    }
    float ly1 = fminf(limit, y);
    float lx = x1 - 0.02f;
    [mesh addBoxMin:lc_v(lx, 0.04f, -0.62f) max:lc_v(lx + 0.05f, ly1, -0.56f) material:mat];
    [mesh addBoxMin:lc_v(lx, 0.04f, -0.16f) max:lc_v(lx + 0.05f, ly1, -0.10f) material:mat];
    for (float ry = 0.36f; ry < ly1; ry += 0.34f) {
        [mesh addBoxMin:lc_v(lx, ry, -0.62f) max:lc_v(lx + 0.05f, ry + 0.04f, -0.10f) material:mat];
    }
}

- (void)assemble {
    float half = self.width * 0.5f;
    SCNMaterial *shaftMat = _shaftTex ? _shaftTex.material : _palette.fallback;
    SCNMaterial *sideMat = _sideTex ? _sideTex.material : _palette.fallback;
    SCNMaterial *backMat = [sideMat copy];
    backMat.multiply.contents = [LCColor colorWithRed:0.58 green:0.59 blue:0.62 alpha:1];
    LCColor *sample = _shaftTex.averageColor ?: _podiumTex.averageColor;
    SCNMaterial *masonry = [_palette masonryTinted:sample];

    LCMeshBuilder *mesh = [[LCMeshBuilder alloc] init];
    NSInteger mSide = [mesh addMaterial:sideMat];
    NSInteger mBack = [mesh addMaterial:backMat];
    NSInteger mPodium = _podiumTex ? [mesh addMaterial:_podiumTex.material] : -1;
    NSInteger mShaft = [mesh addMaterial:shaftMat];
    NSInteger mMason = [mesh addMaterial:masonry];
    NSInteger mTar = [mesh addMaterial:_palette.tar];
    NSInteger mMetal = _fireEscape ? [mesh addMaterial:_palette.fireEscape] : -1;

    float y = 0;
    float outZ = _podiumOut;
    float side = _podiumSide;
    int nextCopy = 0;
    BOOL hasPodium = _podiumTex && _groundH > 0.5f && _bays > 0 && mPodium >= 0;
    BOOL keepWhole = [self.kindName isEqualToString:@"pub"]
        || [self.kindName isEqualToString:@"warehouse"]
        || [self.kindName isEqualToString:@"church"];
    // A marked plate stays one surface. Slicing it would cut a window in half.
    BOOL marked = _shaftTex && _shaftTex.featureCount > 0;
    if (hasPodium) {
        float bayW = self.width / (float)_bays;
        int rows = _podiumTex.rows > 1 ? _podiumTex.rows : 1;
        int row = rows > 1 ? [_rng iBetween:0 and:rows - 1] : 0;
        for (int i = 0; i < _bays; i++) {
            float x0 = -half + bayW * (float)i;
            float x1 = x0 + bayW;
            int r = (row + i) % rows;
            float slice = 1.f / (float)rows;
            float v1 = 1.f - (float)r * slice;
            float v0 = v1 - slice;
            [self addFrontPanel:mesh minX:x0 maxX:x1 minY:0 maxY:_groundH z:outZ
                       material:mPodium v0:v0 v1:v1];
            [self recordFrontX0:x0 x1:x1 y0:0 y1:_groundH v0:v0 v1:v1 z:outZ source:1];
            if (i + 1 < _bays) {
                [mesh addBoxMin:lc_v(x1 - 0.1f, 0, outZ - 0.04f)
                            max:lc_v(x1 + 0.1f, _groundH, outZ + 0.08f)
                       material:mMason];
            }
        }
        [self addCheeks:mesh y0:0 y1:_groundH outZ:outZ side:side mat:mMason];
        float capH = _spec ? 0 : 0.36f;
        [self addStreetCap:mesh y:_groundH - (_spec ? 0.16f : 0) height:_spec ? 0.16f : capH outZ:outZ + 0.28f side:side mat:mMason];
        y = _groundH + capH;
    } else if (outZ > 0.2f && _copies == 1 && _bandH > 6.0f && !keepWhole && !marked) {
        // One tall plate with no marks: push the lowest floor forward.
        float firstH = lc_clampf(_bandH * 0.32f, 3.2f, 4.8f);
        float v = firstH / _bandH;
        [self addFrontPanel:mesh minX:-half maxX:half minY:0 maxY:firstH z:outZ
                   material:mShaft v0:0 v1:v];
        [self recordFrontX0:-half x1:half y0:0 y1:firstH v0:0 v1:v z:outZ source:0];
        [self addCheeks:mesh y0:0 y1:firstH outZ:outZ side:side mat:mMason];
        float capH = _spec ? 0 : 0.3f;
        [self addStreetCap:mesh y:firstH - (_spec ? 0.16f : 0) height:_spec ? 0.16f : capH outZ:outZ + 0.22f side:side mat:mMason];
        float topY = firstH + capH;
        float topH = _bandH - firstH;
        [self addFrontPanel:mesh minX:-half maxX:half minY:topY maxY:topY + topH z:0
                   material:mShaft v0:v v1:1];
        [self recordFrontX0:-half x1:half y0:topY y1:topY + topH v0:v v1:1 z:0 source:0];
        y = topY + topH;
        nextCopy = 1;
    } else if (outZ > 0.2f) {
        // Marked plate, pub, church, or the first strip. The whole band steps out.
        float y1 = _bandH;
        [self addFrontPanel:mesh minX:-half maxX:half minY:0 maxY:y1 z:outZ
                   material:mShaft v0:0 v1:1];
        [self recordFrontX0:-half x1:half y0:0 y1:y1 v0:0 v1:1 z:outZ source:0];
        [self addCheeks:mesh y0:0 y1:y1 outZ:outZ side:side mat:mMason];
        if (_copies > 1) {
            float capH = _spec ? 0 : 0.26f;
            [self addStreetCap:mesh y:y1 - (_spec ? 0.16f : 0) height:_spec ? 0.16f : capH outZ:outZ + 0.2f side:side mat:mMason];
            y = y1 + capH;
        } else {
            y = y1;
        }
        nextCopy = 1;
    }

    for (int c = nextCopy; c < _copies; c++) {
        float y1 = y + _bandH;
        [mesh addFace:LCFaceFront minX:-half maxX:half minY:y maxY:y1 minZ:0 maxZ:0
               tilesU:1 tilesV:1 material:mShaft invertU:NO mirrorOdd:NO];
        [self recordFrontX0:-half x1:half y0:y y1:y1 v0:0 v1:1 z:0 source:0];
        y = y1;
        if (c + 1 < _copies) {
            [self addFrontCourse:mesh y:y height:0.16f frontOut:0.2f sides:YES mat:mMason];
            if (!_spec) y += 0.16f;
        }
    }
    float yTop = y;
    self.height = yTop;
    _top = yTop;
    _crown = yTop + _parapetH;

    float tileW = _sideTex.tileMeters > 0.5f ? _sideTex.tileMeters : 4.f;
    float aspect = _sideTex ? _sideTex.aspect : 1.f;
    float tileH = tileW / fmaxf(aspect, 0.2f);
    int upTiles = [self clampTiles:yTop tile:tileH hi:14];
    int depthTiles = [self clampTiles:self.depth tile:tileW hi:12];
    int widthTiles = [self clampTiles:self.width tile:tileW hi:12];
    BOOL phase = [_rng chance:0.5f];
    [mesh addFace:LCFaceRight minX:half maxX:half minY:0 maxY:yTop minZ:-self.depth maxZ:0
           tilesU:depthTiles tilesV:upTiles material:mSide invertU:phase mirrorOdd:YES];
    [mesh addFace:LCFaceLeft minX:-half maxX:-half minY:0 maxY:yTop minZ:-self.depth maxZ:0
           tilesU:depthTiles tilesV:upTiles material:mSide invertU:phase mirrorOdd:YES];
    [mesh addFace:LCFaceBack minX:-half maxX:half minY:0 maxY:yTop minZ:-self.depth maxZ:-self.depth
           tilesU:widthTiles tilesV:upTiles material:mBack invertU:phase mirrorOdd:YES];

    if (upTiles > 1) {
        float step = yTop / (float)upTiles;
        for (int i = 1; i < upTiles; i++) {
            float cy = step * (float)i;
            if (cy > yTop - 0.28f) continue;
            float y0 = cy - 0.04f;
            float y1 = cy + 0.04f;
            [mesh addBoxMin:lc_v(half - 0.02f, y0, -self.depth) max:lc_v(half + 0.05f, y1, -0.02f) material:mMason];
            [mesh addBoxMin:lc_v(-half - 0.05f, y0, -self.depth) max:lc_v(-half + 0.02f, y1, -0.02f) material:mMason];
            [mesh addBoxMin:lc_v(-half, y0, -self.depth - 0.04f) max:lc_v(half, y1, -self.depth + 0.02f) material:mMason];
        }
    }

    // One outline for the cornice, the parapet and the coping. Each side
    // stops on the inner face of the front and back, so the corner is solid.
    float o = 0.05f;
    float t = 0.34f;
    float zFront = 0.06f + (yTop == (_copies ? _bandH : _groundH) ? outZ : 0);
    float zBack = -self.depth - o;
    float outerX = half + o;
    float drip = 0.08f;
    float lip = 0.06f;
    float cap = 0.13f;
    float ph = _parapetH;
    [self addRoofRing:mesh y0:yTop - 0.20f y1:yTop
               outerX:outerX + drip
              outerZF:zFront + drip
              outerZB:zBack - drip
            thickness:t + drip
                  mat:mMason];
    [self addRoofRing:mesh y0:yTop - 0.012f y1:yTop + ph
               outerX:outerX
              outerZF:zFront
              outerZB:zBack
            thickness:t
                  mat:mMason];
    // The wall photo wraps the parapet, including both street corners.
    float skin = 0.012f;
    float sx0 = -outerX - skin, sx1 = outerX + skin;
    float szf = zFront + skin, szb = zBack - skin;
    int parapetAcross = [self clampTiles:sx1 - sx0 tile:tileW hi:16];
    int parapetAlong = [self clampTiles:szf - szb tile:tileW hi:16];
    int parapetUp = [self clampTiles:ph tile:tileH hi:3];
    if (parapetUp < 1) parapetUp = 1;
    [mesh addFace:LCFaceFront minX:sx0 maxX:sx1 minY:yTop maxY:yTop + ph minZ:szf maxZ:szf
           tilesU:parapetAcross tilesV:parapetUp material:mSide invertU:NO mirrorOdd:NO];
    [mesh addFace:LCFaceBack minX:sx0 maxX:sx1 minY:yTop maxY:yTop + ph minZ:szb maxZ:szb
           tilesU:parapetAcross tilesV:parapetUp material:mSide invertU:NO mirrorOdd:NO];
    [mesh addFace:LCFaceRight minX:sx1 maxX:sx1 minY:yTop maxY:yTop + ph minZ:szb maxZ:szf
           tilesU:parapetAlong tilesV:parapetUp material:mSide invertU:NO mirrorOdd:NO];
    [mesh addFace:LCFaceLeft minX:sx0 maxX:sx0 minY:yTop maxY:yTop + ph minZ:szb maxZ:szf
           tilesU:parapetAlong tilesV:parapetUp material:mSide invertU:NO mirrorOdd:NO];
    [self addRoofRing:mesh y0:yTop + ph - 0.012f y1:yTop + ph + cap
               outerX:outerX + lip
              outerZF:zFront + lip
              outerZB:zBack - lip
            thickness:t + lip * 2.f
                  mat:mMason];

    float yRoof = yTop + 0.02f;
    float ix = outerX - t + 0.012f;
    float zStreet = zFront - t + 0.012f;
    float zRear = zBack + t - 0.012f;
    if (ix > 0.4f && zStreet > zRear + 0.4f) {
        SCNVector3 a = lc_v(-ix, yRoof, zStreet);
        SCNVector3 b = lc_v(ix, yRoof, zStreet);
        SCNVector3 c = lc_v(ix, yRoof, zRear);
        SCNVector3 d = lc_v(-ix, yRoof, zRear);
        [mesh addQuadA:a b:b c:c d:d
                  uvA:LCRoofUV(a) uvB:LCRoofUV(b) uvC:LCRoofUV(c) uvD:LCRoofUV(d)
             material:mTar expected:lc_v(0, 1, 0)];
    }
    _crown = yTop + ph + cap;

    if (_fireEscape && mMetal >= 0 && yTop > 6.f) {
        [self addFireEscape:mesh mat:mMetal yTop:yTop];
    }

    self.node = [SCNNode node];
    self.node.name = self.kindName;
    SCNNode *shell = [SCNNode nodeWithGeometry:[mesh geometry]];
    shell.name = @"shell";
    [self.node addChildNode:shell];

    [self addPropsWithMasonry:masonry];

    NSMutableArray<NSString *> *names = [NSMutableArray array];
    if (_podiumTex) [names addObject:_podiumTex.name];
    if (_shaftTex) [names addObject:_shaftTex.name];
    self.blurb = [NSString stringWithFormat:@"%@ %.0fm", self.kindName, self.height];
    int marks = (_shaftTex ? _shaftTex.featureCount : 0) + (_podiumTex ? _podiumTex.featureCount : 0);
    self.debugLine = [NSString stringWithFormat:@"%@  w %.1f  d %.1f  h %.1f  feat %d  %@",
                      self.kindName, self.width, self.depth, self.height,
                      marks,
                      [names componentsJoinedByString:@" + "]];
    self.crown = _crown;
}

#pragma mark - Roof props

- (void)raiseCrown:(float)y {
    if (y > _crown) {
        _crown = y;
    }
}

/// The photo's balcony bay, pushed out. Street face keeps that UV window
/// (slab lip through the rail). Sides and the soffit reuse a thin strip of it.
- (void)addBalconyExtrusion:(LCMeshBuilder *)mesh
                         mat:(NSInteger)mat
                        minX:(float)x0
                        maxX:(float)x1
                        minY:(float)y0
                        maxY:(float)y1
                        minZ:(float)z0
                        maxZ:(float)z1
                          u0:(float)u0
                          u1:(float)u1
                          v0:(float)v0
                          v1:(float)v1 {
    if (x1 <= x0 + 0.05f || y1 <= y0 + 0.05f || z1 <= z0 + 0.05f) {
        return;
    }
    if (u1 <= u0 + 0.002f || v1 <= v0 + 0.002f) {
        return;
    }
    float edge = fminf(0.018f, (u1 - u0) * 0.28f);
    float band = fminf(0.012f, (v1 - v0) * 0.22f);
    float uL = fminf(u1, u0 + edge);
    float uR = fmaxf(u0, u1 - edge);
    float vT = fmaxf(v0, v1 - band);
    float vB = fminf(v1, v0 + band);
    // Same LCImage flip as the facade panel. Manifest v stays bottom-up.
    float s0 = 1.f - v0;
    float s1 = 1.f - v1;
    float sT = 1.f - vT;
    float sB = 1.f - vB;

    [mesh addQuadA:lc_v(x0, y0, z1)
                 b:lc_v(x1, y0, z1)
                 c:lc_v(x1, y1, z1)
                 d:lc_v(x0, y1, z1)
              uvA:CGPointMake(u0, s0)
              uvB:CGPointMake(u1, s0)
              uvC:CGPointMake(u1, s1)
              uvD:CGPointMake(u0, s1)
         material:mat expected:lc_v(0, 0, 1)];
    [mesh addQuadA:lc_v(x1, y0, z1)
                 b:lc_v(x1, y1, z1)
                 c:lc_v(x1, y1, z0)
                 d:lc_v(x1, y0, z0)
              uvA:CGPointMake(u1, s0)
              uvB:CGPointMake(u1, s1)
              uvC:CGPointMake(uR, s1)
              uvD:CGPointMake(uR, s0)
         material:mat expected:lc_v(1, 0, 0)];
    [mesh addQuadA:lc_v(x0, y0, z1)
                 b:lc_v(x0, y1, z1)
                 c:lc_v(x0, y1, z0)
                 d:lc_v(x0, y0, z0)
              uvA:CGPointMake(u0, s0)
              uvB:CGPointMake(u0, s1)
              uvC:CGPointMake(uL, s1)
              uvD:CGPointMake(uL, s0)
         material:mat expected:lc_v(-1, 0, 0)];
    [mesh addQuadA:lc_v(x0, y1, z1)
                 b:lc_v(x1, y1, z1)
                 c:lc_v(x1, y1, z0)
                 d:lc_v(x0, y1, z0)
              uvA:CGPointMake(u0, s1)
              uvB:CGPointMake(u1, s1)
              uvC:CGPointMake(u1, sT)
              uvD:CGPointMake(u0, sT)
         material:mat expected:lc_v(0, 1, 0)];
    [mesh addQuadA:lc_v(x0, y0, z1)
                 b:lc_v(x0, y0, z0)
                 c:lc_v(x1, y0, z0)
                 d:lc_v(x1, y0, z1)
              uvA:CGPointMake(u0, s0)
              uvB:CGPointMake(u0, sB)
              uvC:CGPointMake(u1, sB)
              uvD:CGPointMake(u1, s0)
         material:mat expected:lc_v(0, -1, 0)];
}

/// FNV-1a of the shop file name. The two seed bytes keep the shipped
/// names spread across three canopy sizes. NSString.hash is not stable.
static uint32_t LCMarqueeHash(NSString *name) {
    uint32_t hash = 2166136261u;
    const unsigned char seed[] = {'0', '4'};
    for (int i = 0; i < 2; i++) {
        hash ^= seed[i];
        hash *= 16777619u;
    }
    const char *text = name.UTF8String;
    if (text) {
        for (const unsigned char *p = (const unsigned char *)text; *p; p++) {
            hash ^= *p;
            hash *= 16777619u;
        }
    }
    hash ^= hash >> 16;
    hash *= 0x7feb352du;
    hash ^= hash >> 15;
    hash *= 0x846ca68bu;
    hash ^= hash >> 16;
    return hash;
}

/// 0 is a deep hood, 1 a mid canopy, 2 a shallow letter board.
/// A second bay of the same front steps to the next size.
static int LCMarqueeClass(NSString *name, int panel) {
    int base = (int)(LCMarqueeHash(name) % 3u);
    if (panel < 0) panel = 0;
    return (base + panel) % 3;
}

/// The painted sign stays on the fascia. The canopy above it is a metal roof,
/// not a smear of that sign stretched over the projection. Depth, rise, and
/// side overhang come from the shop name so neighbors do not match.
- (void)addMarquee:(LCMeshBuilder *)mesh
         fasciaMat:(NSInteger)fascia
           roofMat:(NSInteger)roof
          cheekMat:(NSInteger)cheek
              minX:(float)x0
              maxX:(float)x1
              minY:(float)y0
              maxY:(float)y1
             wallZ:(float)zWall
             depth:(float)depth
              rise:(float)rise
              hang:(float)hang
               lip:(float)lip
              nose:(float)nose
              rods:(BOOL)rods
                u0:(float)u0
                u1:(float)u1
                v0:(float)v0
                v1:(float)v1 {
    if (x1 <= x0 + 0.4f || y1 <= y0 + 0.08f || depth < 0.25f) {
        return;
    }
    LCHood hood = LCMarqueeRoof(y1,depth,rise,nose,self.crown);
    float zLip = zWall + hood.depth;
    float s0 = 1.f - v0;
    float s1 = 1.f - v1;
    [mesh addQuadA:lc_v(x0, y0, zLip)
                 b:lc_v(x1, y0, zLip)
                 c:lc_v(x1, y1, zLip)
                 d:lc_v(x0, y1, zLip)
              uvA:CGPointMake(u0, s0)
              uvB:CGPointMake(u1, s0)
              uvC:CGPointMake(u1, s1)
              uvD:CGPointMake(u0, s1)
         material:fascia expected:lc_v(0, 0, 1)];

    float yBack = hood.back;
    float yFront = hood.front;
    float zBack = zWall - 0.04f;
    float zFront = zLip + lip;
    float rx0 = x0 - hang;
    float rx1 = x1 + hang;
    if (rx1 < rx0 + 0.3f) {
        rx0 = x0;
        rx1 = x1;
    }
    float tilesU = fmaxf(1.f, (rx1 - rx0) / 1.6f);
    float tilesV = fmaxf(1.f, (zFront - zBack) / 1.6f);
    [mesh addQuadA:lc_v(rx0, yBack, zBack)
                 b:lc_v(rx1, yBack, zBack)
                 c:lc_v(rx1, yFront, zFront)
                 d:lc_v(rx0, yFront, zFront)
              uvA:CGPointMake(0, 0)
              uvB:CGPointMake(tilesU, 0)
              uvC:CGPointMake(tilesU, tilesV)
              uvD:CGPointMake(0, tilesV)
         material:roof expected:lc_v(0, 1, 0)];
    // Metal nose above the lettering, so the slope has an edge from the street.
    [mesh addQuadA:lc_v(rx0, y1, zFront)
                 b:lc_v(rx1, y1, zFront)
                 c:lc_v(rx1, yFront, zFront)
                 d:lc_v(rx0, yFront, zFront)
              uvA:CGPointMake(0, 0.92f)
              uvB:CGPointMake(tilesU, 0.92f)
              uvC:CGPointMake(tilesU, 1.f)
              uvD:CGPointMake(0, 1.f)
         material:roof expected:lc_v(0, 0, 1)];
    [mesh addQuadA:lc_v(x0, y0, zLip)
                 b:lc_v(x0, y0, zWall)
                 c:lc_v(x1, y0, zWall)
                 d:lc_v(x1, y0, zLip)
              uvA:CGPointMake(0, 0)
              uvB:CGPointMake(0, 1)
              uvC:CGPointMake(tilesU, 1)
              uvD:CGPointMake(tilesU, 0)
         material:cheek expected:lc_v(0, -1, 0)];
    float slab = fminf(0.045f, fmaxf(0.012f, rise * 0.5f));
    [mesh addQuadA:lc_v(x0, y0, zWall)
                 b:lc_v(x0, y1, zWall)
                 c:lc_v(x0, y1, zLip)
                 d:lc_v(x0, y0, zLip)
              uvA:CGPointMake(0, 0)
              uvB:CGPointMake(0, 1)
              uvC:CGPointMake(1, 1)
              uvD:CGPointMake(1, 0)
         material:cheek expected:lc_v(-1, 0, 0)];
    [mesh addQuadA:lc_v(x1, y0, zLip)
                 b:lc_v(x1, y1, zLip)
                 c:lc_v(x1, y1, zWall)
                 d:lc_v(x1, y0, zWall)
              uvA:CGPointMake(0, 0)
              uvB:CGPointMake(0, 1)
              uvC:CGPointMake(1, 1)
              uvD:CGPointMake(1, 0)
         material:cheek expected:lc_v(1, 0, 0)];
    [mesh addQuadA:lc_v(rx0, yBack, zBack)
                 b:lc_v(rx0, yBack - slab, zBack)
                 c:lc_v(rx0, yFront - slab, zFront)
                 d:lc_v(rx0, yFront, zFront)
              uvA:CGPointMake(0, 1)
              uvB:CGPointMake(0, 0)
              uvC:CGPointMake(1, 0)
              uvD:CGPointMake(1, 1)
         material:roof expected:lc_v(-1, 0, 0)];
    [mesh addQuadA:lc_v(rx1, yFront, zFront)
                 b:lc_v(rx1, yFront - slab, zFront)
                 c:lc_v(rx1, yBack - slab, zBack)
                 d:lc_v(rx1, yBack, zBack)
              uvA:CGPointMake(0, 1)
              uvB:CGPointMake(0, 0)
              uvC:CGPointMake(1, 0)
              uvD:CGPointMake(1, 1)
         material:roof expected:lc_v(1, 0, 0)];
    // Close the side of the hood. A tall canopy would otherwise be an open frame.
    float sx0 = fminf(x0, rx0);
    float sx1 = fmaxf(x1, rx1);
    [mesh addQuadA:lc_v(sx0, yBack, zBack)
                 b:lc_v(sx0, yFront, zFront)
                 c:lc_v(sx0, y0, zFront)
                 d:lc_v(sx0, y0, zBack)
              uvA:CGPointMake(0, 1)
              uvB:CGPointMake(1, 1)
              uvC:CGPointMake(1, 0)
              uvD:CGPointMake(0, 0)
         material:cheek expected:lc_v(-1, 0, 0)];
    [mesh addQuadA:lc_v(sx1, yBack, zBack)
                 b:lc_v(sx1, yFront, zFront)
                 c:lc_v(sx1, y0, zFront)
                 d:lc_v(sx1, y0, zBack)
              uvA:CGPointMake(0, 1)
              uvB:CGPointMake(1, 1)
              uvC:CGPointMake(1, 0)
              uvD:CGPointMake(0, 0)
         material:cheek expected:lc_v(1, 0, 0)];
    if (rods && x1 - x0 > 2.0f) {
        float rod = 0.055f;
        float yRod = y0 - rod;
        for (int end = 0; end < 2; end++) {
            float x = end == 0 ? x0 + 0.28f : x1 - 0.28f - rod;
            [mesh addBoxMin:lc_v(x, yRod, zWall + 0.05f)
                        max:lc_v(x + rod, y0, zLip - 0.08f)
                   material:cheek];
        }
    }
}

/// Caller marquees and doors. Photo windows are left on the facade.
- (int)addSpecifiedFeatures:(LCMeshBuilder *)mesh
                     podium:(NSInteger)mPodium
                      shaft:(NSInteger)mShaft
                     canopy:(NSInteger)mCanopy
                       iron:(NSInteger)mIron {
    if (!_spec) {
        return 0;
    }
    int added = 0;
    NSInteger fascia = mPodium >= 0 ? mPodium : mShaft;
    if (_spec.marquees.count > 0 && fascia >= 0) {
        LCTexture *tex = _podiumTex ?: _shaftTex;
        float u0 = 0.02f, u1 = 0.98f, v0 = 0.86f, v1 = 0.98f;
        int marks = tex ? tex.featureCount : 0;
        for (int i = 0; i < marks; i++) {
            LCFeatureMark mark = [tex featureAtIndex:i];
            if (mark.kind == LCFeatureMarquee) {
                u0 = mark.u0;
                u1 = mark.u1;
                v0 = mark.v0;
                v1 = mark.v1;
                break;
            }
        }
        float wallZ = _podiumOut + 0.02f;
        float top = _groundH > 1.f ? _groundH - 0.06f : 3.2f;
        for (LCMarqueeSpec *mq in _spec.marquees) {
            float width = mq.width > 0.8f ? mq.width : 4.f;
            float x0 = mq.x - width * 0.5f;
            float x1 = mq.x + width * 0.5f;
            float y1 = top;
            float y0 = y1 - 0.62f;
            float depth = mq.depth > 0.3f ? mq.depth : 1.3f;
            float rise = mq.rise > 0.02f ? mq.rise : 0.35f;
            [self addMarquee:mesh fasciaMat:fascia roofMat:mCanopy cheekMat:mIron
                        minX:x0 maxX:x1 minY:y0 maxY:y1
                       wallZ:wallZ depth:depth
                        rise:rise hang:0.08f lip:0.10f nose:fminf(0.06f, rise * 0.12f)
                        rods:(depth > 1.8f && width > 2.2f)
                          u0:u0 u1:u1 v0:v0 v1:v1];
            added++;
        }
    }
    if (_spec.doors.count > 0) {
        LCTexture *tex = _podiumTex ?: _shaftTex;
        NSInteger mDoor = -1;
        LCPanel uv = {0,1,0,1};
        for (int i=0; i<tex.featureCount; ++i) {
            LCFeatureMark mark = [tex featureAtIndex:i];
            if (mark.kind != LCFeatureDoor) continue;
            uv = (LCPanel){mark.u0,mark.u1,mark.v0,mark.v1};
            mDoor = fascia;
            break;
        }
        if (mDoor < 0) mDoor = [mesh addMaterial:_palette.door];
        float wallZ = (_podiumOut > 0.05f ? _podiumOut : 0.f) + 0.02f;
        for (LCDoorSpec *door in _spec.doors) {
            float w = door.width > 0.5f ? door.width : 1.05f;
            float h = door.height > 1.2f ? door.height : 2.3f;
            float x0 = door.x - w * 0.5f;
            float x1 = door.x + w * 0.5f;
            if (LCPanelValid(LCOverlap(_garage,(LCPanel){x0,x1,0,h}))) continue;
            [self addBalconyExtrusion:mesh mat:mDoor
                                minX:x0 maxX:x1 minY:0.04f maxY:h
                                minZ:wallZ maxZ:wallZ + 0.16f
                                  u0:uv.l u1:uv.r v0:uv.b v1:uv.t];
            added++;
        }
    }
    return added;
}

/// A rolling shutter in front of a dark bay. setGarageOpen: lifts the curtain.
- (void)addGarageBay {
    if (!_spec.hasGarage) {
        return;
    }
    float width = _garage.r - _garage.l, height = _garage.t;
    float x = (_garage.l + _garage.r)/2;
    float zFace = _podiumOut;
    float depth = fminf(6, self.depth);
    [self addBoxWidth:width height:height length:0.1f
               center:lc_v(x,height/2,zFace-depth) material:_palette.door to:self.node];
    for (int side=-1; side<=1; side+=2) {
        [self addBoxWidth:0.1f height:height length:depth
                   center:lc_v(x+side*(width/2+0.05f),height/2,zFace-depth/2)
                 material:_palette.concrete to:self.node];
        [self addBoxWidth:width height:0.1f length:depth
                   center:lc_v(x,height/2+side*(height/2+0.05f),zFace-depth/2)
                 material:_palette.concrete to:self.node];
    }
    float jamb = 0.16f;
    [self addBoxWidth:jamb height:height length:0.28f
               center:lc_v(x - width * 0.5f, height * 0.5f, zFace + 0.05f)
             material:_palette.concrete to:self.node];
    [self addBoxWidth:jamb height:height length:0.28f
               center:lc_v(x + width * 0.5f, height * 0.5f, zFace + 0.05f)
             material:_palette.concrete to:self.node];
    [self addBoxWidth:width + jamb * 2.f height:0.2f length:0.36f
               center:lc_v(x, height + 0.06f, zFace + 0.08f)
             material:_palette.concrete to:self.node];
    LCTexture *sheet = [_catalog textureWithRole:LCTextureRoleShutter random:_rng];
    LCPanel uv = {0,1,0,1};
    for (int i=0; i<sheet.featureCount; ++i) {
        LCFeatureMark mark = [sheet featureAtIndex:i];
        if (mark.kind == LCFeatureGarage) {
            uv = (LCPanel){mark.u0,mark.u1,mark.v0,mark.v1};
            break;
        }
    }
    LCMeshBuilder *mesh = [LCMeshBuilder new];
    NSInteger slot = [mesh addMaterial:sheet.material ?: _palette.steel];
    int count = (int)ceilf(height / 0.12f);
    for (int i=0; i<count; i++) {
        float a = (float)i/count, b = (float)(i+1)/count;
        LCPanel slat = {-width/2,width/2,height*a,height*b};
        LCPanel strip = {uv.l,uv.r,uv.b+a*(uv.t-uv.b),uv.b+b*(uv.t-uv.b)};
        LCPhotoPanel(mesh,slat,0,slot,strip);
    }
    SCNNode *node = [SCNNode nodeWithGeometry:mesh.geometry];
    node.name = @"garage-shutter";
    node.position = lc_v(x,0,zFace-0.04f);
    [self.node addChildNode:node];
    _garageShutter = [[LCRollingShutter alloc] initWithNode:node height:height];
}

/// Push each marked window, door, marquee, or garage out of the photo.
/// The street face keeps that rectangle of the facade. Sides reuse a thin strip of it.
/// Balconies are left flat: they come back later as pieces set on the wall.
- (void)addFeatures {
    if (_frontCount < 1) {
        return;
    }
    LCMeshBuilder *mesh = [[LCMeshBuilder alloc] init];
    NSInteger mShaft = _shaftTex ? [mesh addMaterial:_shaftTex.material] : -1;
    NSInteger mPodium = _podiumTex ? [mesh addMaterial:_podiumTex.material] : -1;
    NSInteger mCanopy = [mesh addMaterial:_palette.canopy];
    NSInteger mIron = [mesh addMaterial:_palette.iron];
    float half = self.width * 0.5f;
    int added = 0;
    for (int p = 0; p < _frontCount; p++) {
        BOOL podium = _frontSource[p] == 1;
        LCTexture *tex = podium ? _podiumTex : _shaftTex;
        NSInteger mat = podium ? mPodium : mShaft;
        if (!tex || mat < 0 || tex.featureCount < 1) {
            continue;
        }
        float px0 = _frontX0[p];
        float px1 = _frontX1[p];
        float y0 = _frontY0[p];
        float y1 = _frontY1[p];
        float v0 = _frontV0[p];
        float v1 = _frontV1[p];
        float faceZ = _frontZ[p];
        float pw = px1 - px0;
        float dv = v1 - v0;
        float span = y1 - y0;
        if (pw < 0.2f || dv < 0.01f || span < 0.2f) {
            continue;
        }
        int n = tex.featureCount;
        for (int i = 0; i < n; i++) {
            LCFeatureMark mark = [tex featureAtIndex:i];
            float midV = (mark.v0 + mark.v1) * 0.5f;
            if (midV < v0 || midV >= v1) {
                continue;
            }
            float u0 = mark.u0;
            float u1 = mark.u1;
            float x0 = px0 + u0 * pw;
            float x1 = px0 + u1 * pw;
            // The fire escape owns the +X corner. Only a balcony bay yields to it.
            if (mark.kind == LCFeatureBalcony && _fireEscape) {
                float drop = -half + 0.72f * self.width;
                float cut = -half + 0.80f * self.width;
                if (x0 > drop) {
                    continue;
                }
                if (x1 > cut) {
                    x1 = cut;
                    u1 = (x1 - px0) / pw;
                }
            }
            // A balcony is not a pushed-out patch of the facade. Skip it.
            if (mark.kind == LCFeatureBalcony) {
                continue;
            }
            if ([self replaces:mark.kind]) continue;
            float minW = 0.22f;
            if (mark.kind == LCFeatureMarquee) minW = 0.8f;
            else if (mark.kind == LCFeatureGarage) minW = 0.45f;
            else if (mark.kind == LCFeatureDoor) minW = 0.25f;
            if (x1 - x0 < minW || u1 <= u0 + 0.002f) {
                continue;
            }
            float yLo = y0 + (mark.v0 - v0) / dv * span;
            float yHi = y0 + (mark.v1 - v0) / dv * span;
            if (LCPanelValid(LCOverlap(_garage,(LCPanel){x0,x1,yLo,yHi}))) continue;
            if (yHi - yLo < 0.12f) {
                continue;
            }
            float depth = mark.depth > 0.04f ? mark.depth : 0.14f;
            float z0 = faceZ + 0.02f;
            if (mark.kind == LCFeatureMarquee) {
                uint32_t hash = LCMarqueeHash(tex.name);
                int klass = LCMarqueeClass(tex.name, p);
                float j = (float)((hash >> 8) & 255u) / 255.f;
                float canopy = 1.2f;
                float rise = 0.22f;
                float hang = 0.06f;
                float lip = 0.08f;
                float nose = 0.04f;
                BOOL rods = NO;
                if (klass == 2) {
                    canopy = 0.38f + j * 0.12f;
                    rise = 0.03f + j * 0.02f;
                    hang = -0.02f;
                    lip = 0.02f;
                    nose = 0.015f;
                } else if (klass == 1) {
                    canopy = 1.25f + j * 0.25f;
                    rise = 0.55f + j * 0.18f;
                    hang = 0.06f + j * 0.04f;
                    lip = 0.10f;
                    nose = 0.05f;
                    rods = (x1 - x0) > 3.2f;
                } else {
                    canopy = 2.35f + j * 0.35f;
                    rise = 1.15f + j * 0.30f;
                    hang = 0.14f + j * 0.06f;
                    lip = 0.16f;
                    nose = 0.08f;
                    rods = (x1 - x0) > 2.0f;
                }
                [self addMarquee:mesh fasciaMat:mat roofMat:mCanopy cheekMat:mIron
                            minX:x0 maxX:x1 minY:yLo maxY:yHi
                           wallZ:z0 depth:canopy
                            rise:rise hang:hang lip:lip nose:nose rods:rods
                              u0:u0 u1:u1 v0:mark.v0 v1:mark.v1];
            } else {
                [self addBalconyExtrusion:mesh mat:mat
                                     minX:x0 maxX:x1 minY:yLo maxY:yHi
                                     minZ:z0 maxZ:z0 + depth
                                       u0:u0 u1:u1 v0:mark.v0 v1:mark.v1];
            }
            added++;
        }
    }
    added += [self addSpecifiedFeatures:mesh podium:mPodium shaft:mShaft canopy:mCanopy iron:mIron];
    if (added < 1) {
        return;
    }
    SCNNode *node = [SCNNode nodeWithGeometry:[mesh geometry]];
    node.name = @"features";
    [self.node addChildNode:node];
}

- (void)addPropsWithMasonry:(SCNMaterial *)masonry {
    float yTop = _top;
    float half = self.width * 0.5f;
    [self addFeatures];
    [self addGarageBay];
    if (_awning && _groundH > 2.f) {
        SCNMaterial *cloth = _palette.awnings[[_rng iBetween:0 and:(int)_palette.awnings.count - 1]];
        CGFloat aw = self.width * 0.74f;
        float lip = fmaxf(_podiumOut, 0.2f);
        SCNNode *awning = [self addBoxWidth:aw height:0.08f length:1.35f
                                     center:lc_v(0, _groundH - 0.12f, lip + 0.48f)
                                   material:cloth to:self.node];
        awning.eulerAngles = lc_v(-0.22f, 0, 0);
        SCNNode *flap = [self addBoxWidth:aw height:0.28f length:0.045f
                                   center:lc_v(0, -0.18f, 0.64f)
                                 material:cloth to:awning];
        (void)flap;
    }
    if (_canopy && self.height > 3.2f) {
        float cy = fminf(3.5f, self.height - 0.25f);
        float cw = self.width * 0.82f;
        float cd = 2.6f;
        float lip = _podiumOut;
        [self addBoxWidth:cw height:0.16f length:cd
                   center:lc_v(0, cy, lip + cd * 0.46f)
                 material:_palette.concrete to:self.node];
        float px = cw * 0.42f;
        [self addBoxWidth:0.18f height:cy length:0.18f
                   center:lc_v(-px, cy * 0.5f, lip + cd * 0.78f)
                 material:_palette.concrete to:self.node];
        [self addBoxWidth:0.18f height:cy length:0.18f
                   center:lc_v(px, cy * 0.5f, lip + cd * 0.78f)
                 material:_palette.concrete to:self.node];
    }

    float inset = 0.85f;
    if (_penthouse) {
        float pw = lc_clampf(self.width * 0.34f, 2.4f, 5.6f);
        float pd = lc_clampf(self.depth * 0.28f, 2.2f, 4.2f);
        float ph = 2.7f;
        if (pw < self.width - 1.6f && pd < self.depth - 1.6f) {
            float px = lc_clampf([_rng fBetween:-self.width * 0.08f and:self.width * 0.12f],
                                 -half + pw * 0.5f + inset, half - pw * 0.5f - inset);
            float pz = lc_clampf(-self.depth * [_rng fBetween:0.5f and:0.7f],
                                 -self.depth + pd * 0.5f + inset, -pd * 0.5f - inset);
            LCTexture *winTex = [_catalog textureWithRole:LCTextureRoleWall random:_rng];
            SCNMaterial *win = winTex ? winTex.material : masonry;
            SCNBox *box = [SCNBox boxWithWidth:pw height:ph length:pd chamferRadius:0];
            box.materials = @[win, masonry, masonry, masonry, _palette.tar, _palette.tar];
            SCNNode *node = [SCNNode nodeWithGeometry:box];
            node.position = lc_v(px, yTop + ph * 0.5f, pz);
            node.name = @"penthouse";
            [self.node addChildNode:node];
            [self addBoxWidth:0.72f height:1.45f length:0.06f
                       center:lc_v(px, yTop + 0.85f, pz + pd * 0.5f + 0.02f)
                     material:_palette.door to:self.node];
            [self raiseCrown:yTop + ph + 0.2f];
            if (_antenna) {
                [self addAntennaAt:lc_v(px, yTop + ph, pz - pd * 0.15f)];
                _antenna = NO;
            }
        }
    } else if (_bulkhead) {
        float bw = 2.15f, bh = 2.25f, bd = 2.55f;
        float px = lc_clampf(self.width * 0.08f, -half + bw, half - bw);
        float pz = lc_clampf(-self.depth * 0.62f, -self.depth + bd, -bd);
        [self addBoxWidth:bw height:bh length:bd
                   center:lc_v(px, yTop + bh * 0.5f, pz)
                 material:_palette.concrete to:self.node];
        [self addBoxWidth:0.62f height:1.3f length:0.05f
                   center:lc_v(px, yTop + 0.75f, pz + bd * 0.5f + 0.02f)
                 material:_palette.door to:self.node];
        [self raiseCrown:yTop + bh];
    }

    if (_water && half > 2.2f && self.depth > 5.f) {
        float spread = 0.7f;
        float legH = 2.25f;
        float tankR = 0.95f;
        float tankH = 1.85f;
        float tx = lc_clampf(-self.width * 0.16f, -half + tankR + 0.7f, half - tankR - 0.7f);
        float tz = lc_clampf(-self.depth * 0.42f, -self.depth + tankR + 0.7f, -tankR - 0.8f);
        SCNNode *tower = [SCNNode node];
        tower.name = @"tank";
        tower.position = lc_v(tx, yTop, tz);
        for (int i = 0; i < 4; i++) {
            float lx = (i & 1) ? spread : -spread;
            float lz = (i & 2) ? spread : -spread;
            [self addBoxWidth:0.12f height:legH length:0.12f
                       center:lc_v(lx, legH * 0.5f, lz)
                     material:_palette.iron to:tower];
        }
        SCNCylinder *cyl = [SCNCylinder cylinderWithRadius:tankR height:tankH];
        cyl.radialSegmentCount = 8;
        LCPaint(cyl, _palette.wood, 3);
        SCNNode *tank = [SCNNode nodeWithGeometry:cyl];
        tank.position = lc_v(0, legH + tankH * 0.5f, 0);
        [tower addChildNode:tank];
        SCNCone *cone = [SCNCone coneWithTopRadius:0.06 bottomRadius:tankR + 0.1f height:0.65f];
        cone.radialSegmentCount = 8;
        LCPaint(cone, _palette.iron, 2);
        SCNNode *lid = [SCNNode nodeWithGeometry:cone];
        lid.position = lc_v(0, legH + tankH + 0.32f, 0);
        [tower addChildNode:lid];
        [self.node addChildNode:tower];
        [self raiseCrown:yTop + legH + tankH + 0.7f];
    }

    if (_billboard && self.width > 6.f) {
        float bw = fminf(4.4f, self.width * 0.55f);
        float bh = 2.15f;
        float panelY = yTop + 2.15f + bh * 0.5f;
        LCTexture *ad = [_catalog textureWithRole:LCTextureRoleAd random:_rng];
        SCNMaterial *face = ad ? ad.material
            : _palette.billboards[[_rng iBetween:0 and:(int)_palette.billboards.count - 1]];
        [self addBoxWidth:bw + 0.28f height:bh + 0.28f length:0.08f
                   center:lc_v(0, panelY, -0.42f)
                 material:_palette.iron to:self.node];
        [self addBoxWidth:bw height:bh length:0.06f
                   center:lc_v(0, panelY, -0.34f)
                 material:face to:self.node];
        float poleH = panelY - bh * 0.5f - yTop;
        [self addBoxWidth:0.12f height:poleH length:0.12f
                   center:lc_v(-bw * 0.38f, yTop + poleH * 0.5f, -0.42f)
                 material:_palette.iron to:self.node];
        [self addBoxWidth:0.12f height:poleH length:0.12f
                   center:lc_v(bw * 0.38f, yTop + poleH * 0.5f, -0.42f)
                 material:_palette.iron to:self.node];
        [self raiseCrown:panelY + bh * 0.5f + 0.2f];
    }

    if (_steeple) {
        float w1 = lc_clampf(self.width * 0.16f, 1.5f, 2.3f);
        float h1 = 3.5f;
        float h2 = 2.4f;
        float w2 = w1 * 0.66f;
        float sx = lc_clampf(-self.width * 0.16f, -half + w1 * 0.6f, half - w1 * 0.6f);
        float sz = lc_clampf(-1.15f, -self.depth + w1, -w1 * 0.8f);
        [self addBoxWidth:w1 height:h1 length:w1
                   center:lc_v(sx, yTop + h1 * 0.5f, sz)
                 material:masonry to:self.node];
        [self addBoxWidth:w2 height:h2 length:w2
                   center:lc_v(sx, yTop + h1 + h2 * 0.5f, sz)
                 material:masonry to:self.node];
        SCNCone *spire = [SCNCone coneWithTopRadius:0.04 bottomRadius:w2 * 0.7f height:3.2f];
        spire.radialSegmentCount = 8;
        LCPaint(spire, _palette.iron, 2);
        SCNNode *spireNode = [SCNNode nodeWithGeometry:spire];
        spireNode.position = lc_v(sx, yTop + h1 + h2 + 1.6f, sz);
        [self.node addChildNode:spireNode];
        [self raiseCrown:yTop + h1 + h2 + 3.2f];
    }

    if (_acCount > 0) {
        float ax = half * 0.28f;
        float az = -1.6f;
        for (int i = 0; i < _acCount; i++) {
            float aw = [_rng fBetween:0.65f and:1.15f];
            float ah = [_rng fBetween:0.5f and:0.85f];
            float ad = [_rng fBetween:0.6f and:1.0f];
            float ox = (float)(i % 3) * 0.85f;
            float oz = (float)(i / 3) * 0.8f;
            [self addBoxWidth:aw height:ah length:ad
                       center:lc_v(ax - ox, yTop + ah * 0.5f, az - oz)
                     material:_palette.steel to:self.node];
        }
    }

    for (int i = 0; i < _vents; i++) {
        float vw = [_rng fBetween:0.55f and:1.2f];
        float vh = [_rng fBetween:0.35f and:0.8f];
        float vd = [_rng fBetween:0.55f and:1.3f];
        float vx = [_rng fBetween:-half + 0.8f and:half - 0.8f];
        float vz = [_rng fBetween:-self.depth + 0.8f and:-0.8f];
        [self addBoxWidth:vw height:vh length:vd
                   center:lc_v(vx, yTop + vh * 0.5f, vz)
                 material:_palette.concrete to:self.node];
    }

    if (_antenna) {
        float ax = half * 0.55f;
        float az = -self.depth * 0.28f;
        [self addAntennaAt:lc_v(ax, yTop, az)];
    }
}

- (void)addAntennaAt:(SCNVector3)base {
    float h = [_rng fBetween:2.6f and:4.0f];
    [self addBoxWidth:0.05f height:h length:0.05f
               center:lc_v(base.x, base.y + h * 0.5f, base.z)
             material:_palette.antenna to:self.node];
    [self addBoxWidth:1.1f height:0.04f length:0.04f
               center:lc_v(base.x, base.y + h * 0.72f, base.z)
             material:_palette.antenna to:self.node];
    [self addBoxWidth:0.04f height:0.04f length:0.7f
               center:lc_v(base.x, base.y + h * 0.58f, base.z)
             material:_palette.antenna to:self.node];
    [self raiseCrown:base.y + h];
}

@end
