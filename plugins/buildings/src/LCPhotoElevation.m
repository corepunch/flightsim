#import "LCBuilding.h"
#import <ImageIO/ImageIO.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static CGImageRef LCMasonryOwnedCrop(CGImageRef source,CGRect box) {
    CGImageRef crop=source?CGImageCreateWithImageInRect(source,box):NULL;
    if(!crop)return NULL;
    const char *enabled=getenv("CITY_DETACHED_MASONRY");
    if(!enabled || strcmp(enabled,"1"))return crop;
    CGColorSpaceRef sourceSpace=CGImageGetColorSpace(crop);
    CFStringRef spaceName=sourceSpace?CGColorSpaceCopyName(sourceSpace):NULL;
    CGImageAlphaInfo alpha=CGImageGetAlphaInfo(crop);
    BOOL opaque=alpha==kCGImageAlphaNone || alpha==kCGImageAlphaNoneSkipFirst || alpha==kCGImageAlphaNoneSkipLast;
    BOOL exactSRGB=spaceName && CFEqual(spaceName,kCGColorSpaceSRGB) &&
        CGImageGetBitsPerComponent(crop)==8 &&
        (CGImageGetBitsPerPixel(crop)==24 || CGImageGetBitsPerPixel(crop)==32) && opaque &&
        CGRectEqualToRect(box,CGRectIntegral(box));
    if(spaceName)CFRelease(spaceName);
    // Keep the legacy Core Graphics subimage for formats whose exact color
    // path is not established. On opaque 8-bit sRGB inputs, detach only the
    // already cropped image so the retained raster cannot own its full atlas.
    if(!exactSRGB)return crop;
    size_t width=CGImageGetWidth(crop),height=CGImageGetHeight(crop);
    if(!width || !height || width>SIZE_MAX/4 || height>SIZE_MAX/(width*4))return crop;
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if(!space)return crop;
    CGContextRef context=CGBitmapContextCreate(NULL,width,height,8,width*4,space,
        (CGBitmapInfo)kCGImageAlphaNoneSkipLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if(!context)return crop;
    CGContextSetBlendMode(context,kCGBlendModeCopy);
    CGContextSetInterpolationQuality(context,kCGInterpolationNone);
    CGContextDrawImage(context,CGRectMake(0,0,width,height),crop);
    CGImageRef detached=CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if(!detached)return crop;
    CGImageRelease(crop);
    return detached;
}

static SCNMaterial *LCMasonryMaterial(CGImageRef CF_CONSUMED crop,NSString *name) {
    if(!crop)[NSException raise:NSInternalInconsistencyException format:@"Cannot crop masonry for %@",name];
    SCNMaterial *m=[SCNMaterial new];m.name=[name stringByAppendingString:@".masonry"];
    m.lightingModelName=SCNLightingModelLambert;m.locksAmbientWithDiffuse=YES;
    // The same source crop and sampler; avoid a point-sized display image.
    m.diffuse.contents=(__bridge id)crop;CGImageRelease(crop);
    m.diffuse.wrapS=m.diffuse.wrapT=SCNWrapModeRepeat;
    m.diffuse.minificationFilter=m.diffuse.magnificationFilter=m.diffuse.mipFilter=SCNFilterModeLinear;
    m.multiply.contents=[LCColor colorWithRed:.94 green:.92 blue:.87 alpha:1];
    return m;
}

SCNMaterial *LCMasonrySwatch(NSString *path,NSString *name,CGRect box) {
    CGImageSourceRef src=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],NULL);
    CGImageRef image=src?CGImageSourceCreateImageAtIndex(src,0,NULL):NULL;
    CGImageRef crop=LCMasonryOwnedCrop(image,box);
    if(image)CGImageRelease(image);
    if(src)CFRelease(src);
    return LCMasonryMaterial(crop,name);
}

