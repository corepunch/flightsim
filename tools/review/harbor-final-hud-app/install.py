"""Install probes in this disposable hosted checkout only. Never production."""
from pathlib import Path
import shutil
def sub(path,a,b):
 p=Path(path);s=p.read_text();assert s.count(a)==1,(str(p),a,s.count(a));p.write_text(s.replace(a,b))
root='tools/review/harbor-host-retention'
p='games/harbor-district/cgame/HMode.m'
sub(p,'@implementation HMode {', f'#include "../../../{root}/HarborHost.inc"\n#include "../../../tools/review/harbor-final-hud-app/WindowInteraction.inc"\n@implementation HMode {{')
sub(p,'    _refresh = refresh;','    _refresh = refresh;\n    if(getenv("HARBOR_HOST_OUTPUT")) HStart(MTLCreateSystemDefaultDevice());')
sub(p,'    if (!_session) return;\n    [_session setSoundEnabled:', '    if (!_session) return;\n    if(getenv("HARBOR_HOST_OUTPUT")){HQAdvance(_session,_refresh);return;}\n    if(getenv("HARBOR_WINDOW_INTERACTION"))HQInteraction(_session,_refresh);\n    [_session setSoundEnabled:')
p='games/harbor-district/cgame/HRenderer.m'
a='    // Publish visual changes at the end of this frame, before the next physics step.'
sub(p,a,'    extern BOOL HarborQAPose(simd_float4x4 *);simd_float4x4 qaPose;\n    if(getenv("HARBOR_HOST_OUTPUT")&&HarborQAPose(&qaPose))cameraPose=&qaPose;\n'+a)
p='sources/app/Host.m';a='    [_renderTimings tick:CACurrentMediaTime()];';sub(p,a,'    extern void HarborQADidRender(id<SCNSceneRenderer>,SCNView *);if(getenv("HARBOR_HOST_OUTPUT"))HarborQADidRender(renderer,_view);\n'+a)
p='sources/render/Textures.m';a='+ (void)printStats {';sub(p,a,'''+ (NSDictionary *)harborQACount {
    @synchronized(self) {NSUInteger n=0;for(id<MTLTexture> tex in textures.objectEnumerator)n+=tex.allocatedSize;
      return @{@"keys":@(textures.count),@"allocatedBytes":@(n),@"oldEstimate":@(gpuBytes)};}
}
'''+a)

p='sources/app/DesktopFinalSurface.m'
a='    [cb presentDrawable:drawable];'
sub(p,a,'''    if(getenv("HARBOR_HOST_OUTPUT") && self.window && _worldRenderer.scene) {
        extern void HarborQADidDisplay(id<CAMetalDrawable>); extern void HarborQAWillPresent(id<CAMetalDrawable>,NSWindow *); HarborQAWillPresent(drawable,self.window);
        [drawable addPresentedHandler:^(id<MTLDrawable> displayed){HarborQADidDisplay((id<CAMetalDrawable>)displayed);}];
    }
'''+a)
