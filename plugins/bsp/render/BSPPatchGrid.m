#import "BSPPatchGrid.h"
#import <CommonCrypto/CommonDigest.h>
#include <math.h>
#include <string.h>

// 'Q3PG', version, header bytes, source units/metre, span count, exact BSP and payload digests.
// The on-disk contract, like Q3 IBSP itself, is little endian.
enum { Header=80, MaxSpans=1024*1024 };
NSData *BSPReadPatchGrid(NSURL *url,NSData *map) {
    const uint8_t q3[8]={'I','B','S','P',46,0,0,0};
    if (!url || map.length<sizeof q3 || memcmp(map.bytes,q3,sizeof q3)) return nil;
    NSURL *path=[[url URLByDeletingPathExtension] URLByAppendingPathExtension:@"q3grid"];
    NSNumber *size=nil;
    [path getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
    if (size.unsignedLongLongValue<=Header || size.unsignedLongLongValue>Header+MaxSpans) return nil;
    // Typical certificates are hundreds of bytes; do not map a VM region for each.
    return [NSData dataWithContentsOfURL:path options:0 error:NULL];
}
const uint8_t *BSPPatchGridLevels(NSData *document,NSData *map,float scale,uint32_t spans) {
    if (!spans || spans>MaxSpans || document.length!=Header+(NSUInteger)spans || map.length>UINT32_MAX) return NULL;
    const uint8_t *p=document.bytes;
    const uint8_t stamp[8]={'Q','3','P','G',1,0,Header,0};
    if (memcmp(p,stamp,sizeof stamp)) return NULL;
    float authoredScale;uint32_t count;
    memcpy(&authoredScale,p+8,sizeof authoredScale);memcpy(&count,p+12,sizeof count);
    if (!isfinite(scale)||scale<=0||authoredScale!=scale||count!=spans) return NULL;
    for (uint32_t i=0;i<spans;i++) if (p[Header+i]&0xf0) return NULL;
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(map.bytes,(CC_LONG)map.length,digest);
    if (memcmp(digest,p+16,sizeof digest)) return NULL;
    CC_SHA256(p+Header,(CC_LONG)spans,digest);
    if (memcmp(digest,p+48,sizeof digest)) return NULL;
    return p+Header;
}