@interface LCPhotoSource ()
@property(nonatomic, readwrite) LCPhotoRecord *record;
@property(nonatomic, readwrite) BOOL landmarkOnly;
@property(nonatomic, readwrite) NSInteger levels, slot;
@property(nonatomic, readwrite) float aspect;
@end
@implementation LCPhotoSource {
    __weak SCNMaterial *_masonryMaterial;
    __weak id _originalRaster;
}
- (SCNMaterial *)makeElevationMaterial {
    return [self makeElevationMaterialUsingOriginal:NULL];
}
- (SCNMaterial *)makeElevationMaterialUsingOriginal:(BOOL *)usesOriginal {
    BOOL original=NO;
    SCNMaterial *wall=[LCTexture materialForRecord:self.record usesOriginal:&original];
    if (usesOriginal) *usesOriginal=original;
    // The catalog outlives streamed cells. Never pin the full photo here.
    @synchronized(self) {
        _originalRaster=original ? wall.diffuse.contents : nil;
    }
    return wall;
}
- (NSInteger)masonrySlot {return LCMeshPhotoPierStart()+self.slot-LCMeshElevationStart();}
- (SCNMaterial *)masonryMaterial {
    @synchronized(self) {
        SCNMaterial *live=_masonryMaterial;
        if(live) return live;
        // One cached mipmapped crop of the very same photograph; no new
        // image in the bundle, repeated scene geometry or night-window mask.
        NSDictionary *strip=self.record.floorStrips.firstObject;
        // Metre pitch and whole-bay layout continue using the original
        // calibrated masonryPx. The image sampler alone uses the exact
        // derived source-safe interior pixel crop for reduced raster art.
        NSArray *r=strip[@"masonryRasterPx"] ?: strip[@"masonryPx"];
        CGRect box=CGRectMake([r[0] doubleValue],[r[1] doubleValue],
                              [r[2] doubleValue]-[r[0] doubleValue],[r[3] doubleValue]-[r[1] doubleValue]);
        id image=_originalRaster;
        SCNMaterial *m=image ? LCMasonryMaterial(LCMasonryOwnedCrop((__bridge CGImageRef)image,box),self.record.name)
                             : LCMasonrySwatch(self.record.path,self.record.name,box);
        _masonryMaterial=m;return m;
    }
}
@end

@interface LCPhotoTile ()
@property(nonatomic, readwrite) LCPhotoSource *source;
@property(nonatomic, readwrite) LCFacadeRect area;
@property(nonatomic, readwrite) float coverage, anchor, vertical, verticalOrigin;
@property(nonatomic, readwrite) NSInteger floorStrip;
@property(nonatomic, readwrite) BOOL masonry;
@end
@implementation LCPhotoTile
@end

NSArray<LCPhotoSource *> *LCPhotoElevationCatalog(void) {
    static NSArray *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *path = LCBuildingTextureDirectory();
        NSMutableArray *sources = [NSMutableArray array];
        for (LCPhotoRecord *record in [LCPhotoRecord recordsInDirectory:path.path]) {
            if (record.rows != 1 || (record.role != LCTextureRoleUpper && record.role != LCTextureRoleOffice &&
                                     record.role != LCTextureRoleStrip)) continue;
            NSInteger levels = record.floorStrips.count;
            NSCAssert(levels > 0, @"No configured floor strips for %@", record.path);
            if (!levels) continue;
            vector_float2 dimensions = record.pixelSize;
            NSCAssert(dimensions.x > 0 && dimensions.y > 0, @"Missing facade dimensions for %@", record.path);
            LCPhotoSource *source = [LCPhotoSource new];
            source.record = record;
            source.levels = levels;
            source.slot = LCMeshElevationStart() + sources.count;
            source.aspect = dimensions.x / dimensions.y;
            [sources addObject:source];
        }
        // A landmark may reuse the same existing photograph with a second
        // measured elevation calibration. Keep it out of ordinary random
        // portfolios and bind the shared source image, not another bitmap.
        NSData *landmarkData=[NSData dataWithContentsOfURL:LCBuildingTextureFile(@"landmark-elevations.json")];
        NSDictionary *landmarks=landmarkData?[NSJSONSerialization JSONObjectWithData:landmarkData options:0 error:NULL]:nil;
        NSCAssert(!landmarkData||[landmarks[@"version"] isEqual:@1],@"Invalid landmark elevation catalogue");
        for(NSDictionary *entry in landmarks[@"elevations"]) {
            LCPhotoRecord *record=[[LCPhotoRecord alloc] initWithEntry:entry directory:path.path];
            NSCAssert(record && record.floorStrips.count && record.pixelSize.x>0,@"Invalid calibrated landmark elevation");
            LCPhotoSource *source=[LCPhotoSource new];source.record=record;source.landmarkOnly=YES;
            source.levels=record.floorStrips.count;source.slot=LCMeshElevationStart()+sources.count;
            source.aspect=record.pixelSize.x/record.pixelSize.y;[sources addObject:source];
        }
        NSCAssert(sources.count, @"No upper elevations in the Buildings catalogue");
        catalog = [sources copy];
    });
    return catalog;
}

