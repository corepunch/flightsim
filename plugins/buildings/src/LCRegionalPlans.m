#import "LCBuilding.h"

static BOOL LCTrimValid(uint8_t trim) {
    switch (trim) {
        case 6: case 7: case 11: case 38: case 40: case 50: case 52: return YES;
        default: return NO;
    }
}

uint32_t LCFacadeMix(NSInteger seed) {
    uint32_t code = (uint32_t)seed;
    code = (code ^ (code >> 16)) * 0x7feb352dU;
    code = (code ^ (code >> 15)) * 0x846ca68bU;
    return code ^ (code >> 16);
}

static id LCInvalidPlan(LCMeshReader *reader) {
    reader->failed = YES;
    return nil;
}

#define LC_READER_INTERFACE(name) \
@interface name () \
- (instancetype)initWithReader:(LCMeshReader *)reader; \
@end

LC_READER_INTERFACE(LCBuildingSupport)
LC_READER_INTERFACE(LCBuildingOpening)
LC_READER_INTERFACE(LCBuildingShop)
@interface LCBuildingWall ()
- (instancetype)initWithReader:(LCMeshReader *)reader detached:(BOOL)detached;
@end
LC_READER_INTERFACE(LCBuildingRoof)
LC_READER_INTERFACE(LCBuildingFacade)
#undef LC_READER_INTERFACE

@implementation LCBuildingSupport
- (instancetype)initWithReader:(LCMeshReader *)reader {
    if (!(self = [super init])) return nil;
    _along = LCReadMeshPosition(reader);
    _center = LCReadMeshPosition(reader);
    _ground = LCReadMeshMeters(reader);
    _extent = LCReadMeshPosition(reader);
    if (reader->failed || fabsf(simd_length_squared(_along) - 1) >= 0.001f || _extent.x <= 0 || _extent.y <= 0) return LCInvalidPlan(reader);
    return self;
}
@end

@implementation LCBuildingRun
- (instancetype)initWithReader:(LCMeshReader *)reader width:(float)width secondary:(BOOL)secondary {
    if (!(self = [super init])) return nil;
    _left = LCReadMeshMeters(reader);
    _right = LCReadMeshMeters(reader);
    _count = LCReadMeshShort(reader);
    if (reader->failed || _left < 0 || _right < _left || _right > width + 0.002f || _count > (NSInteger)width + 1) return LCInvalidPlan(reader);
    _clearance = LCReadMeshData(reader, (NSUInteger)_count * (secondary ? 2 : 1));
    return reader->failed ? nil : self;
}
@end

@implementation LCBuildingOpening
- (instancetype)initWithReader:(LCMeshReader *)reader {
    if (!(self = [super init])) return nil;
    _left = LCReadMeshMeters(reader);
    _right = LCReadMeshMeters(reader);
    _sill = LCReadMeshMeters(reader);
    _layout = LCReadMeshByte(reader);
    uint8_t room = LCReadMeshByte(reader), tile = LCReadMeshByte(reader);
    LCReadMeshByte(reader); // former display depth
    if (reader->failed || _right <= _left || _layout > LCBuildingOpeningSliding || room >= 32 || tile >= 128) return LCInvalidPlan(reader);
    return self;
}
@end

