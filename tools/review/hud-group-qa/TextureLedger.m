// Test-process-only interposition of PUBLIC Metal resource creation methods.
// Compile this translation unit without ARC: pass the retained result through
// untouched, keep no texture alive. Never link the hooks in a game or framework.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdio.h>
#import <string.h>
#import <stdint.h>

typedef struct {Class cls;SEL sel;IMP original;} Hook;
static Hook hooks[32];static int nh;
static os_unfair_lock lock=OS_UNFAIR_LOCK_INIT;
static NSUInteger width,height;static unsigned stage,calls,targets,heapCalls,sentinels,extra;
static NSString *kind;
static IMP Original(id self,SEL cmd){
    Class c=object_getClass(self);IMP result=NULL;os_unfair_lock_lock(&lock);
    for(Class k=c;k&&!result;k=class_getSuperclass(k))for(int i=0;i<nh;i++)if(hooks[i].cls==k&&hooks[i].sel==cmd){result=hooks[i].original;break;}
    os_unfair_lock_unlock(&lock);return result;
}
static void HookIfPresent(id obj,SEL s,IMP replacement){
    Class c=object_getClass(obj);if(!c)return;
    os_unfair_lock_lock(&lock);
    for(int i=0;i<nh;i++)if(hooks[i].cls==c&&hooks[i].sel==s){os_unfair_lock_unlock(&lock);return;}
    Method m=class_getInstanceMethod(c,s);if(!m||nh>=32){os_unfair_lock_unlock(&lock);return;}
    IMP old=method_getImplementation(m);if(old==replacement){os_unfair_lock_unlock(&lock);return;}
    hooks[nh++]=(Hook){c,s,old};
    if(!class_addMethod(c,s,replacement,method_getTypeEncoding(m)))
        method_setImplementation(class_getInstanceMethod(c,s),replacement);
    os_unfair_lock_unlock(&lock);
}
static id Record(id raw,SEL selector){
    if(!raw)return raw;id<MTLTexture> t=raw;
    NSUInteger w=t.width,h=t.height,bytes=t.allocatedSize,fmt=t.pixelFormat,usage=t.usage;
    BOOL parent=t.parentTexture!=nil,heap=t.heap!=nil;NSUInteger storage=t.storageMode;
    os_unfair_lock_lock(&lock);calls++;
    // Count exact and padded viewport dimensions, including half-resolution
    // targets. Label separately; a mip/view is not automatically fresh storage.
    if(w>=width/2&&h>=height/2&&(usage&MTLTextureUsageRenderTarget||usage==MTLTextureUsageUnknown)){
        targets++;
        BOOL full=w>=width&&w<=width+64&&h>=height&&h<=height+64;
        if(full&&!parent){if(stage==0)sentinels++;else extra++;}
        fprintf(stderr,"HUD_TEX mode=%s stage=%u selector=%s dimensions=%lux%lu fmt=%lu usage=%lu storage=%lu bytes=%lu parent=%d heap=%d\n",
            kind.UTF8String,stage,sel_getName(selector),(unsigned long)w,(unsigned long)h,(unsigned long)fmt,(unsigned long)usage,
            (unsigned long)storage,(unsigned long)bytes,parent,heap);
    }
    os_unfair_lock_unlock(&lock);return raw;
}
static id One(id x,SEL s,id desc){return Record(((id(*)(id,SEL,id))Original(x,s))(x,s,desc),s);}
static id Surface(id x,SEL s,id desc,void*surface,NSUInteger plane){
    return Record(((id(*)(id,SEL,id,void*,NSUInteger))Original(x,s))(x,s,desc,surface,plane),s);
}
static id Place(id x,SEL s,id desc,NSUInteger offset){
    return Record(((id(*)(id,SEL,id,NSUInteger))Original(x,s))(x,s,desc,offset),s);
}
static id Heap(id x,SEL s,id desc){
    id heap=((id(*)(id,SEL,id))Original(x,s))(x,s,desc);
    if(heap){os_unfair_lock_lock(&lock);heapCalls++;os_unfair_lock_unlock(&lock);
        HookIfPresent(heap,@selector(newTextureWithDescriptor:),(IMP)One);
        HookIfPresent(heap,@selector(newTextureWithDescriptor:offset:),(IMP)Place);}
    return heap;
}
void HUDStartTextureLedger(id<MTLDevice>d,NSUInteger w,NSUInteger h,NSString *mode){
    width=w;height=h;kind=mode;
    HookIfPresent(d,@selector(newTextureWithDescriptor:),(IMP)One);
    HookIfPresent(d,@selector(newTextureWithDescriptor:iosurface:plane:),(IMP)Surface);
    HookIfPresent(d,@selector(newHeapWithDescriptor:),(IMP)Heap);
}
void HUDTextureLedgerStage(unsigned n){os_unfair_lock_lock(&lock);stage=n;os_unfair_lock_unlock(&lock);}
BOOL HUDEndTextureLedger(void){
    os_unfair_lock_lock(&lock);fprintf(stderr,"HUD_TEX_SUMMARY mode=%s observed=%u substantialRT=%u heaps=%u hooks=%d sentinel_targets=%u extra_viewport_targets=%u\n",kind.UTF8String,calls,targets,heapCalls,nh,sentinels,extra);
    BOOL probes=sentinels==2&&extra==0;os_unfair_lock_unlock(&lock);return probes;
}