NSString *LCPhotoSeries(NSString *name) {
    NSRange suffix = [name rangeOfString:@"_[a-z]$" options:NSRegularExpressionSearch];
    return suffix.location == NSNotFound ? name : [name substringToIndex:suffix.location];
}

// Build small immutable portfolios once. A family gets one vote, regardless
// of how many alternate horizontal crops it owns. Always retain at least
// four suitable different buildings (three for tall strips), allowing repeat
// of complete configured storeys rather than clipping a picture.
static NSArray *LCPhotoPortfolios(void) {
    static NSArray *roles;static dispatch_once_t once;
    dispatch_once(&once,^{
        NSMutableArray *all=[NSMutableArray array];
        for(NSNumber *role in @[@(LCTextureRoleUpper),@(LCTextureRoleOffice),@(LCTextureRoleStrip)]) {
            NSMutableArray *names=[NSMutableArray array];NSMutableDictionary *byName=[NSMutableDictionary dictionary];
            for(LCPhotoSource *source in LCPhotoElevationCatalog()) if(!source.landmarkOnly && source.record.role==role.integerValue) {
                NSString *family=LCPhotoSeries(source.record.name);
                if(!byName[family]){[names addObject:family];byName[family]=[NSMutableArray array];}
                [byName[family] addObject:source];
            }
            NSCAssert(names.count,@"No source for photo role %@",role);
            // More storeys than any photographed strip gives exactly the
            // same ordering, so no unbounded floor-count cache is necessary.
            NSUInteger maxLevels=1;
            for(NSString *name in names) {
                for(LCPhotoSource *s in byName[name]) maxLevels=MAX(maxLevels,(NSUInteger)s.levels);
            }
            NSMutableArray *counts=[NSMutableArray array];
            for(NSUInteger floor=1;floor<=maxLevels;floor++) {
                NSMutableArray<NSNumber *> *errors=[NSMutableArray array];
                for(NSString *name in names) {
                    NSInteger error=NSIntegerMax;
                    for(LCPhotoSource *source in byName[name]) error=MIN(error,labs(source.levels-(NSInteger)floor));
                    [errors addObject:@(error)];
                }
                NSArray<NSNumber *> *sorted=[errors sortedArrayUsingSelector:@selector(compare:)];
                NSUInteger minimum=role.integerValue==LCTextureRoleStrip?3:4;
                NSInteger limit=MAX(sorted.firstObject.integerValue+1,sorted[MIN(minimum,names.count)-1].integerValue);
                NSMutableArray *families=[NSMutableArray array];
                for(NSUInteger i=0;i<names.count;i++) if(errors[i].integerValue<=limit)[families addObject:byName[names[i]]];
                [counts addObject:[families copy]];
            }
            [all addObject:[counts copy]];
        }
        roles=[all copy];
    });return roles;
}

static NSDictionary<NSString *,NSArray<LCPhotoSource *> *> *LCDistrictPhotoFamilies(void) {
    static NSDictionary *families;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *groups=[NSMutableDictionary dictionary];
        for(LCPhotoSource *source in LCPhotoElevationCatalog()) {
            NSString *key=LCPhotoSeries(source.record.name);
            if(!groups[key])groups[key]=[NSMutableArray array];
            [groups[key] addObject:source];
        }
        families=[groups copy];
    });
    return families;
}