@implementation LCBuildingFront
- (instancetype)initWithReader:(LCMeshReader *)reader width:(float)width {
    if (!(self = [super init])) return nil;
    _core = LCReadMeshPosition(reader);
    _lintel = LCReadMeshMeters(reader);
    _recess = LCReadMeshByte(reader);
    uint8_t canopy = LCReadMeshByte(reader);
    LCReadMeshMeters(reader);
    NSUInteger count = LCReadMeshShort(reader);
    if (reader->failed || _recess > LCBuildingRecessInset || _core.x < 0 ||
        _core.y > width || (canopy && canopy != 255 && !LCTrimValid(canopy)) ||
        (_recess != LCBuildingRecessFlush && width <= 9)) return LCInvalidPlan(reader);
    NSMutableArray *openings = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        LCBuildingOpening *opening = [[LCBuildingOpening alloc] initWithReader:reader];
        if (!opening) return nil;
        [openings addObject:opening];
    }
    _openings = [openings copy];
    if (canopy == 255) {
        LCHousePorch p={0};
        p.left=LCReadMeshMeters(reader); p.right=LCReadMeshMeters(reader); p.depth=LCReadMeshMeters(reader);
        p.soffit=LCReadMeshMeters(reader); p.post=LCReadMeshMeters(reader); p.rise=LCReadMeshMeters(reader);
        p.count=LCReadMeshByte(reader);
        if (reader->failed || count != 1 || p.left<0 || p.right>width+.002f || p.right-p.left<1.89f ||
            p.depth<=0 || p.depth>3 || p.post<0 || p.post>.3f || p.rise<0 || p.rise>.8f ||
            p.count>4 || p.count==1 || (p.post>0)!=(p.count>0)) return LCInvalidPlan(reader);
        float previous=p.left;
        for (unsigned i=0;i<p.count;i++) {
            vector_float2 xy=LCReadMeshPosition(reader);
            if (xy.x<=previous || xy.x>=p.right || xy.y+2>p.soffit) return LCInvalidPlan(reader);
            p.supports[i]=xy; previous=xy.x;
        }
        _porch=p;
    }
    return self;
}

- (BOOL)hasCore { return _core.y > _core.x; }
@end

@implementation LCBuildingShop
- (instancetype)initWithReader:(LCMeshReader *)reader {
    if (!(self = [super init])) return nil;
    _kind = LCReadMeshByte(reader);
    uint8_t size = LCReadMeshByte(reader);
    _end = LCReadMeshMeters(reader);
    NSData *name = LCReadMeshData(reader, size);
    if (reader->failed || _kind > LCBuildingShopServices || _end < 0 || _end > 1) return LCInvalidPlan(reader);
    _name = [[NSString alloc] initWithData:name encoding:NSUTF8StringEncoding];
    return _name ? self : LCInvalidPlan(reader);
}
@end

static NSArray<LCBuildingShop *> *LCReadShops(LCMeshReader *reader, NSUInteger count) {
    NSMutableArray *shops = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        LCBuildingShop *shop = [[LCBuildingShop alloc] initWithReader:reader];
        if (!shop) return nil;
        [shops addObject:shop];
    }
    return [shops copy];
}

@implementation LCBuildingWall
- (instancetype)initWithReader:(LCMeshReader *)reader detached:(BOOL)detached {
    if (!(self = [super init])) return nil;
    _start = LCReadMeshPosition(reader);
    vector_float2 delta = LCReadMeshPosition(reader) - _start;
    _width = simd_length(delta);
    _base = LCReadMeshMeters(reader);
    _top = LCReadMeshMeters(reader);
    uint8_t flags = LCReadMeshByte(reader), kind = flags & 127;
    if (reader->failed || _width <= 0 || _top <= _base || kind > 9) return LCInvalidPlan(reader);
    _serviceWall = kind == 4;
    _utilityWall = kind >= 4 && kind <= 7;
    _mainFront = kind == 1 || kind == 3;
    _streetFront = _mainFront || kind == 9;
    _advertising = kind == 6 ? LCBuildingAdvertisingMapped : kind == 7 ? LCBuildingAdvertisingStreetFacing : LCBuildingAdvertisingNone;
    _along = delta / _width;
    uint8_t light[4] = {0};
    LCReadMeshBytes(reader, light, sizeof(light));
    _light = (vector_float4){light[0], light[1], light[2], light[3]} / 255.0f;
    if (flags & 128) {
        float roof = LCReadMeshMeters(reader);
        if (roof < _base || roof >= _top) return LCInvalidPlan(reader);
        _facingRoof = @(roof);
    }
    if (detached) _groundAtEnds = LCReadMeshPosition(reader);
    // Older survey records carry trim and sign indices before the openings.
    if (kind == 3) {
        uint8_t trim = LCReadMeshByte(reader), photo = LCReadMeshByte(reader), sign = LCReadMeshByte(reader);
        if (!LCTrimValid(trim) || !((photo == 255 && sign == 255) || (photo < 12 && sign < 240))) return LCInvalidPlan(reader);
    }
    NSUInteger shops = kind == 9 ? LCReadMeshByte(reader) : 0;
    _shops = LCReadShops(reader, shops);
    if (_mainFront || kind == 8 || kind == 9) _front = [[LCBuildingFront alloc] initWithReader:reader width:_width];
    if (reader->failed) return nil;
    _runs = @[];
    if (_front || kind == 2) {
        LCBuildingRun *run = [[LCBuildingRun alloc] initWithReader:reader width:_width secondary:kind == 2];
        if (!run) return nil;
        _runs = @[run];
    }
    return self;
}

