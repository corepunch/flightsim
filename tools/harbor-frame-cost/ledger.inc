// Opt-in first-frame Metal census. Include from GrandMeridianReview.m.
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <execinfo.h>
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

typedef id<MTLTexture> (*LedgerNewTexture)(id,SEL,MTLTextureDescriptor *) __attribute__((ns_returns_retained));
typedef id<MTLBuffer> (*LedgerNewBufferLen)(id,SEL,NSUInteger,MTLResourceOptions) __attribute__((ns_returns_retained));
typedef id<MTLBuffer> (*LedgerNewBufferData)(id,SEL,const void *,NSUInteger,MTLResourceOptions) __attribute__((ns_returns_retained));
typedef id<MTLHeap> (*LedgerNewHeap)(id,SEL,MTLHeapDescriptor *) __attribute__((ns_returns_retained));
static IMP LedgerTextureIMP, LedgerBufferLenIMP, LedgerBufferDataIMP, LedgerHeapIMP;
static NSMapTable *LedgerMap;
static NSLock *LedgerLock;
static BOOL LedgerOn;

static NSString *LedgerStack(void) {
    void *frames[12]; int n=backtrace(frames,12); NSMutableArray *names=[NSMutableArray array];
    for(int i=2;i<n && names.count<7;i++) {
        Dl_info d={0}; if(!dladdr(frames[i],&d) || !d.dli_fname) continue;
        const char *image=strrchr(d.dli_fname,'/'); image=image?image+1:d.dli_fname;
        const char *sym=d.dli_sname;
        NSString *s=sym&&*sym?[NSString stringWithUTF8String:sym]:[NSString stringWithUTF8String:image];
        if(s.length && ![s hasPrefix:@"Ledger"]) [names addObject:s];
    }
    return names.count?[names componentsJoinedByString:@" > "]:@"unknown";
}
static void LedgerPut(id obj, NSString *kind, NSUInteger payload, NSUInteger allocated, NSUInteger storage, NSString *stack) {
    if(!obj || !LedgerOn) return;
    NSMutableDictionary *m=[@{@"kind":kind,@"payload":@(payload),@"allocated":@(allocated),@"storage":@(storage)} mutableCopy];
    if(stack) m[@"stack"]=stack;
    [LedgerLock lock]; if(LedgerOn)[LedgerMap setObject:m forKey:obj]; [LedgerLock unlock];
}
static id<MTLTexture> LedgerTexture(id self,SEL cmd,MTLTextureDescriptor *d) __attribute__((ns_returns_retained));
static id<MTLTexture> LedgerTexture(id self,SEL cmd,MTLTextureDescriptor *d) {
    id<MTLTexture> t=((LedgerNewTexture)LedgerTextureIMP)(self,cmd,d);
    NSString *kind=(d.usage&MTLTextureUsageRenderTarget)?@"texture.render-target":((d.width<=1&&d.height<=1)?@"texture.material-1x1":@"texture.material-image");
    if(t) LedgerPut(t,kind,0,t.allocatedSize,d.storageMode,nil); return t;
}
static id<MTLBuffer> LedgerBufferLen(id self,SEL cmd,NSUInteger n,MTLResourceOptions o) __attribute__((ns_returns_retained));
static id<MTLBuffer> LedgerBufferLen(id self,SEL cmd,NSUInteger n,MTLResourceOptions o) {
    id<MTLBuffer> b=((LedgerNewBufferLen)LedgerBufferLenIMP)(self,cmd,n,o);
    if(b) LedgerPut(b,@"buffer.length",n,b.allocatedSize,b.storageMode,n<=4096?[@"length " stringByAppendingString:LedgerStack()]:nil); return b;
}
static id<MTLBuffer> LedgerBufferData(id self,SEL cmd,const void *p,NSUInteger n,MTLResourceOptions o) __attribute__((ns_returns_retained));
static id<MTLBuffer> LedgerBufferData(id self,SEL cmd,const void *p,NSUInteger n,MTLResourceOptions o) {
    id<MTLBuffer> b=((LedgerNewBufferData)LedgerBufferDataIMP)(self,cmd,p,n,o);
    if(b) LedgerPut(b,@"buffer.bytes",n,b.allocatedSize,b.storageMode,n<=4096?[@"bytes " stringByAppendingString:LedgerStack()]:nil); return b;
}
static id<MTLHeap> LedgerHeap(id self,SEL cmd,MTLHeapDescriptor *d) __attribute__((ns_returns_retained));
static id<MTLHeap> LedgerHeap(id self,SEL cmd,MTLHeapDescriptor *d) {
    id<MTLHeap> h=((LedgerNewHeap)LedgerHeapIMP)(self,cmd,d);
    if(h) LedgerPut(h,@"heap",h.size,h.size,d.storageMode,nil); return h;
}
static uint64_t LedgerHash(const void *p,NSUInteger n) {
    const uint8_t *b=p; uint64_t h=1469598103934665603ULL;
    for(NSUInteger i=0;i<n;i++) h=(h^b[i])*1099511628211ULL; return h;
}
void LedgerStart(id<MTLDevice> device) {
    if(!getenv("HARBOR_LEDGER") || !device || LedgerOn) return;
    LedgerLock=[NSLock new]; LedgerMap=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
    Class c=object_getClass(device);
    Method mt=class_getInstanceMethod(c,@selector(newTextureWithDescriptor:));
    Method ml=class_getInstanceMethod(c,@selector(newBufferWithLength:options:));
    Method mb=class_getInstanceMethod(c,@selector(newBufferWithBytes:length:options:));
    Method mh=class_getInstanceMethod(c,@selector(newHeapWithDescriptor:));
    if(!mt||!ml||!mb||!mh){ puts("LEDGER unsupported Metal selectors"); LedgerMap=nil;LedgerLock=nil;return; }
    LedgerTextureIMP=method_setImplementation(mt,(IMP)LedgerTexture);
    LedgerBufferLenIMP=method_setImplementation(ml,(IMP)LedgerBufferLen);
    LedgerBufferDataIMP=method_setImplementation(mb,(IMP)LedgerBufferData);
    LedgerHeapIMP=method_setImplementation(mh,(IMP)LedgerHeap);
    LedgerOn=YES;
}
void LedgerReport(const char *point) {
    if(!LedgerOn) return;
    @autoreleasepool {
        NSMutableDictionary *tot=[NSMutableDictionary dictionary],*stacks=[NSMutableDictionary dictionary];
        NSUInteger changed=0,unchanged=0,small=0,shared=0,smallBytes=0;
        [LedgerLock lock]; NSArray *objects=LedgerMap.keyEnumerator.allObjects;
        for(id obj in objects) {
            NSMutableDictionary *m=[LedgerMap objectForKey:obj]; if(!m) continue;
            NSString *kind=m[@"kind"]; NSUInteger p=[m[@"payload"] unsignedIntegerValue],a=[m[@"allocated"] unsignedIntegerValue];
            if (!strcmp(point,"turn1") && [kind hasPrefix:@"texture."]) {
                id<MTLTexture> tex=obj;
                printf("TEX %s width=%lu height=%lu depth=%lu samples=%lu format=%lu mips=%lu storage=%lu bytes=%lu label=%s\n",kind.UTF8String,
                    tex.width,tex.height,tex.depth,tex.sampleCount,(unsigned long)tex.pixelFormat,tex.mipmapLevelCount,(unsigned long)tex.storageMode,a,tex.label.lastPathComponent.UTF8String?:"-");
            }
            NSMutableArray *v=tot[kind]; if(!v)tot[kind]=v=[NSMutableArray arrayWithObjects:@0,@0,@0,nil];
            v[0]=@([v[0] unsignedLongLongValue]+1);v[1]=@([v[1] unsignedLongLongValue]+p);v[2]=@([v[2] unsignedLongLongValue]+a);
            if([kind hasPrefix:@"buffer."] && p<=4096) {
                small++;smallBytes+=p; NSString *s=m[@"stack"]?:@"unknown"; NSMutableArray *z=stacks[s];
                if(!z)stacks[s]=z=[NSMutableArray arrayWithObjects:@0,@0,@0,nil]; z[0]=@([z[0] unsignedLongLongValue]+1);z[1]=@([z[1] unsignedLongLongValue]+p);z[2]=@([z[2] unsignedLongLongValue]+a);
                id<MTLBuffer> b=obj;
                if(b.storageMode==MTLStorageModeShared && b.contents){ shared++;uint64_t h=LedgerHash(b.contents,MIN(p,b.length));
                    NSNumber *old=m[@"hash"]; if(old){if(old.unsignedLongLongValue==h)unchanged++;else changed++;} m[@"hash"]=@(h);
                }
            }
        }
        [LedgerLock unlock];
        printf("LEDGER %s\n",point?:"?");
        for(NSString *k in tot){NSArray *v=tot[k];printf("LEDGER_TYPE %s %llu %llu %llu\n",k.UTF8String,[v[0] unsignedLongLongValue],[v[1] unsignedLongLongValue],[v[2] unsignedLongLongValue]);}
        printf("LEDGER_SMALL %lu %lu shared=%lu changed=%lu unchanged=%lu\n",(unsigned long)small,(unsigned long)smallBytes,(unsigned long)shared,(unsigned long)changed,(unsigned long)unchanged);
        if(!strcmp(point,"turn1"))for(NSString *k in stacks){NSArray *v=stacks[k];printf("LEDGER_STACK %llu %llu %llu %s\n",[v[0] unsignedLongLongValue],[v[1] unsignedLongLongValue],[v[2] unsignedLongLongValue],k.UTF8String);}
    }
}