static BOOL LCPhotoFitsAddress(LCPhotoSource *source,LCRegionalBuilding *plan,float width,float longestCourseSpan) {
    if(width<=0 || plan.floors<2)return YES;
    NSUInteger row=((uint64_t)LCFacadeMix(plan.seed ^ 0x8cd15f63u)*source.levels)>>32;
    NSDictionary *strip=source.record.floorStrips[row];
    NSArray *px=strip[@"pixels"],*bays=strip[@"baysPx"];
    float pitch=plan.storey/([px[3] floatValue]-[px[1] floatValue]);
    float minimum=INFINITY;
    for(NSUInteger i=1;i<bays.count;i++)minimum=fminf(minimum,([bays[i] floatValue]-[bays[i-1] floatValue])*pitch);
    if(minimum>width+.001f)return NO;
    // Dense curtain-wall photographs are valid existing architecture, but
    // close geometry resolves every complete measured recess. A fine 0.8m
    // grid across a very long multi-storey exposure is inappropriate to the
    // low-poly budget. Use a larger-bay donor from the *same* local portfolio
    // on those broad envelopes. Count measured features per physical metre,
    // not pixels, source name, camera distance or the particular sample seed.
    float density=[strip[@"features"] count]/(source.record.pixelSize.x*pitch);
    const float denseAperturesPerMetre=.60f, maxDenseAperturesPerWall=280.f;
    return density<=denseAperturesPerMetre || density*longestCourseSpan<=maxDenseAperturesPerWall;
}