- (instancetype)initFrom:(vector_float2)start to:(vector_float2)end base:(float)base top:(float)top plate:(LCPlate *)plate {
    if (!(self = [super init])) return nil;
    _start = start;
    _width = simd_distance(start, end);
    if (_width <= 0) return nil;
    _along = (end - start) / _width;
    _base = base;
    _top = top;
    _plate = plate;
    _light = (vector_float4){1, 1, 1, 1};
    _shops = @[];
    _runs = @[];
    return self;
}

- (NSInteger)firstFloor:(LCRegionalBuilding *)plan {
    if (_front) return 1;
    if (_base <= plan.street) return 0;
    NSInteger level = [plan floorIndexAt:_base];
    return MIN(plan.floors, level + (_base > [plan floorBase:level] + 0.001f));
}

- (BOOL)hasBase:(LCRegionalBuilding *)plan {
    return _runs.count && _base <= plan.street && _top == plan.top && (_front || plan.bottom < plan.street) &&
        plan.use != LCBuildingUseSkybridge && plan.use != LCBuildingUseGarage && !plan.open;
}

- (NSRange)roofBand:(LCRegionalBuilding *)plan {
    if (!_facingRoof) return NSMakeRange(NSNotFound, 0);
    float roof = _facingRoof.floatValue;
    NSInteger start = MAX(1, MAX([self firstFloor:plan], [plan floorIndexAt:roof - 0.75f]));
    NSInteger end = MIN(plan.floors, [plan floorIndexAt:roof + fminf(3.2f, plan.storey) - 0.001f] + 1);
    return start < end ? NSMakeRange(start, end - start) : NSMakeRange(NSNotFound, 0);
}

- (NSRange)exposure:(LCRegionalBuilding *)plan floor:(NSInteger)floor {
    NSInteger first = [self hasBase:plan] ? 1 : [self firstFloor:plan];
    if (floor < first || floor >= plan.floors) return NSMakeRange(NSNotFound, 0);
    NSRange band = [self roofBand:plan];
    if (band.location == NSNotFound || (NSInteger)NSMaxRange(band) <= first) return NSMakeRange(first, plan.floors - first);
    if (floor < (NSInteger)band.location) return NSMakeRange(first, band.location - first);
    if (floor >= (NSInteger)NSMaxRange(band)) return NSMakeRange(NSMaxRange(band), plan.floors - NSMaxRange(band));
    return NSMakeRange(NSNotFound, 0);
}
@end

@implementation LCBuildingRoof
- (instancetype)initWithReader:(LCMeshReader *)reader {
    if (!(self = [super init])) return nil;
    _finish = LCReadMeshByte(reader);
    NSUInteger count = (NSUInteger)LCReadMeshShort(reader) * 3;
    if (LCReadMeshByte(reader) || _finish > LCBuildingRoofPlanted || reader->failed) return LCInvalidPlan(reader);
    NSMutableData *vertices = [NSMutableData dataWithCapacity:count * sizeof(vector_float3)];
    for (NSUInteger i = 0; i < count && !reader->failed; i++) {
        vector_float3 point = LCReadMeshPoint(reader);
        [vertices appendBytes:&point length:sizeof(point)];
    }
    _vertices = [vertices copy];
    return reader->failed ? nil : self;
}
@end

