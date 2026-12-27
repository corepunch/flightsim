"""Instrument the review worktree at the construction sites."""
from pathlib import Path
head=r'''
#include <stdlib.h>
#include <stdio.h>
#import <mach/mach.h>
static void QAStamp(const char *label) {
    if(!getenv("QA_STAGES"))return;
    task_vm_info_data_t vm={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)!=KERN_SUCCESS)abort();
    printf("STAGE %s %llu %lld %llu %llu\n",label,(unsigned long long)vm.phys_footprint,
        (long long)vm.ledger_phys_footprint_peak,(unsigned long long)vm.internal,(unsigned long long)vm.reusable);
}
'''
def mark(name,rows):
    p=Path(name)
    s=p.read_text()
    for before,label in rows:
        assert before in s,before
        s=s.replace(before,'QAStamp("'+label+'");\n    '+before,1)
    p.write_text(head+s)
mark('games/harbor-district/cgame/HSession.m',[
    ('_characters=[[HCharacterVisualLibrary','session'),
    ('BOOL localPreview=_characters','character-library'),
    ('BOOL packOK=','numerical-world'),
    ('if(![_game startTraffic:', 'missions'),
    ('if(packOK)[_game startScheduledPassengers]', 'traffic')])
mark('games/harbor-district/cgame/HWorld.m',[
    ('HSurvey *survey = [[HSurvey', 'world'),
    ('if (!survey) return nil;', 'survey'),
    ('_models = [HCarModel lineupIn:', 'player'),
    ('_toast = @"";', 'lineup'),
    ('[self populate:YES];','walk-network'),
    ('if (![self loadMissions:content', 'population')])
mark('plugins/city/src/CityMap.m',[
    ('NSData *terrain = CityRead','garages'),
    ('NSData *plans = CityRead','terrain'),
    ('_routes = [[LCCityRoutes','plans'),
    ('NSData *traffic = CityRead','routes'),
    ('_cells = [NSMutableDictionary dictionary];','traffic-rules'),
    ('NSData *solids=CityRead','world-files'),
    ('NSData *world=CityRead','solids'),
    ('if (![self loadWayfinding:wayfinding]', 'fixtures'),
    ('if (![self loadLocalYieldCrossings:wayfinding]', 'wayfinding'),
    ('if(![self bindTransitFixtures])','crossings'),
    ('_railSupportStart=beforeRail;', 'rail-supports'),
    ('if(![_solidStore seal])','projections')])
