// Diagnostic-only branch; never required by shipping game sources.
#pragma once
#import <QuartzCore/QuartzCore.h>
enum HVehicleStage { PTotal,PReconcile,PControls,PInit,PRemove,PPlace,PStop,PBarriers,PFlush,PRender,PPre,PPost,PPublish,PCount };
typedef struct { double ms[PCount]; unsigned n[PCount]; } HVehicleTrace;
extern _Thread_local HVehicleTrace *HMeasuredStep;
static inline double HTraceStamp(void){ return HMeasuredStep ? CACurrentMediaTime() : 0; }
static inline void HTraceAdd(int stage,double start){ if(HMeasuredStep){++HMeasuredStep->n[stage];HMeasuredStep->ms[stage]+=(CACurrentMediaTime()-start)*1000;} }