@implementation LCBuildingFacade
- (instancetype)initWithReader:(LCMeshReader *)reader {
    if (!(self = [super init])) return nil;
    _profile = LCReadMeshByte(reader);
    if (_profile > LCBuildingFacadePaint) return LCInvalidPlan(reader);
    uint8_t rgb[3] = {0};
    LCReadMeshBytes(reader, rgb, sizeof(rgb));
    _color = (vector_float3){rgb[0], rgb[1], rgb[2]} / 255.0f;
    uint8_t size = LCReadMeshByte(reader), tenants = LCReadMeshByte(reader);
    LCReadMeshData(reader, size);
    _shops = LCReadShops(reader, tenants);
    return reader->failed ? nil : self;
}
@end

@interface LCRegionalBuilding ()
@property(nonatomic,readwrite) uint32_t facadeVariation;
@end

@implementation LCRegionalBuilding {
    LCPhotoSource *_photographicSource;
}
@synthesize facadeVariation=_facadeVariation;
- (LCPhotoSource *)photographicSource {
    @synchronized(self) {
        if(!_photographicSource)_photographicSource=LCSelectPhotoElevationSource(self);
        return _photographicSource;
    }
}
- (void)setFacadeVariation:(uint32_t)variation {
    @synchronized(self) {_facadeVariation=variation;_photographicSource=nil;}
}
- (instancetype)initWithReader:(LCMeshReader *)reader {
    if (!(self = [super init])) return nil;
    _bottom = LCReadMeshMeters(reader);
    _top = LCReadMeshMeters(reader);
    _street = LCReadMeshMeters(reader);
    _seed = LCReadMeshUInt(reader);
    _style = LCReadMeshByte(reader);
    _floors = LCReadMeshByte(reader);
    _wear = LCReadMeshByte(reader);
    uint8_t code = LCReadMeshByte(reader);
    _use = code & 31;
    NSUInteger contours = LCReadMeshShort(reader), sides = LCReadMeshShort(reader);
    if (reader->failed || _style > LCBuildingStyleCivicClock || !LCBuildingUseValid(_use) || !contours || !_floors || _wear > 3 ||
        _top <= _street || _top <= _bottom) return LCInvalidPlan(reader);
    if (code & 128) {
        _districtArt=LCReadMeshByte(reader);
        if (!_districtArt || !LCDistrictArtProfile(_districtArt)) return LCInvalidPlan(reader);
    }
    if (code & 32) _roofDetails = [[LCBuildingRoof alloc] initWithReader:reader];
    if (code & 64) _facade = [[LCBuildingFacade alloc] initWithReader:reader];
    if (reader->failed) return nil;

    NSMutableData *outline = [NSMutableData data], *roof = [NSMutableData data];
    for (NSUInteger i = 0; i < contours; i++) {
        NSUInteger count = LCReadMeshShort(reader), start = outline.length / sizeof(vector_float2);
        if (count < 3 || start + count > UINT16_MAX + 1U) return LCInvalidPlan(reader);
        NSMutableData *ring = [NSMutableData dataWithLength:count * sizeof(vector_float2)];
        vector_float2 *points = ring.mutableBytes;
        for (NSUInteger j = 0; j < count && !reader->failed; j++) points[j] = LCReadMeshPosition(reader);
        if (reader->failed) return nil;
        NSData *triangles = LCContourTriangles(points, count);
        if (!triangles.length) return LCInvalidPlan(reader);
        const uint16_t *faces = triangles.bytes;
        for (NSUInteger j = 0; j < triangles.length / sizeof(*faces); j++) {
            uint16_t index = (uint16_t)(start + faces[j]);
            [roof appendBytes:&index length:sizeof(index)];
        }
        [outline appendData:ring];
    }
    _outline = [outline copy];
    _roof = [roof copy];
    uint8_t accent = _use == LCBuildingUseFuel ? LCReadMeshByte(reader) : 0;
    const NSInteger stripes[] = {7, LCMeshOrange, 40, 38};
    if (accent >= sizeof(stripes) / sizeof(*stripes)) return LCInvalidPlan(reader);
    _stripe = stripes[accent];

    NSUInteger posts = self.open ? LCReadMeshShort(reader) : 0;
    NSMutableArray *supports = [NSMutableArray arrayWithCapacity:posts];
    for (NSUInteger i = 0; i < posts; i++) {
        LCBuildingSupport *support = [[LCBuildingSupport alloc] initWithReader:reader];
        if (!support) return nil;
        [supports addObject:support];
    }
    _supports = [supports copy];
    NSMutableArray *walls = [NSMutableArray arrayWithCapacity:sides];
    BOOL main = NO, fixed = NO;
    for (NSUInteger i = 0; i < sides; i++) {
        LCBuildingWall *wall = [[LCBuildingWall alloc] initWithReader:reader detached:LCDetachedUse(_use)];
        if (!wall) return nil;
        [walls addObject:wall];
        main |= wall.mainFront;
        fixed |= wall.front ? wall.front.recess != LCBuildingRecessFlush : wall.base > _street && wall.top < _top;
    }
    _walls = [walls copy];
    if (!_roofDetails.vertices.length && !self.open && _use != LCBuildingUseSkybridge && sides)
        _parapetHeight = LCDetachedUse(_use) ? .17f : _floors > 1 ? .56f : .36f;
    float mean = (_top - _street) / _floors, ground = mean;
    if (_floors > 1 && !LCDetachedUse(_use) && _use != LCBuildingUseGarage && main && !fixed) {
        float spare = fmaxf(0, (mean - 2.69f) * (_floors - 1));
        ground += (((_seed >> 8) & 255) / 255.0f) * fminf(1.25f, fminf(mean * 0.35f, spare));
    }
    [self calculateLayoutWithGround:ground];
    return reader->failed ? nil : self;
}

