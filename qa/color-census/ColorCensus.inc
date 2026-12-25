// Counts CPU attribute backing, not Metal allocation or process memory. Packet semantics
// come from exact producer calls. The reducer keys by pointer + length and verifies
// matching evidence for repeated views; retained copies at separate addresses count.
static void CensusRecord(NSMutableDictionary *owners,NSData *data,NSData *stamp) {
    if(!data.length)return;
    const struct { uintptr_t start; NSUInteger length; } key={(uintptr_t)data.bytes,data.length};
    NSData *k=[NSData dataWithBytes:&key length:sizeof(key)];
    NSData *unknown=NSData.data,*old=owners[k];
    if(old.length&&stamp.length)CHECK([old isEqualToData:stamp]);
    if(stamp.length||!old)owners[k]=stamp?:unknown;
}
static void CensusGeometry(SCNGeometry *g,NSMutableSet *seen,NSMutableDictionary *owners,NSMutableSet *unclassifiedSources){
    if(!g)return;NSValue *gid=[NSValue valueWithNonretainedObject:g];if([seen containsObject:gid])return;[seen addObject:gid];
    for(SCNGeometrySource *s in [g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor]){
        NSData *stamp=LCCensusGet(s);
        if(!stamp.length){[unclassifiedSources addObject:[NSValue valueWithNonretainedObject:s]];continue;}
        CHECK(s.componentsPerVector==4&&s.bytesPerComponent==4&&s.dataStride==16&&s.dataOffset==0&&s.data.length==s.vectorCount*16);
        CensusRecord(owners,s.data,stamp);
    }
    for(SCNLevelOfDetail *lod in g.levelsOfDetail)CensusGeometry(lod.geometry,seen,owners,unclassifiedSources);
}
static void CensusTree(SCNNode *n,NSMutableSet *seen,NSMutableDictionary *owners,NSMutableSet *unclassifiedSources){
    CensusGeometry(n.geometry,seen,owners,unclassifiedSources);for(SCNNode *c in n.childNodes)CensusTree(c,seen,owners,unclassifiedSources);
}
static void CensusSummary(NSDictionary *owners,const char *phase,const char *scope) {
    uint64_t bytes=0,unknown=0,onlyScalar=0,mixedScalar=0,outside=0,count[LCCensusCount]={0};
    NSUInteger packets=0;
    for(NSData *k in owners){
        const struct {uintptr_t start;NSUInteger length;} *key=k.bytes;
        bytes+=key->length;NSData *d=owners[k];
        if(!d.length){unknown+=key->length;continue;}
        CHECK(d.length==sizeof(LCCensusRecord));const LCCensusRecord *s=d.bytes;
        NSUInteger n=0;for(unsigned i=0;i<LCCensusCount;i++){n+=s->v[i];count[i]+=s->v[i];}
        CHECK(n*16==key->length);++packets;outside+=s->nonUnitScalar;
        if(n==s->v[LCCensusScalar]&&!s->nonUnitScalar)onlyScalar+=key->length;
        else mixedScalar+=s->v[LCCensusScalar]*16;
    }
    printf("color_semantic phase=%s scope=%s unique=%lu tagged=%lu backing=%llu outside_mesh_api_bytes=%llu pure_unit_scalar_packet_bytes=%llu scalar_in_other_packets_bytes=%llu scalar_outside_unit_rows=%llu",phase,scope,(unsigned long)owners.count,(unsigned long)packets,(unsigned long long)bytes,(unsigned long long)unknown,(unsigned long long)onlyScalar,(unsigned long long)mixedScalar,(unsigned long long)outside);
    const char *names[]={"scalar","paint_AO","roof_finish","paint_RGB","road_profile","walk_metrics","repair_metres","horizon_inherited","other"};
    for(unsigned i=0;i<LCCensusCount;i++)printf(" %s_rows=%llu",names[i],(unsigned long long)count[i]);puts("");
}
static void SnapshotColor(LCCityScenery *s,const char *phase) {
    NSMutableDictionary *ready=[NSMutableDictionary dictionary],*mounted=[NSMutableDictionary dictionary];
    NSDictionary *jobs=[s valueForKey:@"streetJobs"];
    for(NSOperation*j in jobs.allValues)if(j.finished&&!j.cancelled){
        LCMesh*m=[j valueForKey:@"mesh"];if(m)CensusRecord(ready,m.colors,LCCensusGet(m));
    }
    NSMutableSet *unclassifiedSources=[NSMutableSet set];CensusTree(s.node,[NSMutableSet set],mounted,unclassifiedSources);
    printf("color_semantic_exclusions phase=%s uninstrumented_native_color_sources=%lu (no unrelated Metal readback)\n",phase,(unsigned long)unclassifiedSources.count);
    CensusSummary(ready,phase,"ready");CensusSummary(mounted,phase,"mounted");
    NSMutableDictionary *both=[ready mutableCopy];
    for(NSData *k in mounted){NSData *a=both[k],*b=mounted[k];if(a.length&&b.length)CHECK([a isEqualToData:b]);if(b.length||!a)both[k]=b;}
    CensusSummary(both,phase,"union");
}
