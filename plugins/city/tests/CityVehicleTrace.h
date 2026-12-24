// Additional test-only nested observation around the exact vehicle step.
// Nothing here changes a car, signal, collision, physics operation or route.
#pragma once
static BOOL VehicleTraceEnabled;
static _Thread_local ColdFrame *VehicleTraceOwner;

typedef void (*VehicleVoidIMP)(id,SEL);
typedef void (*VehicleCarIMP)(id,SEL,HCar *);
typedef void (*VehicleGateIMP)(id,SEL,NSArray *,NSValue *,float);
typedef NSNumber *(*VehicleSignalIMP)(id,SEL,id<HCity>,float);
typedef NSDictionary *(*VehicleApproachIMP)(id,SEL,NSArray *,NSDictionary *,id<HCity>);
typedef HCarControls (*VehicleControlIMP)(id,SEL,float,simd_float2,HTrafficSnapshot,NSNumber *);
typedef void (*VehiclePhysicsIMP)(id,SEL,NSArray *,float,HPhysicsDriver *,HPhysicsStreet *,NSArray *,BOOL (^)(HCar *,HCarControls *));
typedef NSSet *(*VehicleParticipantsIMP)(id,SEL,NSArray *,HPhysicsStreet *);
typedef BOOL (*VehicleBarrierIMP)(id,SEL,NSSet *);
typedef void (*VehicleDelegateIMP)(id,SEL,id<SCNSceneRenderer>,NSTimeInterval);
typedef float (*VehicleSurfaceIMP)(id,SEL,simd_float2,NSNumber *);
typedef float (*VehiclePointIMP)(id,SEL,simd_float2);
typedef id (*VehicleTileIMP)(id,SEL,NSInteger,NSError **);
static VehicleVoidIMP vehicleAdvanceOriginal,vehicleStreamOriginal;
static VehicleCarIMP vehicleHeightOriginal;
static VehicleGateIMP vehicleGateOriginal;
static VehicleSignalIMP vehicleSignalOriginal;
static VehicleApproachIMP vehicleApproachOriginal;
static VehicleControlIMP vehicleControlOriginal;
static VehiclePhysicsIMP vehiclePhysicsOriginal;
static VehicleParticipantsIMP vehicleParticipantsOriginal;
static VehicleBarrierIMP vehicleBarrierOriginal;
static VehicleDelegateIMP vehiclePreOriginal,vehiclePostOriginal;
static VehicleSurfaceIMP vehicleSurfaceOriginal;
static VehiclePointIMP vehicleBedOriginal,vehicleGroundOriginal;
static VehicleTileIMP vehicleTileOriginal;