LCPhotoSource *LCSelectPhotoElevationSource(LCRegionalBuilding *plan) {
    // Choose from the whole building, not the current crop or the shortened
    // side below an adjacent roof. Thus all sides and all LODs agree.
    NSUInteger count=MAX(1,plan.floors-1);
    float height=plan.top-[plan floorBase:1],width=0;
    for(LCBuildingWall *wall in plan.walls) if(wall.mainFront){width=wall.width;break;}
    if(width<=0) width=fmaxf(plan.high.x-plan.low.x,plan.high.z-plan.low.z);
    if(plan.style==LCBuildingStyleGrandHotel) {
        for(LCPhotoSource *source in LCPhotoElevationCatalog())
            if(source.landmarkOnly && [source.record.name isEqual:@"limestone-facade"])return source;
        [NSException raise:NSInternalInconsistencyException format:@"Missing original calibrated hotel limestone"];
    }
    if(plan.style==LCBuildingStyleArtDeco) {
        // One coherent bronze vertical language across every actual setback.
        for(LCPhotoSource *source in LCPhotoElevationCatalog())
            if([LCPhotoSeries(source.record.name) isEqual:@"cc0-bronze-spine"])return source;
        [NSException raise:NSInternalInconsistencyException format:@"Missing Art Deco bronze elevation"];
    }
    // Distinct existing measured material families for the new skyline
    // components, deterministic per authored volume, shared by every LOD.
    NSArray<NSString *> *landmarkFamilies=nil;
    switch(plan.style) {
        case LCBuildingStyleClassicalCivic:landmarkFamilies=@[@"cc0-stone-triplets"];break;
        case LCBuildingStyleMarketHall:landmarkFamilies=@[@"cc0-dock-arches"];break;
        case LCBuildingStyleHeritage:landmarkFamilies=@[@"cc0-pebble-court",@"cc0-patchwork-flats"];break;
        case LCBuildingStyleModernGlass:landmarkFamilies=@[@"cc0-glass-mullions",@"cc0-copper-ribbon"];break;
        case LCBuildingStyleSeasideHotel:landmarkFamilies=@[@"cc0-pebble-court",@"cc0-stone-triplets"];break;
        case LCBuildingStyleIndustrialLandmark:landmarkFamilies=@[@"cc0-brick-commercial"];break;
        case LCBuildingStyleMaritime:landmarkFamilies=@[@"cc0-dock-arches",@"cc0-stone-triplets"];break;
        default:break;
    }
    if(landmarkFamilies.count) {
        NSString *family=landmarkFamilies[LCFacadeMix(plan.seed)%landmarkFamilies.count];
        for(LCPhotoSource *source in LCPhotoElevationCatalog())
            if([LCPhotoSeries(source.record.name) isEqual:family])return source;
        [NSException raise:NSInternalInconsistencyException format:@"Missing authored landmark elevation %@",family];
    }
    NSUInteger role=count>=8&&height>width?2:
        plan.style==LCBuildingStyleOffice||plan.style==LCBuildingStyleArtDeco||(plan.style==LCBuildingStyleModern&&width>=height)?1:0;
    NSDictionary *art=LCDistrictArtProfile(plan.districtArt);
    // An industrial address in a mixed residential district stays industrial;
    // in the actual industrial profiles the designed workshop family applies.
    BOOL industrial=plan.style==LCBuildingStyleFactory;
    BOOL excluded=plan.open || plan.use==LCBuildingUseGarage || plan.use==LCBuildingUseSkybridge || LCDetachedUse(plan.use) ||
                   (industrial && ![art[@"industrialPanels"] count]);
    if(art && !excluded) {
        NSString *key=role==2?@"tower":role==1?@"office":@"upper";
        NSArray<NSString *> *names=art[key];
        float frontage=0,longestCourseSpan=0;
        for(LCBuildingWall *wall in plan.walls) {
            NSUInteger exposed=0;
            for(NSInteger floor=MAX(1,[wall firstFloor:plan]);floor<plan.floors;floor++)
                exposed+=[wall exposure:plan floor:floor].location!=NSNotFound;
            for(LCBuildingRun *run in wall.runs)if(run.count)
                longestCourseSpan=fmaxf(longestCourseSpan,(run.right-run.left)*exposed);
        }
        for(LCBuildingWall *wall in plan.walls) if(wall.mainFront)
            for(LCBuildingRun *run in wall.runs) if(run.count)frontage=fmaxf(frontage,run.right-run.left);
        // Without a main front (raised tower or rear section), the longest
        // real exposed run is the useful capacity criterion.
        if(frontage<=0)for(LCBuildingWall *wall in plan.walls)
            for(LCBuildingRun *run in wall.runs)if(run.count)frontage=fmaxf(frontage,run.right-run.left);
        NSUInteger start=((uint64_t)plan.facadeVariation*names.count)>>32;
        uint32_t selector=LCFacadeMix(plan.seed ^ 0xd1b47b65u);
        for(NSUInteger i=0;i<names.count;i++) {
            NSArray<LCPhotoSource *> *crops=LCDistrictPhotoFamilies()[names[(start+i)%names.count]];
            if(!crops.count)[NSException raise:NSInternalInconsistencyException format:@"Missing measured district elevation %@",names[(start+i)%names.count]];
            NSUInteger first=((uint64_t)selector*crops.count)>>32;
            for(NSUInteger k=0;k<crops.count;k++){
                LCPhotoSource *source=crops[(first+k)%crops.count];
                if(LCPhotoFitsAddress(source,plan,frontage,longestCourseSpan))return source;
            }
        }
        // Rare thin sliver: a complete calibrated legacy bay is preferable
        // to an empty top course or a stretched district texture.
    }
    NSArray *rows=LCPhotoPortfolios()[role],*families=rows[MIN(count,rows.count)-1];
    NSArray *family=families[((uint64_t)plan.facadeVariation*families.count)>>32];
    // Choose once per volume, never per frontage run, camera, LOD or floor.
    uint32_t selector=LCFacadeMix(plan.seed ^ 0xd1b47b65u);
    return family[((uint64_t)selector*family.count)>>32];
}

NSArray<LCPhotoSource *> *LCPhotoElevationChoices(LCRegionalBuilding *plan, LCBuildingRun *run, NSRange floors) {
    (void)run;
    if(!floors.length||floors.location==NSNotFound)return @[];
    return @[plan.photographicSource];
}

