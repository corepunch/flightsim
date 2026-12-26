from pathlib import Path
import sys
a=sys.argv[1]
def sub(s,frm,to):
 assert s.count(frm)==1,(frm,s.count(frm));return s.replace(frm,to)
f=Path('plugins/city/tests/StreamingWindowReview.m');s=f.read_text()
anchor='static void Snapshot(LCCityScenery *scenery,const char *label){@autoreleasepool{'
ledger=r'''static void ReadReadyOwners(LCCityScenery *scenery,const char *phase) {
    NSDictionary *jobs=[scenery valueForKey:@"streetJobs"];
    NSUInteger finished=0, meshes=0, groups=0, ids=0, stored=0;
    for(NSOperation*j in jobs.allValues)if(j.finished&&!j.cancelled){
        ++finished;LCMesh*m=[j valueForKey:@"mesh"];if(!m)continue;++meshes;
        for(LCMeshGroup *g in m.groups){++groups;ids+=COUNT;stored+=BYTES;}
    }
    printf("index_ready phase=%s jobs=%lu done=%lu meshes=%lu groups=%lu indices=%lu stored=%lu\n",phase,jobs.count,finished,meshes,groups,ids,stored);
}
'''
ledger=ledger.replace('COUNT','g.indices.length/4' if a=='old' else 'g.indexCount').replace('BYTES','g.indices.length' if a=='old' else 'g.indexData.length')
s=sub(s,anchor,ledger+anchor+'\n    ReadReadyOwners(scenery,label);');f.write_text(s)
f=Path('plugins/city/tests/CompactMeshReview.m');s=f.read_text()
# Only the stock tool originally had a 3/2/0,... UV offset expectation: both
# arms use the real established 0/12/24/0 interleaved City source contract.
s=sub(s,'AuditCity(city,key,compact);','NSUInteger count=0;for(NSInteger k=0;k<LCSurveyGridCount(city.grid);k++)@autoreleasepool{NSUInteger n=[city.architecture residentPlansForKey:k error:NULL].count;if(n>count){count=n;key=k;}}CHECK(count>0);AuditCity(city,key,compact);')
k='static uint64_t GroupDigest(';src=Path('qa/frozen-indices/NativePick.inc').read_text();s=sub(s,k,src+'\n'+k)
k='NSArray *sem=@[';s=sub(s,k,'PickRealMesh(n,mesh,a->meshes);\n    '+k)
k='AuditPrint("all real terrain base/detail",terrain);';s=sub(s,k,'printf("native_picks probes=%lu positive=%lu digest=%016llx\\n",(unsigned long)probes,(unsigned long)positivePicks,pickDigest);CHECK(positivePicks>20);\n    '+k);f.write_text(s)
f=Path('plugins/city/tests/StreamingWindowReview.mk');s=f.read_text();s+='''
frozen_audit_objects := $(filter-out $(out)/plugins/city/tests/StreamingWindowReview.o,$(objects)) $(out)/plugins/city/tests/CompactMeshReview.o
$(out)/audit: $(frozen_audit_objects) $(out)/libLibertyBuildings.a
	@$(compiler) $(frameworks) $^ -o $@
''';f.write_text(s)