static void VehicleAdvance(id self,SEL cmd) {
    ColdFrame *f=VehicleTraceOwner;if(!f){vehicleAdvanceOriginal(self,cmd);return;}
    double start=CACurrentMediaTime();vehicleAdvanceOriginal(self,cmd);ColdRecord(&f->vehicle.advance,start,NO);
}
static void VehicleStream(id self,SEL cmd) {
    ColdFrame *f=VehicleTraceOwner;if(!f){vehicleStreamOriginal(self,cmd);return;}
    double start=CACurrentMediaTime();vehicleStreamOriginal(self,cmd);ColdRecord(&f->vehicle.stream,start,NO);
}
static void VehicleHeight(id self,SEL cmd,HCar *car) {
    ColdFrame *f=VehicleTraceOwner;if(!f){vehicleHeightOriginal(self,cmd,car);return;}
    double start=CACurrentMediaTime();vehicleHeightOriginal(self,cmd,car);ColdRecord(&f->vehicle.height,start,NO);
}
static void VehicleGate(id self,SEL cmd,NSArray *cars,NSValue *pedestrian,float dt) {
    ColdFrame *f=VehicleTraceOwner;if(!f){vehicleGateOriginal(self,cmd,cars,pedestrian,dt);return;}
    double start=CACurrentMediaTime();vehicleGateOriginal(self,cmd,cars,pedestrian,dt);ColdRecord(&f->vehicle.gates,start,NO);
}
static NSNumber *VehicleSignal(id self,SEL cmd,id<HCity> city,float time) {
    ColdFrame *f=VehicleTraceOwner;if(!f)return vehicleSignalOriginal(self,cmd,city,time);
    double start=CACurrentMediaTime();NSNumber *value=vehicleSignalOriginal(self,cmd,city,time);
    ColdRecord(&f->vehicle.signal,start,NO);return value;
}
static NSDictionary *VehicleApproach(id self,SEL cmd,NSArray *cars,NSDictionary *signals,id<HCity> city) {
    ColdFrame *f=VehicleTraceOwner;if(!f)return vehicleApproachOriginal(self,cmd,cars,signals,city);
    double start=CACurrentMediaTime();NSDictionary *value=vehicleApproachOriginal(self,cmd,cars,signals,city);
    ColdRecord(&f->vehicle.approach,start,NO);return value;
}
static HCarControls VehicleControl(id self,SEL cmd,float dt,simd_float2 player,HTrafficSnapshot traffic,NSNumber *approach) {
    ColdFrame *f=VehicleTraceOwner;if(!f)return vehicleControlOriginal(self,cmd,dt,player,traffic,approach);
    double start=CACurrentMediaTime();HCarControls value=vehicleControlOriginal(self,cmd,dt,player,traffic,approach);
    ColdRecord(&f->vehicle.control,start,NO);return value;
}
static void VehiclePhysics(id self,SEL cmd,NSArray *cars,float dt,HPhysicsDriver *driver,HPhysicsStreet *street,NSArray *gates,BOOL (^controls)(HCar *,HCarControls *)) {
    ColdFrame *f=VehicleTraceOwner;if(!f){vehiclePhysicsOriginal(self,cmd,cars,dt,driver,street,gates,controls);return;}
    double start=CACurrentMediaTime();vehiclePhysicsOriginal(self,cmd,cars,dt,driver,street,gates,controls);
    ColdRecord(&f->vehicle.physics,start,NO);
}
static NSSet *VehicleParticipants(id self,SEL cmd,NSArray *cars,HPhysicsStreet *street) {
    ColdFrame *f=VehicleTraceOwner;if(!f)return vehicleParticipantsOriginal(self,cmd,cars,street);
    double start=CACurrentMediaTime();NSSet *value=vehicleParticipantsOriginal(self,cmd,cars,street);
    ColdRecord(&f->vehicle.participants,start,NO);f->vehicle.participating+=(unsigned)value.count;return value;
}
static BOOL VehicleBarrier(id self,SEL cmd,NSSet *values) {
    ColdFrame *f=VehicleTraceOwner;if(!f)return vehicleBarrierOriginal(self,cmd,values);
    double start=CACurrentMediaTime();BOOL changed=vehicleBarrierOriginal(self,cmd,values);
    ColdRecord(&f->vehicle.barriers,start,NO);f->vehicle.barrierChanged+=changed;return changed;
}
static void VehiclePre(id self,SEL cmd,id<SCNSceneRenderer> renderer,NSTimeInterval time) {
    ColdFrame *f=VehicleTraceOwner;if(!f){vehiclePreOriginal(self,cmd,renderer,time);return;}
    double start=CACurrentMediaTime();vehiclePreOriginal(self,cmd,renderer,time);ColdRecord(&f->vehicle.pre,start,NO);
    f->vehicle.preFinished=CACurrentMediaTime();
}
static void VehiclePost(id self,SEL cmd,id<SCNSceneRenderer> renderer,NSTimeInterval time) {
    ColdFrame *f=VehicleTraceOwner;if(!f){vehiclePostOriginal(self,cmd,renderer,time);return;}
    double start=CACurrentMediaTime();
    if(f->vehicle.preFinished>0){
        ++f->vehicle.delegateGap.calls;f->vehicle.delegateGap.ms+=(start-f->vehicle.preFinished)*1000;
        f->vehicle.preFinished=0;
    }
    vehiclePostOriginal(self,cmd,renderer,time);ColdRecord(&f->vehicle.post,start,NO);
}
static float VehicleSurface(id self,SEL cmd,simd_float2 p,NSNumber *reference) {
    ColdFrame *f=VehicleTraceOwner;if(!f)return vehicleSurfaceOriginal(self,cmd,p,reference);
    double start=CACurrentMediaTime();float value=vehicleSurfaceOriginal(self,cmd,p,reference);
    ColdRecord(&f->vehicle.surface,start,NO);return value;
}
static float VehicleBed(id self,SEL cmd,simd_float2 p) {
    ColdFrame *f=VehicleTraceOwner;if(!f)return vehicleBedOriginal(self,cmd,p);
    double start=CACurrentMediaTime();float value=vehicleBedOriginal(self,cmd,p);ColdRecord(&f->vehicle.bed,start,NO);return value;
}
static float VehicleGround(id self,SEL cmd,simd_float2 p) {
    ColdFrame *f=VehicleTraceOwner;if(!f)return vehicleGroundOriginal(self,cmd,p);
    double start=CACurrentMediaTime();float value=vehicleGroundOriginal(self,cmd,p);ColdRecord(&f->vehicle.ground,start,NO);return value;
}
static id VehicleTile(id self,SEL cmd,NSInteger key,NSError **error) {
    ColdFrame *f=VehicleTraceOwner;if(!f)return vehicleTileOriginal(self,cmd,key,error);
    double start=CACurrentMediaTime();id value=vehicleTileOriginal(self,cmd,key,error);ColdRecord(&f->vehicle.tile,start,!value);return value;
}
#define VEHICLE_METHODS(X) \
 X(HWorld,"advanceTraffic",VehicleVoidIMP,vehicleAdvanceOriginal,VehicleAdvance) \
 X(HWorld,"updateTrafficStream",VehicleVoidIMP,vehicleStreamOriginal,VehicleStream) \
 X(HWorld,"updateRouteHeight:",VehicleCarIMP,vehicleHeightOriginal,VehicleHeight) \
 X(HGarageGate,"updateCars:pedestrian:dt:",VehicleGateIMP,vehicleGateOriginal,VehicleGate) \
 X(HCar,"signalLimitIn:time:",VehicleSignalIMP,vehicleSignalOriginal,VehicleSignal) \
 X(HCar,"trafficControls:player:traffic:approach:",VehicleControlIMP,vehicleControlOriginal,VehicleControl) \
 X(HCarPhysics,"step:dt:driver:street:gates:controls:",VehiclePhysicsIMP,vehiclePhysicsOriginal,VehiclePhysics) \
 X(HCarPhysics,"participants:street:",VehicleParticipantsIMP,vehicleParticipantsOriginal,VehicleParticipants) \
 X(HCarPhysics,"updateBarriers:",VehicleBarrierIMP,vehicleBarrierOriginal,VehicleBarrier) \
 X(HCarPhysics,"renderer:updateAtTime:",VehicleDelegateIMP,vehiclePreOriginal,VehiclePre) \
 X(HCarPhysics,"renderer:didSimulatePhysicsAtTime:",VehicleDelegateIMP,vehiclePostOriginal,VehiclePost) \
 X(LCCityMap,"surface:from:",VehicleSurfaceIMP,vehicleSurfaceOriginal,VehicleSurface) \
 X(LCCityMap,"trafficGround:",VehiclePointIMP,vehicleGroundOriginal,VehicleGround) \
 X(LCTerrainPlan,"bed:",VehiclePointIMP,vehicleBedOriginal,VehicleBed) \
 X(LCTerrainPlan,"tile:error:",VehicleTileIMP,vehicleTileOriginal,VehicleTile)