NSArray<LCPhotoTile *> *LCPhotoElevationTiles(LCRegionalBuilding *plan, LCBuildingRun *run, NSRange floors) {
    NSArray<LCPhotoSource *> *choices = LCPhotoElevationChoices(plan, run, floors);
    if (!choices.count) return @[];
    LCPhotoSource *source=choices.firstObject;
    NSUInteger row=((uint64_t)LCFacadeMix(plan.seed ^ 0x8cd15f63u)*source.levels)>>32;
    NSDictionary *strip=source.record.floorStrips[row];
    NSArray *px=strip[@"pixels"],*bounds=strip[@"baysPx"],*swatch=strip[@"masonryPx"];
    float photoW=source.record.pixelSize.x,photoH=source.record.pixelSize.y;
    float t=[px[1] floatValue],h=[px[3] floatValue]-t;
    float metresPerPixel=plan.storey/h, wall=run.right-run.left, fullWidth=photoW*metresPerPixel;
    if(wall<.001f || fullWidth<=0 || bounds.count<2)return @[];
    // Whole numbered floors and measured whole bays only. Never stretch a
    // window to fill a short side. Residual width is two explicit same-photo
    // masonry piers, not a crop through glass or a mismatched filler texture.
    NSInteger copies=MAX(0,(NSInteger)floorf((wall+.00001f)/fullWidth));
    float room=MAX(0.f,wall-copies*fullWidth)/metresPerPixel;
    float best=0,lo=0,hi=0;
    for(NSUInteger i=0;i+1<bounds.count;i++)for(NSUInteger j=i+1;j<bounds.count;j++){
        float l=[bounds[i] floatValue],u=[bounds[j] floatValue],w=u-l;
        if(w<=room+.00001f && w>best){best=w;lo=l;hi=u;}
    }
    NSMutableArray *tiles=[NSMutableArray array];
    __block float x=run.left;
    void (^column)(float,float,float)=^(float u0,float u1,float width){
        if(width<=.0001f)return;
        for(NSUInteger f=floors.location;f<NSMaxRange(floors);f++){
            LCPhotoTile *tile=[LCPhotoTile new];tile.source=source;tile.floorStrip=row;
            tile.area=(LCFacadeRect){x,x+width,[plan floorBase:f],[plan floorBase:f+1]};
            tile.anchor=u1/photoW;tile.coverage=(u1-u0)/photoW;
            tile.verticalOrigin=t/photoH;tile.vertical=h/photoH;
            [tiles addObject:tile];
        }
        x+=width;
    };
    // A donor edge may contain only 5px of masonry beside a window. Never
    // stretch it across a multi-metre pier. These rectangles are individually
    // surveyed unglazed samples on the same photo. Repeat at its native texel
    // density on both axes, including the final partial swatch; no new material.
    void (^masonry)(float)=^(float width){
        if(width<=.0001f)return;
        float px0=[swatch[0] floatValue],py0=[swatch[1] floatValue];
        float px1=[swatch[2] floatValue],py1=[swatch[3] floatValue];
        float pitchX=(px1-px0)*metresPerPixel,pitchY=(py1-py0)*metresPerPixel;
        NSCAssert(pitchX>0 && pitchY>0,@"Invalid facade masonry sample");
        if(!(pitchX>0 && pitchY>0))return;
        for(NSUInteger f=floors.location;f<NSMaxRange(floors);f++) {
            float bottom=[plan floorBase:f],top=[plan floorBase:f+1];
            LCPhotoTile *tile=[LCPhotoTile new];tile.source=source;tile.floorStrip=row;tile.masonry=YES;
            tile.area=(LCFacadeRect){x,x+width,bottom,top};
            // Texcoords in the explicitly cropped, hardware-repeating material.
            // Left starts at the right edge; floor top samples the same phase.
            tile.anchor=1;tile.coverage=width/pitchX;
            tile.verticalOrigin=0;tile.vertical=(top-bottom)/pitchY;
            [tiles addObject:tile];
        }
        x+=width;
    };
    float margin=MAX(0.f,wall-copies*fullWidth-best*metresPerPixel)*.5f;
    masonry(margin);
    for(NSInteger n=0;n<copies;n++)column(0,photoW,fullWidth);
    if(best>0)column(lo,hi,best*metresPerPixel);
    masonry(run.right-x);
    return tiles;
}

