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

# The controls and world implementation below are the release source, not a QA compositor.
p='sources/app/main.m'
a='NSRect frame = NSMakeRect(0,0,1600,900);'
sub(p,a,'NSRect frame = (getenv("HARBOR_HOST_OUTPUT")||getenv("HARBOR_WINDOW_INTERACTION")) ? NSMakeRect(0,0,1024,640) : NSMakeRect(0,0,1600,900);')
a='    [self.window makeKeyAndOrderFront:nil];'
sub(p,a,'''    fprintf(stderr,"RELEASE_BACKEND %s\\n",[self.window.contentView isKindOfClass:DesktopFinalSurface.class]?"direct":"stock");
'''+a)
p='sources/app/FinalHUD.m'
a='if (!(self=[super init]) || !device || !library || library.device!=device ||'
sub(p,a,'''if(getenv("HUD_QA_UNSUPPORTED"))fprintf(stderr,"QA_UNSUPPORTED_FAMILY\\n");
    if (!(self=[super init]) || !device || !library || library.device!=device || getenv("HUD_QA_UNSUPPORTED") ||''')
# Inject ONLY an unavailable command encoder before any HUD operation. Positive stock
# hot resize is induced below by an actual framebuffer-only CAMetalDrawable.
a='    id<MTLRenderCommandEncoder> encoder=[buffer renderCommandEncoderWithDescriptor:pass];'
sub(p,a,'''    if(getenv("HUD_QA_ENCODER") && pass.colorAttachments[0].texture.width==837) {
        fprintf(stderr,"QA_FORCE_MISSING_ENCODER width=%lu\\n",(unsigned long)pass.colorAttachments[0].texture.width);
        return NO;
    }
'''+a)
p='sources/app/DesktopFinalSurface.m'
a='- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {}'
sub(p,a,'''- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
    if(getenv("HUD_QA_FRAMEBUFFER_ONLY") && (NSInteger)size.width==837 && !view.framebufferOnly) {
        view.framebufferOnly=YES;
        fprintf(stderr,"QA_REAL_FRAMEBUFFER_ONLY width=%ld\\n",(long)size.width);
    }
}''')
a='    if (_advance) _advance(time,points,bounds.size);'
sub(p,a,'''    // Per-display attempt counter, checked only on a real hot fallback.
    unsigned updates=0,worldPasses=0;
    id sceneAtStart=_worldRenderer.scene, hudAtStart=_hud;
    if (_advance) {++updates;_advance(time,points,bounds.size);}''')
a='    if (_hud && !_offscreenHUD)'
sub(p,a,'''    BOOL previouslyDirect=!_offscreenHUD;
'''+a)
a='    [_worldRenderer renderAtTime:time viewport:bounds commandBuffer:cb passDescriptor:world];'
p0=Path(p);src=p0.read_text();assert src.count(a)==1; p0.write_text(src.replace(a,'    ++worldPasses;\n'+a))
a='    [cb presentDrawable:drawable];'
sub(p,a,'''    if(previouslyDirect && _offscreenHUD) {
        if(sceneAtStart!=_worldRenderer.scene||hudAtStart!=_hud||updates!=1||
           worldPasses!=1){fprintf(stderr,"FAILED FRAME RECOVERY\\n");abort();}
        fprintf(stderr,"QA_RECOVERED_INTACT updates=%u world=%u\\n",updates,worldPasses);
        [cb addCompletedHandler:^(id<MTLCommandBuffer> b){
            if(b.status!=MTLCommandBufferStatusCompleted||b.error){NSLog(@"FAILED GPU fallback %@",b.error);abort();}
            fprintf(stderr,"QA_RECOVERED_GPU_OK\\n");
        }];
    }
'''+a)
p='sources/app/DesktopFinalSurface.m'
a='    [cb presentDrawable:drawable];'
sub(p,a,'''    if(getenv("HARBOR_HOST_OUTPUT") && self.window && _worldRenderer.scene) {
        extern void HarborQADidDisplay(id<CAMetalDrawable>); extern void HarborQAWillPresent(id<CAMetalDrawable>,NSWindow *); HarborQAWillPresent(drawable,self.window);
        [drawable addPresentedHandler:^(id<MTLDrawable> displayed){HarborQADidDisplay((id<CAMetalDrawable>)displayed);}];
    }
'''+a)



# One narrow public lifecycle experiment, not release code. The baseline uses precisely
# the unmodified production one-way fallback at the real normal (1024x640) size.
p='sources/app/FinalHUD.m'
a='    id<MTLRenderCommandEncoder> encoder=[buffer renderCommandEncoderWithDescriptor:pass];'
sub(p,a,r'''    extern BOOL HQRealOneWayEncoderFailure(void);
    if(HQRealOneWayEncoderFailure()) { fprintf(stderr,"ONEWAY public late encoder path, no HUD operation encoded\n"); return NO; }
'''+a)
a='        _fallbackColor=[_device newTextureWithDescriptor:d];'
sub(p,a,r'''        if (getenv("HUD_QA_FAIL_FALLBACK_ALLOCATION")) {
            fprintf(stderr,"QA_FALLBACK_COLOR_ALLOCATION_FAILED\n");
            _fallbackColor=nil;
        } else {
'''+a+'''
        }
''')

a='    if (!_fallbackColor) return NO;'
sub(p,a,r'''    if (_fallbackColor) {
        static NSUInteger previousWidth,previousHeight;
        if (previousWidth!=_fallbackColor.width || previousHeight!=_fallbackColor.height) {
            previousWidth=_fallbackColor.width;previousHeight=_fallbackColor.height;
            fprintf(stderr,"QA_HUD_COLOR width=%lu height=%lu allocation=%lu\n",previousWidth,previousHeight,_fallbackColor.allocatedSize);
        }
    }
'''+a)
