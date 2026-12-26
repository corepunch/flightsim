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
a='    if (_composer && _hud) {'
sub(p,a,'''    BOOL previouslyDirect=(_composer!=nil);
'''+a)
a='    [_worldRenderer renderAtTime:time viewport:bounds commandBuffer:cb passDescriptor:world];'
p0=Path(p);src=p0.read_text();assert src.count(a)==2; p0.write_text(src.replace(a,'    ++worldPasses;\n'+a))
a='    [cb presentDrawable:drawable];'
sub(p,a,'''    if(previouslyDirect && !_composer) {
        if(sceneAtStart!=_worldRenderer.scene||hudAtStart!=_hud||updates!=1||
           worldPasses!=(getenv("HUD_QA_ENCODER")?2u:1u)){fprintf(stderr,"FAILED FRAME RECOVERY\\n");abort();}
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


# Reversible diagnostic only. The previous renderer is NOT retained across the switch.
# On the way back create a fresh release composer from the single offline library.
p='sources/app/DesktopFinalSurface.m'
sub(p,'    FXFinalHUD *_composer;', '''    FXFinalHUD *_composer;
    id<MTLLibrary> _qaOfflineLibrary;
    uintptr_t _qaScene,_qaCamera,_qaHUD,_qaView,_qaDevice,_qaQueue; unsigned _qaTrace;''')
a='    _composer=[[FXFinalHUD alloc] initWithDevice:device library:library];'
sub(p,a,a+'\n    if(getenv("HARBOR_HUD_PAIRED_PATH")) _qaOfflineLibrary=library;')
a='    BOOL previouslyDirect=(_composer!=nil);'
sub(p,a,r'''    if(getenv("HARBOR_HUD_PAIRED_PATH") && _hud && _worldRenderer.scene) {
        extern unsigned HQDesiredComposition(void);extern void HQCompositionApplied(unsigned);
        unsigned want=HQDesiredComposition() ^ (getenv("HARBOR_HUD_QA_STOCK_FIRST")?1u:0u);
        uintptr_t sc=(uintptr_t)(__bridge void*)_worldRenderer.scene,cam=(uintptr_t)(__bridge void*)_worldRenderer.pointOfView;
        uintptr_t ui=(uintptr_t)(__bridge void*)_hud, layer=(uintptr_t)(__bridge void*)self.layer;
        uintptr_t dev=(uintptr_t)(__bridge void*)_worldRenderer.device,queue=(uintptr_t)(__bridge void*)_worldRenderer.commandQueue;
        if(!cam || !sc || !ui || !layer || !dev || !queue || !_qaOfflineLibrary) abort();
        if(!_qaScene){_qaScene=sc;_qaCamera=cam;_qaHUD=ui;_qaView=layer;_qaDevice=dev;_qaQueue=queue;if(!_composer)abort();}
        if(sc!=_qaScene||cam!=_qaCamera||ui!=_qaHUD||layer!=_qaView||dev!=_qaDevice||queue!=_qaQueue)abort();
        if(want&&_composer){
           __weak FXFinalHUD *released=_composer;
           [self useStockHUD];if(released)abort(); // same actual lifetime as the release fallback
           _qaTrace=3;fprintf(stderr,"SAME_WORLD_SWITCH stock %p %p %p\n",(void*)sc,(void*)cam,(void*)ui);
        }
        if(!want&&!_composer){
           _worldRenderer.overlaySKScene=nil;
           _composer=[[FXFinalHUD alloc] initWithDevice:self.device library:_qaOfflineLibrary];if(!_composer)abort();
           _qaTrace=3;fprintf(stderr,"SAME_WORLD_SWITCH direct %p %p %p\n",(void*)sc,(void*)cam,(void*)ui);
        }
        if((want&&(_composer||_worldRenderer.overlaySKScene!=_hud))||(!want&&(!_composer||_worldRenderer.overlaySKScene)))abort();
        HQCompositionApplied(want);
    }
'''+a)
p0=Path(p);src=p0.read_text();q='    [_worldRenderer renderAtTime:time viewport:bounds commandBuffer:cb passDescriptor:world];'
assert src.count(q)==2
src=src.replace(q,'    if(_qaTrace)fprintf(stderr,"SWITCH_TRACE enter world %u\\n",_qaTrace);\n'+q+'\n    if(_qaTrace)fprintf(stderr,"SWITCH_TRACE encoded world %u\\n",_qaTrace);',1)
p0.write_text(src)
sub(p,'    [cb commit];','    [cb commit];\n    if(_qaTrace){fprintf(stderr,"SWITCH_TRACE committed %u\\n",_qaTrace);--_qaTrace;}')
