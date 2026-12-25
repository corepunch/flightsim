#import "BSPAuthoredVertices.h"
#import <CommonCrypto/CommonDigest.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

typedef struct { char magic[4];uint32_t version,count;unsigned char fileSHA256[CC_SHA256_DIGEST_LENGTH]; } AuthoredHeader;
_Static_assert(sizeof(AuthoredHeader)==44,"AVF4 header ABI");
const float *BSPReadAuthoredVertices(NSData *file,NSData *document,NSUInteger count) {
    if (!file || !document || !count || file.length>UINT32_MAX || count>UINT32_MAX ||
        count>(NSUIntegerMax-sizeof(AuthoredHeader))/(4*sizeof(float)) ||
        document.length!=sizeof(AuthoredHeader)+count*4*sizeof(float)) return NULL;
    AuthoredHeader header;
    memcpy(&header,document.bytes,sizeof header);
    if(memcmp(header.magic,"AVF4",4)||header.version!=1||header.count!=count)return NULL;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(file.bytes,(CC_LONG)file.length,hash);
    if(memcmp(header.fileSHA256,hash,sizeof hash))return NULL;
    // Documents are byte buffers. Copy for the finite check rather than
    // assuming NSData bytes have a stronger alignment than a float.
    const uint8_t *raw=(const uint8_t*)document.bytes+sizeof header;
    if((uintptr_t)raw%_Alignof(float))return NULL;
    const float *rows=(const float*)raw;
    for(NSUInteger i=0;i<count*4;i++)if(!isfinite(rows[i]))return NULL;
    return rows;
}
