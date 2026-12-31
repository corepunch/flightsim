#pragma once
#import "../cgame/Harbor.h"
#import "../../../plugins/city/src/City.h"
#import "../../../plugins/city-authoring/render/CityRender.h"
#import "../../../plugins/buildings/scene-kit/LCScene.h"
#import "../../../sources/world/World.h"

// Variadic so vector and rectangle literals work in the expression.
#define HCheck(...) NSCAssert((__VA_ARGS__), @"Failed: %s", #__VA_ARGS__)

HWorld *HTestWorld(void);
NSURL *HTestMapDirectory(void);
HSurvey *HTestSurvey(void);
LCCityMap *HTestCity(void);

void HCheckDistrict(void);
void HCheckTerrainFrames(void);
void HCheckGeometry(void);
void HCheckBuildings(void);
void HCheckGroundCourses(LCCityMap *city);
void HCheckPlacement(void);
void HCheckInteriors(void);
void HCheckPlaythrough(void);
void HCheckCheckpoints(void);
void HCheckCheckpointWorld(void);
void HCheckPedestrians(void);
void HCheckPedestrianTraffic(void);
void HCheckPedestrianTrafficWorld(void);
void HCheckPlayer(void);
void HCheckCharacterActions(void);
void HCheckCharacterAnimationCore(void);
void HCheckCharacterAnimation(void);
void HCheckFootwork(void);
void HCheckPlayerGrade(void);
void HCheckCivilianVehicles(void);
void HCheckTraffic(int shard, int count);

// MARK: - Reviews
typedef struct { uint64_t physical, live, allocated; } HReviewMemory;
// Sample the process without opening a Metal device or walking the scene.
HReviewMemory HReviewProcessMemory(void);
// Hold one native full-city memory slot until process exit, including when
// independent test runners or direct review executables overlap.
void HTestAcquireReviewSlot(void);
HRenderer *HTestRendererWithScene(HWorld *world, WorldScene **scene);
// An evidence-only presentation of an existing live simulation session
// shares its already validated character library instead of reopening it.
HRenderer *HTestSessionRenderer(HSession *session);
static inline HRenderer *HTestRenderer(HWorld *world) { return HTestRendererWithScene(world,NULL); }
typedef struct { NSInteger body, trim, wheels, sections, moving; } HVehicleBudget;
enum { HNearTarget = 1000, HFarTarget = 800, HSectionLimit = 16 };
HVehicleBudget HMeasureVehicle(SCNNode *root, NSInteger trim);

void HAuditFacadeIdentity(NSString *label,LCCityMap *city,SCNRenderer *renderer,NSURL *directory,CGSize size);
