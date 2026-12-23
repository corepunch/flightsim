#import "Review.h"

static NSUInteger CheckSign(LCCityMap *city,LCWayfinding *board,NSDictionary *row) {
    simd_float3 center=board.center;simd_float2 along=board.travel,right={-along.y,along.x};
    ReviewRequire(board!=nil,@"Invalid highway sign");
    LCMeshBatch *batch=[LCMeshBatch new];[board draw:batch]; LCMesh *mesh=batch.mesh;
    BOOL letters=NO,metal=NO,face=NO;NSUInteger triangles=0;
    const float *points=mesh.vertices.bytes;
    for(LCMeshGroup *g in mesh.groups){
        triangles+=g.indices.length/(3*sizeof(uint32_t));
        metal|=g.slot==11;face|=g.slot==39||g.slot==50||g.slot==38;
        if(g.slot!=LCMeshLetters)continue;
        letters=YES;const uint32_t *idx=g.indices.bytes;
        for(NSUInteger i=0;i<g.indices.length/sizeof(*idx);i++){
            const float *v=points+idx[i]*(LCMeshStride/sizeof(float));
            ReviewRequire(simd_dot((simd_float2){v[3],v[5]},along)<-.97f,@"Sign glyph faces away from the approaching driver");
        }
    }
    ReviewRequire(letters && metal && face,@"Missing printed face or actual metal support");
    [board solids:^(LCTransportSolid s){
        float y=(s.bottom+s.top)/2;
        ReviewRequire([city blocks:s.center radius:.02f altitude:y travelHeight:nil],@"Visible sign solid not indexed for collision");
        if(s.bottom<center.y+5.8f)ReviewRequire(fabsf(simd_dot(s.center-LCXZ(center),right))-s.halfAcross>=board.width/2-1.001f,@"Sign obstruction inside the driving lane");
    }];
    // Maximum width car center lanes are well inside supports. Camera can
    // travel straight underneath a gantry at genuine driver-eye height.
    ReviewRequire(![city blocks:LCXZ(center) radius:1.f altitude:-INFINITY travelHeight:@(center.y)],@"Highway board blocks a car");
    if([row[@"kind"] isEqualToString:@"gantry"]){
        float scale=[city cameraScale:center-(simd_float3){along.x*5,-1.7f,along.y*5} boom:(simd_float3){along.x*10,0,along.y*10}];
        ReviewRequire(scale>.98f,@"Gantry cuts through driver camera");
    }
    simd_int2 ij=[city cell:LCXZ(center)];LCMesh *stream=[city bridgeGeometry:LCSurveyGridKey(city.grid,ij.x,ij.y)];
    BOOL printed=NO;for(LCMeshGroup *group in stream.groups)printed|=group.slot==LCMeshLetters;
    ReviewRequire(printed,@"Cooked sign absent from streamed city mesh");
    return triangles;
}
int main(int argc,const char *argv[]){ @autoreleasepool {
    if(argc!=2)return 2;
    NSURL *directory=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    LCCityMap *city=(LCCityMap*)ReviewWorld(directory).city;
    NSDictionary *layout=LCReadCityJSON(directory,@"layout.json",NULL),*art=layout[@"transportWayfinding"];
    NSUInteger boards=0,triangles=0,markCount=0;
    for(NSDictionary *row in art[@"boards"]){LCWayfinding *board=[LCWayfinding read:row];triangles+=CheckSign(city,board,row);++boards;}
    for(id row in art[@"markings"]){
        NSData *data=LCWayfindingPaintRead(row);ReviewRequire(data!=nil,@"Missing lane paint");
        const LCCityTriangle *faces=data.bytes;
        for(NSUInteger i=0;i<data.length/sizeof(*faces);++i){
            LCCityTriangle f=faces[i];
            for(int j=0;j<3;j++){
                simd_float3 p=(simd_float3[]){f.a,f.b,f.c}[j];NSNumber *y=[city deck:LCXZ(p)];
                ReviewRequire(y && fabsf(p.y-y.floatValue-.021f)<.035f,@"Lane paint not on actual deck");
            }
        }
        markCount+=data.length/sizeof(*faces);
    }
    ReviewRequire(boards>=10 && triangles<5500 && markCount>40 && markCount<300,@"Wayfinding missing or outside mesh budget");
    printf("PASS highway wayfinding: %lu boards, %lu sign triangles, %lu clipped paint triangles; actual deck contact, clear lanes, sign collision, text orientation and streamed cells.\n",(unsigned long)boards,(unsigned long)triangles,(unsigned long)markCount);
} return 0;}