LCPlate *LCPhotoElevationPlate(LCPhotoTile *tile, LCBuildingDetail detail) {
    return LCPhotoElevationPlateInArea(tile,detail,tile.area,tile.masonry ? tile.source.masonrySlot : tile.source.slot);
}

static LCPlate *LCPhotoPlate(LCPhotoTile *tile, LCBuildingDetail detail, LCFacadeRect area, NSInteger slot,
                            LCWindowRepairRun repair, NSInteger floor) {
    if(tile.masonry) {
        LCPlate *blank=[LCPlate new];
        blank.photo=(LCPlatePhoto){slot,{tile.anchor,tile.verticalOrigin},{-tile.coverage,tile.vertical}};
        return blank;
    }
    LCPlateOptions options = LCPlateDefaults(slot);
    options.repair=repair; options.floor=floor;
    options.coverage = tile.coverage;
    options.anchor = tile.anchor;
    options.floorStrip = tile.floorStrip;
    options.skyline = detail == LCBuildingDetailSkyline;
    return LCPhotoRecordPlate(tile.source.record, area, options, nil);
}

LCPlate *LCPhotoElevationPlateInArea(LCPhotoTile *tile, LCBuildingDetail detail, LCFacadeRect area, NSInteger slot) {
    return LCPhotoPlate(tile,detail,area,slot,(LCWindowRepairRun){0},0);
}
LCPlate *LCPhotoElevationPlateForWall(LCPhotoTile *tile,LCBuildingDetail detail,LCWindowRepairRun repair,NSInteger floor) {
    return LCPhotoPlate(tile,detail,tile.area,tile.masonry ? tile.source.masonrySlot:tile.source.slot,repair,floor);
}

BOOL LCBuildingWallWindow(LCBuildingWall *wall, vector_float2 point, LCRegionalBuilding *plan, LCWindowBay *bay) {
    if (!wall.runs.count || plan.open) return NO;
    if (LCDetachedUse(plan.use)) return LCHouseWindow(wall,point,plan,bay);
    NSInteger floor = [plan floorIndexAt:point.y];
    LCBuildingFront *front = wall.front;
    if ((plan.use == LCBuildingUseGarage && (floor || !front)) || floor >= plan.floors ||
        (!front && floor < [wall firstFloor:plan]) || NSLocationInRange(floor, [wall roofBand:plan])) return NO;
    if (!floor && (front || [wall hasBase:plan])) {
        NSData *data = LCStreetTiles(plan, wall);
        const LCStreetTile *tiles = data.bytes;
        for (NSUInteger i = 0; i < data.length / sizeof(*tiles); i++) {
            LCWindowBay candidate = tiles[i].window;
            if (candidate.measured && LCFacadeRectContains(candidate.rect, point)) {
                // The glazing remains at its surveyed depth behind the stone.
                candidate.depth+=LCStreetCladding(plan,wall).face;
                *bay = candidate;
                return YES;
            }
        }
        return NO;
    }
    for (LCBuildingRun *run in wall.runs) {
        if (!run.count || point.x < run.left || point.x >= run.right) continue;
        NSRange range = [wall exposure:plan floor:floor];
        if (range.location != NSNotFound) {
            LCWindowRepairRun repair=LCWindowRepairForWall(plan,wall);
            for (LCPhotoTile *tile in LCPhotoElevationTiles(plan, run, range)) {
                if(!LCFacadeRectContains(tile.area,point))continue;
                LCPlate *plate = LCPhotoElevationPlateForWall(tile,LCBuildingDetailClose,repair,floor);
                const LCPlateOpening *openings = plate.openings.bytes;
                for (NSUInteger i = 0; i < plate.openings.length / sizeof(*openings); i++) {
                    if (LCFacadeRectContains(openings[i].bay.rect, point)) {
                        *bay = openings[i].bay;
                        return YES;
                    }
                }
            }
            return NO;
        }
    }
    return NO;
}
