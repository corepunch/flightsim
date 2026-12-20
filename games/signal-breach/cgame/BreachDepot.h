#pragma once
#import "BreachBoard.h"
#import "BreachEffectLight.h"

#import "../../../sources/world/World.h"

NSURL *BreachDepotMapURL(void);
BOOL BreachDepotStudyRequested(void);

// The selected level owns the scenery and the lighting for the tactical board.
@interface BreachDepot : NSObject <WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) BOOL usesStudyLighting;
@property(nonatomic, readonly) BOOL sentriesOnly;
- (void)updateEffectLight:(BreachEffectLight)light
                     camera:(simd_float3)camera orientation:(simd_quatf)orientation;
- (instancetype)initWithWorld:(id<WorldAssetV1>)world;
@property(nonatomic, readonly, copy) NSArray<NSString *> *escortArmor;
- (instancetype)initWithColdReturnMap:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage;
- (void)updateSector:(int)sector;
@end

// MARK: - Surfaces and fixtures shared with the lighting exporter

typedef NS_ENUM(int, DepotSurface) {
    DepotWall, DepotRail, DepotVoid, DepotCover, DepotOchre, DepotWhite,
    DepotCyan, DepotAmber, DepotRed, DepotGrate, DepotPaving, DepotCanal,
    DepotFoundry, DepotBrick, DepotHazard, DepotWater, DepotDeck, DepotCeramic,
    DepotCore, DepotLampCyan, DepotLampAmber, DepotPanelCyan, DepotPanelAmber,
    DepotStripCyan, DepotStripAmber, DepotSkirting, DepotSurfaceCount,
};

typedef void (^DepotBox)(DepotSurface, float, float, float, float, float, float);

static const float DepotPumpBayZ = -17.5f;
BOOL DepotSurfaceWearsAtEdges(DepotSurface surface);
NSArray<SCNMaterial *> *DepotSurfaceMaterials(NSDictionary *study);
void DepotFixtures(SCNNode *root, DepotBox box);