- (instancetype)initWithContour:(NSData *)contour walls:(NSArray<LCBuildingWall *> *)walls
                        height:(float)height floors:(NSInteger)floors ground:(float)ground seed:(NSInteger)seed {
    if (!(self = [super init])) return nil;
    _roof = LCContourTriangles(contour.bytes, contour.length / sizeof(vector_float2));
    if (!_roof.length) return nil;
    _outline = [contour copy];
    _walls = [walls copy];
    _top = height;
    _floors = floors;
    _seed = seed;
    _supports = @[];
    [self calculateLayoutWithGround:ground];
    return self;
}

- (void)calculateLayoutWithGround:(float)ground {
    _facadeVariation=LCFacadeMix(_seed);
    LCStoreys layout = LCLayoutStoreys(_top - _street, (int32_t)_floors, ground);
    _streetHeight = layout.street;
    _storey = layout.upperCount ? layout.upper : layout.street;
    const vector_float2 *points = _outline.bytes;
    vector_float2 a = points[0], b = points[0];
    for (NSUInteger i = 1; i < _outline.length / sizeof(*points); i++) {
        a = simd_min(a, points[i]);
        b = simd_max(b, points[i]);
    }
    float bottom = _bottom;
    for (LCBuildingSupport *post in _supports) bottom = fminf(bottom, post.ground);
    const vector_float3 *roof = _roofDetails.vertices.bytes;
    NSUInteger count = _roofDetails.vertices.length / sizeof(*roof);
    float rise = count ? roof[0].y : _parapetHeight;
    for (NSUInteger i = 1; i < count; i++) rise = fmaxf(rise, roof[i].y);
    // Pitched detached roofs continue beyond the surveyed wall with mitred eaves.
    if (LCDetachedUse(_use) && count) {
        a -= .95f; b += .95f;
        if (_use==LCBuildingUseCottage || _use==LCBuildingUseVilla) rise+=1.06f; // maximum domestic flue
    }
    for (LCBuildingWall *wall in _walls) {
        if (!wall.front) continue;
        LCHousePorch p = wall.front.porch;
        if (!p.depth) continue;
        vector_float2 reach = p.depth * (vector_float2){wall.along.y,-wall.along.x};
        vector_float2 l = wall.start + wall.along*p.left + reach, r = wall.start + wall.along*p.right + reach;
        a = simd_min(a,simd_min(l,r)); b = simd_max(b,simd_max(l,r));
        for (unsigned i=0;i<p.count;i++) bottom=fminf(bottom,p.supports[i].y-.18f);
    }
    _low = (vector_float3){a.x, bottom, a.y};
    _high = (vector_float3){b.x, _top + rise, b.y};
}

