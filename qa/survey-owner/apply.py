import sys,shutil
from pathlib import Path
src=Path(__file__).parent;root=Path(sys.argv[1])
p=root/'games/harbor-district/tests/GrandMeridianReview.m';s=p.read_text()
def once(s,a,b):
 assert s.count(a)==1,a;return s.replace(a,b)
s=once(s,'int main(int argc,char **argv)', '#include "LayoutLedger.inc"\nint main(int argc,char **argv)')
s=once(s,'HCheck(argc==3||argc==4);','HCheck(argc==3||argc==4);LayoutStart(argv[1],argv[2]);')
s=once(s,'    HSession *session=nil;','    LayoutSample(@"00-before-world");\n    HSession *session=nil;')
s=once(s,'    HWorld *w=session.world;', '    LayoutSample(@"01-normal-session-created");\n    HWorld *w=session.world;')
s=once(s,'    uint64_t interiorRAM=Footprint();','    LayoutSample(@"02-ordinary-public-entry");\n    uint64_t interiorRAM=Footprint();')
s=once(s,'    NSData *report=[NSPropertyListSerialization','    LayoutSample(@"03-outside-remounted");\n    method_setImplementation(DecodeMethod,(IMP)RealDecode);\n    NSData *report=[NSPropertyListSerialization')
p.write_text(s);shutil.copy(src/'LayoutLedger.inc',p.parent)
p=root/'plugins/city/tests/LandHorizonReview.m';s=p.read_text()
s=once(s,'static LCMesh *Patch(', '#include "HorizonWitness.inc"\nstatic LCMesh *Patch(')
s=once(s,'        NSInteger tiles=0,','        CC_SHA256_Init(&HX);\n        NSInteger tiles=0,')
s=once(s,'            if (!outside) continue;','            HU(x);HU(z);HM(base);HM(outside);if (!outside) continue;')
s=once(s,'            if(trees.count){','            HT(trees);if(trees.count){')
s=once(s,'            if(sheds){','            HM(sheds);if(sheds){')
s=once(s,'        printf("Actual dry margin:', '        HDone();\n        printf("Actual dry margin:')
p.write_text(s);shutil.copy(src/'HorizonWitness.inc',p.parent)
p=root/'games/harbor-district/tests/GrandMeridianReview.m';s=p.read_text()
s=once(s,'static void Shot(HSession *session,','#include "NativeEquality.inc"\nstatic void Shot(HSession *session,')
start=s.index('        NSImage *image=[renderer snapshotAtTime:');end=s.index('\n    }\n}',start)
s=s[:start]+'        ExactPixels(session,renderer,out,name);'+s[end:]
needle='    if(argc==4){ResidentMode=YES;'
s=once(s,needle,'''    if(argc==4&&!strcmp(argv[3],"--only-survey")){
        NSURL *dir=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*dst=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
        HCheck([NSFileManager.defaultManager createDirectoryAtURL:dst withIntermediateDirectories:YES attributes:nil error:NULL]);
        LayoutSample(@"00-before-survey");__weak HSurvey *prior=nil;HSurvey *held=nil;
        @autoreleasepool{NSError*e=nil;held=[[HSurvey alloc]initWithDirectory:dir error:&e];HCheck(held&&held.city&&held.credit.length&&held.gates.count);prior=held;}
        LayoutSample(@"01-ordinary-survey-held");HCheck(prior!=nil);held=nil;
        @autoreleasepool{HCheck(!prior);}LayoutSample(@"02-ordinary-survey-retired");
        method_setImplementation(DecodeMethod,(IMP)RealDecode);return 0;
    }
'''+needle)
p.write_text(s);shutil.copy(src/'NativeEquality.inc',p.parent)
