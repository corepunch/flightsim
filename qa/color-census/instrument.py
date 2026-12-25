"""One-time QA annotation. It never changes an attribute or guesses semantics from data."""
from pathlib import Path
import sys
from collections import defaultdict
root=Path(sys.argv[1])
changes=defaultdict(list)
def replace(path,a,b,count=1):
    p=root/path;t=p.read_text();assert t.count(a)==count,(path,a,t.count(a));p.write_text(t.replace(a,b))
h='plugins/buildings/src/LCBuilding.h';m='plugins/buildings/src/LCMesh.m'
probe='''typedef NS_ENUM(unsigned, LCCensusKind) { LCCensusScalar, LCCensusPaintAO, LCCensusRoofFinish, LCCensusRGBPaint, LCCensusRoadProfile, LCCensusWalkMetrics, LCCensusRepairSize, LCCensusBorderInherited, LCCensusOther, LCCensusCount };
typedef struct { uint32_t v[LCCensusCount], nonUnitScalar; } LCCensusRecord;
FOUNDATION_EXPORT NSData * _Nullable LCCensusGet(id object);
FOUNDATION_EXPORT void LCCensusAttach(id object,NSData * _Nullable stamp);
'''
replace(h,'@interface LCMeshBatch : NSObject',probe+'\n@interface LCMeshBatch : NSObject')
decl='- (uint32_t)vertex:(vector_float3)p normal:(vector_float3)n uv:(vector_float2)uv color:(vector_float4)color'
replace(h,decl+';',decl+';\n'+decl+' census:(LCCensusKind)kind;')
replace(m,'@implementation LCMeshBatch {','''#import <objc/runtime.h>
static char LCColorCensusKey;
NSData *LCCensusGet(id o) {return objc_getAssociatedObject(o,&LCColorCensusKey);}
void LCCensusAttach(id o, NSData *s){if(o&&s)objc_setAssociatedObject(o,&LCColorCensusKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
@implementation LCMeshBatch {
    LCCensusRecord _census;''')
replace(m,decl+' {',decl+' { return [self vertex:p normal:n uv:uv color:color census:LCCensusOther]; }\n'+decl+' census:(LCCensusKind)kind {\n    NSCAssert(kind<LCCensusCount,@"owner census out of range"); ++_census.v[kind];\n    if(kind==LCCensusScalar&&(!isfinite(color.x)||color.x<0||color.x>1))++_census.nonUnitScalar;')
replace(m,'color:(vector_float4){light, light, light, 1}];','color:(vector_float4){light, light, light, 1} census:LCCensusScalar];')
replace(m,'return [[LCMesh alloc] initWithVertices:_vertices colors:_colors groups:groups];','LCMesh *mesh=[[LCMesh alloc] initWithVertices:_vertices colors:_colors groups:groups];\n    LCCensusAttach(mesh,[NSData dataWithBytes:&_census length:sizeof(_census)]);return mesh;')
scene='plugins/buildings/scene-kit/LCSceneMesh.m';replace(scene,'return [LCSceneMeshSources(mesh.vertices) arrayByAddingObject:color];','LCCensusAttach(color,LCCensusGet(mesh));\n    return [LCSceneMeshSources(mesh.vertices) arrayByAddingObject:color];')
replace('plugins/buildings/src/LCWallMesh.m','uv:origin + uv * size color:color];','uv:origin + uv * size color:color census:paint?LCCensusPaintAO:LCCensusScalar];')
replace('plugins/buildings/src/LCWindowRepair.m','color:LC4(color.x,color.y,color.z,1)];','color:LC4(color.x,color.y,color.z,1) census:LCCensusRGBPaint];')
roof='plugins/buildings/src/LCRoof.m'
# Branch design, not numeric equality. Deck accepts two different contracts and some calls supply a finish-selector alpha.
replace(roof,'vector_float4 color, BOOL under) {','vector_float4 color, BOOL under, LCCensusKind kind) {')
replace(roof,'normal:normal uv:uv color:color];','normal:normal uv:uv color:color census:kind];')
for args,k,n in [('roofSlot,white,NO','LCCensusScalar',1),('4,color,NO','plan.roofDetails?LCCensusRoofFinish:LCCensusScalar',1),('7,concrete,NO','LCCensusScalar',2),('(vector_float4){.64f,.64f,.64f,1},YES','LCCensusScalar',1)]:
    replace(roof,args+');',args+','+k+');',n)
replace(roof,'color:gable || home ? white : color];','color:gable || home ? white : color census:gable||home||!plan.roofDetails?LCCensusScalar:LCCensusRoofFinish];')
c='plugins/city/src/'
replace(c+'RoadDetails.m','uv:corner.uv color:color];','uv:corner.uv color:color census:LCRoadStampIsRepair(stamp.slot)?LCCensusRepairSize:LCCensusScalar];')
replace(c+'CityHorizon.m','uv:uv color:color];','uv:uv color:color census:LCCensusBorderInherited];')
replace(c+'TerrainPlan.m','color:(simd_float4){light,lawn,verge,uv.x}];','color:(simd_float4){light,lawn,verge,uv.x} census:LCCensusWalkMetrics];')
replace(c+'TerrainPlan.m','color:(simd_float4){light,profile,light,1}];','color:(simd_float4){light,profile,light,1} census:LCCensusRoadProfile];')
replace(c+'CityMap.m','uv:uv color:light];','uv:uv color:light census:LCCensusOther];',3)
replace(c+'CityMap.m','color:(simd_float4){1,5,5,station}];','color:(simd_float4){1,5,5,station} census:LCCensusWalkMetrics];')
replace(c+'CityMap.m','color:(simd_float4){bridge.layer==RoadTunnel ? .42f : 1,bridge.lanes,bridge.layer==RoadTunnel ? .42f : 1,1}];','color:(simd_float4){bridge.layer==RoadTunnel ? .42f : 1,bridge.lanes,bridge.layer==RoadTunnel ? .42f : 1,1} census:LCCensusRoadProfile];')
p='plugins/city/tests/StreamingWindowReview.m';mark='static void Snapshot(LCCityScenery *scenery,const char *label){@autoreleasepool{'
replace(p,mark,(Path(__file__).parent/'ColorCensus.inc').read_text()+'\n'+mark+'\n    SnapshotColor(scenery,label);')