- (float)floorBase:(NSInteger)level {
    if (!level) return _street;
    if (level >= _floors) return _top;
    return _street + _streetHeight + (level - 1) * _storey;
}

- (NSInteger)floorIndexAt:(float)y {
    float first = [self floorBase:1];
    if (y < first) return 0;
    if (y >= _top) return _floors;
    return 1 + (NSInteger)((y - first) / _storey);
}

- (BOOL)open { return _use == LCBuildingUseShelter || _use == LCBuildingUseFuel; }
- (BOOL)usesHistoricBrick {
    return _style == LCBuildingStyleHistoric && _use == LCBuildingUseRetail && _facade.profile == LCBuildingFacadeStandard;
}
@end

static id LCPlanError(NSError **error) {
    if (error) *error = LCMeshReadError();
    return nil;
}

// Give actual nearby, similarly built parcels different points on a colour
// wheel. No textures are loaded by this parser. This acts only within the
// existing streaming cell; a missing adjoining cell can never change a facade.
// Fixed plan order and a parcel's stable seed break equal-cost ties.
static void LCSeparateNeighborAppearances(NSArray<LCRegionalBuilding *> *plans) {
    NSMutableArray<LCRegionalBuilding *> *done=[NSMutableArray array];
    for(LCRegionalBuilding *p in plans) {
        if(p.floors<2||p.open||LCDetachedUse(p.use)||(p.style==LCBuildingStyleFactory||p.style==LCBuildingStyleIndustrialLandmark||LCBuildingLandmarkSolid(p.style)))continue;
        float cost[8]={};
        for(LCRegionalBuilding *n in done) {
            BOOL office=p.style==LCBuildingStyleOffice||p.style==LCBuildingStyleModern||p.style==LCBuildingStyleArtDeco||p.style==LCBuildingStyleGrandHotel||p.style==LCBuildingStyleModernGlass||p.style==LCBuildingStyleClassicalCivic||p.style==LCBuildingStyleSeasideHotel;
            BOOL other=n.style==LCBuildingStyleOffice||n.style==LCBuildingStyleModern||n.style==LCBuildingStyleArtDeco||n.style==LCBuildingStyleGrandHotel||n.style==LCBuildingStyleModernGlass||n.style==LCBuildingStyleClassicalCivic||n.style==LCBuildingStyleSeasideHotel;
            if(office!=other || p.districtArt!=n.districtArt)continue;
            simd_float2 gap=simd_max((simd_float2){0},simd_max(p.low.xz-n.high.xz,n.low.xz-p.high.xz));
            float d=simd_length(gap); if(d>=45)continue;
            for(unsigned k=0;k<8;k++) {
                uint32_t phase=p.facadeVariation+k*0x20000000u;
                uint32_t delta=phase-n.facadeVariation;
                float angular=MIN(delta,(uint32_t)(0u-delta))*(1.f/4294967296.f);
                cost[k]+=(1-d/45.f)*fmaxf(0,.27f-angular);
            }
        }
        unsigned best=0;
        for(unsigned k=1;k<8;k++)if(cost[k]<cost[best])best=k;
        p.facadeVariation+=best*0x20000000u;
        [done addObject:p];
    }
}