static void VehicleInstall(void) {
#define INSTALL(cls,selector,type,old,wrapper) do{Method m=class_getInstanceMethod(cls.class,sel_registerName(selector));NSCAssert(m,@"Missing vehicle profiling selector %s",selector);old=(type)method_setImplementation(m,(IMP)wrapper);}while(0);
    VEHICLE_METHODS(INSTALL)
#undef INSTALL
    Method m=class_getClassMethod(HCar.class,@selector(approachLimits:signals:gradeCity:));
    NSCAssert(m,@"Missing traffic approach profiling method");
    vehicleApproachOriginal=(VehicleApproachIMP)method_setImplementation(m,(IMP)VehicleApproach);
    VehicleTraceEnabled=YES;
}
static void VehicleRemove(void) {
    NSCAssert(!VehicleTraceOwner,@"Unfinished vehicle trace");
#define REMOVE(cls,selector,type,old,wrapper) do{Method m=class_getInstanceMethod(cls.class,sel_registerName(selector));NSCAssert(method_getImplementation(m)==(IMP)wrapper,@"Unexpected profiler method");method_setImplementation(m,(IMP)old);}while(0);
    VEHICLE_METHODS(REMOVE)
#undef REMOVE
    Method m=class_getClassMethod(HCar.class,@selector(approachLimits:signals:gradeCity:));
    NSCAssert(method_getImplementation(m)==(IMP)VehicleApproach,@"Unexpected approach profiler");
    method_setImplementation(m,(IMP)vehicleApproachOriginal);
    VehicleTraceEnabled=NO;
}
#undef VEHICLE_METHODS

#define VEHICLE_COUNTERS(X) X(advance) X(stream) X(height) X(gates) X(signal) X(approach) X(control) X(physics) X(participants) X(barriers) X(pre) X(post) X(delegateGap) X(surface) X(ground) X(bed) X(tile) X(blocks)
static void VehiclePrint(const char *route,int tour,ColdFrame *rows,int frames,int warmup) {
    printf("VEHICLE HEADER tour=%d route=%s columns=frame,x,z,cars,vehicle_ms,participating,barrier_changed");
#define HEADER(name) printf(",%s_n,%s_ms",#name,#name);
    VEHICLE_COUNTERS(HEADER)
#undef HEADER
    printf("\n");
    for(int i=0;i<frames+warmup;i++){
        ColdFrame *f=&rows[i];VehicleStages *v=&f->vehicle;
        printf("VEHICLE ROW %d,%s,%d,%.4f,%.4f,%lu,%.4f,%u,%u",tour,route,f->index,
            f->position.x,f->position.y,(unsigned long)f->cars,f->vehicles.ms,v->participating,v->barrierChanged);
#define ROW(name) printf(",%u,%.4f",v->name.calls,v->name.ms);
        VEHICLE_COUNTERS(ROW)
#undef ROW
        printf("\n");
    }
    fflush(stdout);
}
#undef VEHICLE_COUNTERS
