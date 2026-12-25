// Only the disposable diagnostic process uses public malloc/Mach APIs.
// Never run on a user application, never emit pointers or source contents,
// never modify renderer state, and never attach to another process.
#import <Foundation/Foundation.h>
#import <malloc/malloc.h>
#import <mach/mach.h>
#import <mach/mach_vm.h>
#import <CommonCrypto/CommonDigest.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum {Cap=4096,MinBlock=64*1024,MarkerLimit=16*1024,ReadLimit=4*1024*1024};
typedef struct {vm_address_t address;vm_size_t size;} Range;
typedef struct {Range rows[Cap];size_t n;unsigned skipped,zoneFailures,readFailures,overlap,truncated;} Capture;
static Capture captured;
static unsigned char readBuffer[ReadLimit];
static void Record(task_t task,void *context,unsigned type,vm_range_t *ranges,unsigned count){
    Capture *c=context;if(!(type&MALLOC_PTR_IN_USE_RANGE_TYPE))return;
    for(unsigned i=0;i<count;i++)if(ranges[i].size>=MinBlock){
        if(c->n==Cap){c->skipped++;continue;}
        c->rows[c->n++]=(Range){ranges[i].address,ranges[i].size};
    }
}
static int Canonical(const void *p,const void *q){
    const Range *a=p,*b=q;return a->address<b->address?-1:a->address>b->address;
}
static BOOL Read(Range r,size_t size){
    mach_vm_size_t result=0;
    if(mach_vm_read_overwrite(mach_task_self(),r.address,size,(mach_vm_address_t)readBuffer,&result)!=KERN_SUCCESS||result!=size){captured.readFailures++;return NO;}
    return YES;
}
static const unsigned char *Find(const unsigned char *p,size_t n,const char *pattern){
    size_t m=strlen(pattern);if(n<m)return NULL;
    for(size_t i=0;i<=n-m;i++)if(p[i]==(unsigned char)pattern[0]&&!memcmp(p+i,pattern,m))return p+i;
    return NULL;
}
static BOOL Text(unsigned char ch){return (ch>=32&&ch<=126)||ch=='\n'||ch=='\r'||ch=='\t';}
// Returns matching live complete generated-source blocks and content hashes.
// Only a lower bound if the allocator backend cannot enumerate a zone, a
// concurrently retired range cannot safely be read, or a marker is truncated.
uint64_t ShaderHeapCensus(const char *phase){@autoreleasepool{
    captured=(Capture){0};vm_address_t *zones=NULL;unsigned zoneCount=0;
    kern_return_t result=malloc_get_all_zones(mach_task_self(),NULL,&zones,&zoneCount);
    if(result!=KERN_SUCCESS){printf("CENSUS %s unavailable status=%d\n",phase,result);return UINT64_MAX;}
    for(unsigned i=0;i<zoneCount;i++){
        malloc_zone_t *zone=(malloc_zone_t *)zones[i];
        if(!zone->introspect||!zone->introspect->enumerator||zone->introspect->enumerator(mach_task_self(),&captured,MALLOC_PTR_IN_USE_RANGE_TYPE,zones[i],NULL,Record)!=KERN_SUCCESS)captured.zoneFailures++;
    }
    qsort(captured.rows,captured.n,sizeof(Range),Canonical);
    NSMutableDictionary<NSData *,NSNumber *> *distinct=[NSMutableDictionary dictionary];
    uint64_t count=0,textBytes=0,allocated=0,uniqueText=0,minimumAllocation=0;
    for(size_t i=0;i<captured.n;i++){
        Range r=captured.rows[i];if(i&&r.address<captured.rows[i-1].address+captured.rows[i-1].size){captured.overlap++;continue;}
        size_t initial=MIN(r.size,MarkerLimit);if(!Read(r,initial))continue;
        const char *markers[]={"#include <metal_stdlib>","using namespace metal;"};
        const unsigned char *found=NULL;
        for(unsigned j=0;j<2&&!found;j++)found=Find(readBuffer,initial,markers[j]);
        if(!found)continue;
        size_t length=MIN(r.size,ReadLimit);if(!Read(r,length))continue;
        found=NULL;for(unsigned j=0;j<2&&!found;j++)found=Find(readBuffer,MIN(length,MarkerLimit),markers[j]);
        if(!found){captured.readFailures++;continue;}
        size_t offset=(size_t)(found-readBuffer);
        // Scan only a complete textual run adjacent to the known Metal marker.
        // Include all leading text back to allocation boundary/first nontext.
        size_t first=offset;while(first&&Text(readBuffer[first-1]))first--;
        size_t end=offset;while(end<length&&Text(readBuffer[end]))end++;
        if(end==length){captured.truncated++;continue;}
        if((first&&readBuffer[first-1]!=0)||readBuffer[end]!=0||end-first<MinBlock||!Find(readBuffer+first,end-first,"scn_frame")||!Find(readBuffer+first,end-first,"fragment"))continue;
        uint8_t digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(readBuffer+first,(CC_LONG)(end-first),digest);
        NSData *hash=[NSData dataWithBytes:digest length:sizeof digest];NSNumber *previous=distinct[hash];
        count++;textBytes+=end-first;allocated+=r.size;
        if(!previous){distinct[hash]=@(r.size);uniqueText+=end-first;minimumAllocation+=r.size;}
        else if(r.size<previous.unsignedLongLongValue){minimumAllocation-=previous.unsignedLongLongValue-r.size;distinct[hash]=@(r.size);}
    }
    printf("CENSUS %s completeSourceBlocks=%llu uniqueHashes=%lu actualTextBytes=%llu containingAllocatedBytes=%llu uniqueTextBytes=%llu minOneCopyAllocatedBytes=%llu zones=%u zoneFailures=%u skippedRanges=%u readFailures=%u overlap=%u truncated=%u\n",phase,(unsigned long long)count,(unsigned long)distinct.count,(unsigned long long)textBytes,(unsigned long long)allocated,(unsigned long long)uniqueText,(unsigned long long)minimumAllocation,zoneCount,captured.zoneFailures,captured.skipped,captured.readFailures,captured.overlap,captured.truncated);
    return count;
}}
void ShaderHeapCensusSelfTest(void){
    uint64_t before=ShaderHeapCensus("selftest-before");
    const size_t n=96*1024;char *known=malloc(n);if(!known)abort();
    if(malloc_size(known)<n)abort();
    volatile char *written=known;for(size_t i=0;i<n-1;i++)written[i]='A';written[n-1]=0;
    const char *header="#include <metal_stdlib>\nusing namespace metal;\nfloat scn_frame;\nfragment float4 f(){return 0;}\n";
    for(size_t i=0;i<strlen(header);i++)written[i]=header[i];
    uint64_t after=ShaderHeapCensus("selftest-known");
    if(before==UINT64_MAX||after!=before+1||known[n-1]!=0)abort();
    free(known);puts("PASS: public self-process allocator source census found the known source block");
}

