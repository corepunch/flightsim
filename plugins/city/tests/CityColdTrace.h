// Test-only observation of the actual simulation. No route or actor edits.
// Inclusive timings overlap (world population includes walk/parking;
// path contains search and geometry; geometry contains clearance proofs).
#pragma once
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

typedef struct { unsigned calls,failed; double ms; } ColdCounter;
typedef struct {
    ColdCounter advance,stream,height,gates,signal,approach,control,physics,participants,barriers,
        pre,post,delegateGap,surface,ground,bed,tile,blocks;
    double preFinished;unsigned participating,barrierChanged;
} VehicleStages;
typedef struct {
    int index;simd_float2 position;double sim;
    NSUInteger people,cars;
    ColdCounter worldPopulate,parking,vehicles,peopleStep,walkPopulate,neighborhood,path,search,geometry;
    unsigned laneGeometry,centerGeometry,proof,proofFailed,proofBlocks,pathPoints;
    VehicleStages vehicle;
} ColdFrame;
static _Thread_local ColdFrame *ColdActive;
static _Thread_local unsigned ColdProofDepth;
static void ColdRecord(ColdCounter *c,double start,BOOL failed) {
    ++c->calls;c->failed+=failed;c->ms+=(CACurrentMediaTime()-start)*1000;
}
#import "CityVehicleTrace.h"

typedef void (*ColdBoolIMP)(id,SEL,BOOL);
typedef void (*ColdFloatIMP)(id,SEL,float);
typedef void (*ColdVehicleIMP)(id,SEL,HarborInput,NSString *,float);
typedef void (*ColdWalkIMP)(id,SEL,NSMutableArray *,simd_float2,BOOL,float);
typedef NSData *(*ColdNeighborhoodIMP)(id,SEL,simd_float2);
typedef NSArray *(*ColdPathIMP)(id,SEL,int,int,NSMutableDictionary *,NSMutableDictionary *,simd_int2);
typedef BOOL (*ColdSearchIMP)(id,SEL,int,int,simd_int2);
typedef NSArray *(*ColdGeometryIMP)(id,SEL,int,int,NSMutableDictionary *,NSMutableDictionary *,BOOL);
typedef BOOL (*ColdProofIMP)(id,SEL,simd_float2,simd_float2);
typedef BOOL (*ColdBlockIMP)(id,SEL,simd_float2,float,float,NSNumber *);
static ColdBoolIMP oldWorldPopulate,oldParking;
static ColdFloatIMP oldPeopleStep;
static ColdVehicleIMP oldVehicles;
static ColdWalkIMP oldWalkPopulate;
static ColdNeighborhoodIMP oldNeighborhood;
static ColdPathIMP oldPath;
static ColdSearchIMP oldSearch;
static ColdGeometryIMP oldGeometry;
static ColdProofIMP oldProof;
static ColdBlockIMP oldBlocks;

