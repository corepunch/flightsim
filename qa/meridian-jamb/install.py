from pathlib import Path
import shutil
root=Path('games/harbor-district/tests')
path=root/'GrandMeridianReview.m'
s=path.read_text(); hook='static void Shot(HSession *session,'; assert s.count(hook)==1
s=s.replace(hook,'#include "NativeEquality.inc"\n'+hook)
start=s.index('        NSImage *image=[renderer snapshotAtTime:')
end=s.index('\n    }\n}',start)
s=s[:start]+'        ExactPixels(session,renderer,out,name);'+s[end:]
path.write_text(s);shutil.copy(Path(__file__).with_name('NativeEquality.inc'),root)