@implementation LCRegionalPlans {
    NSData *_bytes;
    NSArray<NSValue *> *_cells;
    LCGround _siteGround;
    NSMapTable<NSNumber *,NSArray<LCRegionalBuilding *> *> *_residentCells;
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
    if (!(self = [super init])) return nil;
    LCMeshReader reader = {.data = data};
    if (LCReadMeshUInt(&reader) != 0x36504256U) return LCPlanError(error);
    int32_t x = (int32_t)LCReadMeshUInt(&reader), z = (int32_t)LCReadMeshUInt(&reader);
    _low = (vector_float2){x, z};
    LCSurveyGrid grid;
    if (reader.failed || !LCSurveyGridInit(&grid, _low)) return LCPlanError(error);
    NSUInteger count = LCSurveyGridCount(grid), end = 12 + count * sizeof(uint32_t);
    if (end > data.length) return LCPlanError(error);
    NSMutableArray *cells = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        NSUInteger size = LCReadMeshUInt(&reader);
        if (size > data.length - end) return LCPlanError(error);
        [cells addObject:[NSValue valueWithRange:NSMakeRange(end, size)]];
        end += size;
    }
    if (reader.failed || end != data.length) return LCPlanError(error);
    _bytes = [data copy];
    _cells = [cells copy];
    _residentCells = [NSMapTable strongToWeakObjectsMapTable];
    return self;
}

- (LCGround)siteGround { @synchronized(self) { return _siteGround; } }
- (void)setSiteGround:(LCGround)siteGround {
    @synchronized(self) {
        _siteGround = [siteGround copy];
        // A new ground context must not reach an older decoded plan. Existing
        // retained readers keep their own immutable previous context.
        [_residentCells removeAllObjects];
    }
}

- (NSArray<LCRegionalBuilding *> *)decodePlansForKey:(NSInteger)key ground:(LCGround)ground error:(NSError **)error {
    if (key < 0 || (NSUInteger)key >= _cells.count) return LCPlanError(error);
    NSRange range = _cells[key].rangeValue;
    if (!range.length) return @[];
    NSData *packed = [_bytes subdataWithRange:range];
    NSData *data = [packed decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:error];
    if (!data) return nil;
    LCMeshReader reader = {.data = data};
    NSMutableArray *plans = [NSMutableArray array];
    while (reader.offset < data.length) {
        LCRegionalBuilding *plan = [[LCRegionalBuilding alloc] initWithReader:&reader];
        if (!plan) return LCPlanError(error);
        plan.siteGround = ground;
        [plans addObject:plan];
    }
    LCSeparateNeighborAppearances(plans);
    return [plans copy];
}

- (NSArray<LCRegionalBuilding *> *)plansForKey:(NSInteger)key error:(NSError **)error {
    return [self decodePlansForKey:key ground:self.siteGround error:error];
}

- (NSArray<LCRegionalBuilding *> *)residentPlansForKey:(NSInteger)key error:(NSError **)error {
    if (key < 0 || (NSUInteger)key >= _cells.count) return LCPlanError(error);
    if (!_cells[key].rangeValue.length) return @[];
    // The short cell decode and neighbour-facade assignment form one
    // publication: concurrent physics/render queries cannot install two
    // mutable copies, race a new ground context, or resurrect an old cell.
    @synchronized(self) {
        NSNumber *number=@(key);
        NSArray<LCRegionalBuilding *> *plans=[_residentCells objectForKey:number];
        if (!plans) {
            plans=[self decodePlansForKey:key ground:_siteGround error:error];
            if (plans) [_residentCells setObject:plans forKey:number];
        }
        return plans;
    }
}
@end