static void ColdWorldPopulate(id self,SEL cmd,BOOL initial) {
    ColdFrame *f=ColdActive;if(!f){oldWorldPopulate(self,cmd,initial);return;}
    double start=CACurrentMediaTime();oldWorldPopulate(self,cmd,initial);ColdRecord(&f->worldPopulate,start,NO);
}
static void ColdParking(id self,SEL cmd,BOOL initial) {
    ColdFrame *f=ColdActive;if(!f){oldParking(self,cmd,initial);return;}
    double start=CACurrentMediaTime();oldParking(self,cmd,initial);ColdRecord(&f->parking,start,NO);
}
static void ColdVehicles(id self,SEL cmd,HarborInput input,NSString *driver,float dt) {
    ColdFrame *f=ColdActive;if(!f){oldVehicles(self,cmd,input,driver,dt);return;}
    double start=CACurrentMediaTime();if(VehicleTraceEnabled)VehicleTraceOwner=f;
    oldVehicles(self,cmd,input,driver,dt);VehicleTraceOwner=NULL;ColdRecord(&f->vehicles,start,NO);
}
static void ColdPeopleStep(id self,SEL cmd,float dt) {
    ColdFrame *f=ColdActive;if(!f){oldPeopleStep(self,cmd,dt);return;}
    double start=CACurrentMediaTime();oldPeopleStep(self,cmd,dt);ColdRecord(&f->peopleStep,start,NO);
}
static void ColdWalkPopulate(id self,SEL cmd,NSMutableArray *people,simd_float2 point,BOOL initial,float t) {
    ColdFrame *f=ColdActive;if(!f){oldWalkPopulate(self,cmd,people,point,initial,t);return;}
    double start=CACurrentMediaTime();oldWalkPopulate(self,cmd,people,point,initial,t);ColdRecord(&f->walkPopulate,start,NO);
}
static NSData *ColdNeighborhood(id self,SEL cmd,simd_float2 focus) {
    ColdFrame *f=ColdActive;if(!f)return oldNeighborhood(self,cmd,focus);
    double start=CACurrentMediaTime();NSData *data=oldNeighborhood(self,cmd,focus);
    ColdRecord(&f->neighborhood,start,!data);return data;
}
static NSArray *ColdPath(id self,SEL cmd,int from,int goal,NSMutableDictionary *gates,NSMutableDictionary *nodes,simd_int2 avoid) {
    ColdFrame *f=ColdActive;if(!f)return oldPath(self,cmd,from,goal,gates,nodes,avoid);
    double start=CACurrentMediaTime();NSArray *path=oldPath(self,cmd,from,goal,gates,nodes,avoid);
    ColdRecord(&f->path,start,!path);f->pathPoints+=(unsigned)path.count;return path;
}
static BOOL ColdSearch(id self,SEL cmd,int from,int goal,simd_int2 avoid) {
    ColdFrame *f=ColdActive;if(!f)return oldSearch(self,cmd,from,goal,avoid);
    double start=CACurrentMediaTime();BOOL ok=oldSearch(self,cmd,from,goal,avoid);ColdRecord(&f->search,start,!ok);return ok;
}
static NSArray *ColdGeometry(id self,SEL cmd,int from,int goal,NSMutableDictionary *gates,NSMutableDictionary *nodes,BOOL lanes) {
    ColdFrame *f=ColdActive;if(!f)return oldGeometry(self,cmd,from,goal,gates,nodes,lanes);
    double start=CACurrentMediaTime();NSArray *path=oldGeometry(self,cmd,from,goal,gates,nodes,lanes);
    ColdRecord(&f->geometry,start,!path);if(lanes)++f->laneGeometry;else ++f->centerGeometry;return path;
}
static BOOL ColdProof(id self,SEL cmd,simd_float2 a,simd_float2 b) {
    ColdFrame *f=ColdActive;if(!f)return oldProof(self,cmd,a,b);
    ++f->proof;++ColdProofDepth;
    BOOL ok=oldProof(self,cmd,a,b);
    --ColdProofDepth;f->proofFailed+=!ok;return ok;
}
static BOOL ColdBlocks(id self,SEL cmd,simd_float2 p,float radius,float altitude,NSNumber *height) {
    if(ColdActive&&ColdProofDepth)++ColdActive->proofBlocks;
    ColdFrame *f=VehicleTraceOwner;if(!f)return oldBlocks(self,cmd,p,radius,altitude,height);
    double start=CACurrentMediaTime();BOOL result=oldBlocks(self,cmd,p,radius,altitude,height);
    ColdRecord(&f->vehicle.blocks,start,NO);return result;
}
// The review process explicitly installs and removes only these typed
// wrappers. Worker threads never see an active frame; no per-call log.
#define COLD_METHODS(X) \
 X(HWorld,"populate:",ColdBoolIMP,oldWorldPopulate,ColdWorldPopulate) \
 X(HWorld,"populateParking:",ColdBoolIMP,oldParking,ColdParking) \
 X(HWorld,"stepVehicles:driver:dt:",ColdVehicleIMP,oldVehicles,ColdVehicles) \
 X(HWorld,"updatePeople:",ColdFloatIMP,oldPeopleStep,ColdPeopleStep) \
 X(HWalkNetwork,"populate:near:initial:time:",ColdWalkIMP,oldWalkPopulate,ColdWalkPopulate) \
 X(HWalkNetwork,"distancesToNeighborhood:",ColdNeighborhoodIMP,oldNeighborhood,ColdNeighborhood) \
 X(HWalkNetwork,"path:to:gates:nodesAt:avoid:",ColdPathIMP,oldPath,ColdPath) \
 X(HWalkNetwork,"searchFrom:to:avoid:",ColdSearchIMP,oldSearch,ColdSearch) \
 X(HWalkNetwork,"geometryFrom:to:gates:nodesAt:lanes:",ColdGeometryIMP,oldGeometry,ColdGeometry) \
 X(HWalkNetwork,"verifiedWalkFrom:to:",ColdProofIMP,oldProof,ColdProof) \
 X(LCCityMap,"blocks:radius:altitude:travelHeight:",ColdBlockIMP,oldBlocks,ColdBlocks)
