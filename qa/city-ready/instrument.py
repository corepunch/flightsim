from pathlib import Path
src=Path('plugins/city/tests/StreamingWindowReview.m')
s=src.read_text()
a='static void Snapshot(LCCityScenery *scenery,const char *label){@autoreleasepool{'
helpers=r'''
// Optional, non-materializing observations of the actual completed job
// owners. They do not call the accessor that would inflate compressed bytes.
@protocol ReadyMeasure
+ (id<ReadyMeasure>)prepareIfUseful:(LCMesh*)mesh;
- (LCMesh*)materialize;
- (NSUInteger)storedBytes;
- (NSUInteger)expandedBytes;
@end
static NSUInteger Total(LCMesh *m){
    NSUInteger n=m.vertices.length+m.colors.length;for(LCMeshGroup *g in m.groups)n+=g.indices.length;return n;
}
static void ReadyLedger(LCCityScenery *s,const char*phase){
    NSDictionary *jobs=[s valueForKey:@"streetJobs"];
    NSUInteger finished=0,raw=0,held=0,encoded=0,meshes=0;
    for(NSOperation*j in jobs.allValues)if(j.finished&&!j.cancelled){
        ++finished;LCMesh*m=[j valueForKey:@"mesh"];NSUInteger expanded=Total(m);
        id<ReadyMeasure> t=nil;if([j respondsToSelector:@selector(transfer)])t=[j valueForKey:@"transfer"];
        CHECK(!(m&&t));if(t){expanded=t.expandedBytes;held+=t.storedBytes;++encoded;}else held+=expanded;
        raw+=expanded;meshes+=expanded!=0;
    }
    printf("ready_payload phase=%s jobs=%lu finished=%lu nonempty=%lu encoded=%lu raw=%lu held=%lu\n",phase,jobs.count,finished,meshes,encoded,raw,held);
}
static void CellRoundTrips(LCCityMap*city){
    Class<ReadyMeasure>C=(Class<ReadyMeasure>)NSClassFromString(@"LCPreparedMesh");CHECK(C!=Nil);
    NSUInteger keys=0,nonnull=0,encoded=0,verts=0,groups=0,triangles=0,raw=0,total=0;
    for(NSInteger x=0;x<city.grid.columns;x++)for(NSInteger z=0;z<city.grid.rows;z++)for(int detail=0;detail<=1;detail++)@autoreleasepool{
        ++keys;NSInteger key=LCSurveyGridKey(city.grid,x,z);NSError*e=nil;LCMesh*m=[city terrainMesh:key detail:detail error:&e];CHECK(!e);
        if(!m)continue;++nonnull;verts+=m.vertices.length/LCMeshStride;groups+=m.groups.count;for(LCMeshGroup*g in m.groups)triangles+=g.indices.length/(3*sizeof(uint32_t));
        NSUInteger orig=Total(m);id<ReadyMeasure>p=[C prepareIfUseful:m];raw+=orig;
        if(!p){total+=orig;continue;}else total+=p.storedBytes;
        ++encoded;CHECK(p.expandedBytes==orig&&p.storedBytes*4<=orig*3);LCMesh*n=[p materialize];
        CHECK(n&&[m.vertices isEqualToData:n.vertices]&&[m.colors isEqualToData:n.colors]&&m.groups.count==n.groups.count);
        for(NSUInteger i=0;i<n.groups.count;i++){LCMeshGroup*a=m.groups[i],*b=n.groups[i];CHECK(a.slot==b.slot&&[a.indices isEqualToData:b.indices]);}
    }
    printf("all_cells keys=%lu meshes=%lu packed=%lu vertices=%lu elements=%lu triangles=%lu raw=%lu held=%lu\n",keys,nonnull,encoded,verts,groups,triangles,raw,total);
    CHECK(keys==800&&encoded>0&&nonnull>=400&&verts>1000000&&triangles>1000000&&total<raw*.70);
}
'''
assert s.count(a)==1;s=s.replace(a,helpers+a+'\n    ReadyLedger(scenery,label);')
needle='    // Verify every map centre matches the original visual policy (edge clips too).'
assert s.count(needle)==1;s=s.replace(needle,'    if(getenv("MESH_ALL_CELLS")){CellRoundTrips(city);return 0;}\n'+needle)
src.write_text(s)
src=Path('plugins/city/render/CityMapRenderer.m');s=src.read_text()
a='- (LCMesh *)takeStreet:(NSInteger)key detail:(BOOL)detail {'
assert s.count(a)==1
orig='- (LCMesh *)uncountedStreet:(NSInteger)key detail:(BOOL)detail {'
s=s.replace(a,orig)
anchor=s.index('\n}',s.index(orig))+2
addition=r'''
- (LCMesh *)takeStreet:(NSInteger)key detail:(BOOL)detail {
    NSOperation *pending=_streetJobs[@(2*key+detail)];
    BOOL already=pending&&pending.finished;
    uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    LCMesh *result=[self uncountedStreet:key detail:detail];
    uint64_t dt=clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start;
    if(already)fprintf(stdout,"adopt_ready key=%ld detail=%d ns=%llu\n",(long)key,detail,(unsigned long long)dt);
    return result;
}
'''
s=s[:anchor]+addition+s[anchor:];src.write_text('#include <time.h>\n'+s)