static void ColdInstall(void) {
#define INSTALL(cls,selector,type,old,wrapper) do{Method m=class_getInstanceMethod(cls.class,sel_registerName(selector));NSCAssert(m,@"Missing profiling selector %s",selector);old=(type)method_setImplementation(m,(IMP)wrapper);}while(0);
    COLD_METHODS(INSTALL)
#undef INSTALL
}
static void ColdRemove(void) {
    NSCAssert(!ColdActive&&!ColdProofDepth,@"Unfinished trace");
#define REMOVE(cls,selector,type,old,wrapper) do{Method m=class_getInstanceMethod(cls.class,sel_registerName(selector));NSCAssert(method_getImplementation(m)==(IMP)wrapper,@"Unexpected profiler method");method_setImplementation(m,(IMP)old);}while(0);
    COLD_METHODS(REMOVE)
#undef REMOVE
}
#undef COLD_METHODS

static void ColdPrint(const char *route,int tour,ColdFrame *rows,int frames,int warmup) {
    // All 90 actual frame counters, emitted AFTER the measured route (not
    // inside simulation timing). Keep the line format machine-readable.
    printf("COLD HEADER tour=%d route=%s frames=%d warmup=%d columns=frame,x,z,people,cars,sim,world_n,world_ms,park_n,park_ms,vehicles_ms,people_ms,walk_n,walk_ms,reach_n,reach_ms,path_n,path_fail,path_ms,search_n,search_fail,search_ms,geometry_n,geometry_fail,geometry_ms,lane_n,center_n,proof_n,proof_fail,proof_blocks,path_points\n",tour,route,frames,warmup);
    for(int i=0;i<frames+warmup;i++){
        ColdFrame *f=&rows[i];NSCAssert(f->index==i-warmup,@"Missing frame");
        printf("COLD ROW %d,%s,%d,%.4f,%.4f,%lu,%lu,%.4f,%u,%.4f,%u,%.4f,%.4f,%.4f,%u,%.4f,%u,%.4f,%u,%u,%.4f,%u,%u,%.4f,%u,%u,%.4f,%u,%u,%u,%u,%u,%u\n",
            tour,route,f->index,f->position.x,f->position.y,(unsigned long)f->people,(unsigned long)f->cars,f->sim,
            f->worldPopulate.calls,f->worldPopulate.ms,f->parking.calls,f->parking.ms,f->vehicles.ms,f->peopleStep.ms,
            f->walkPopulate.calls,f->walkPopulate.ms,f->neighborhood.calls,f->neighborhood.ms,
            f->path.calls,f->path.failed,f->path.ms,f->search.calls,f->search.failed,f->search.ms,
            f->geometry.calls,f->geometry.failed,f->geometry.ms,f->laneGeometry,f->centerGeometry,
            f->proof,f->proofFailed,f->proofBlocks,f->pathPoints);
    }
    fflush(stdout);
}
