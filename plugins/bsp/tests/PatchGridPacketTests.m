#import "../render/BSPPatchGrid.h"
#include <assert.h>
#include <stdlib.h>
#include <stdio.h>

int main(int argc,char **argv) { @autoreleasepool {
    assert(argc==4);
    NSData *map=[NSData dataWithContentsOfFile:@(argv[1])],*grid=[NSData dataWithContentsOfFile:@(argv[2])];
    uint32_t spans=(uint32_t)strtoul(argv[3],NULL,10);assert(map&&grid&&spans);
    assert(BSPPatchGridLevels(grid,map,32,spans));
    assert(!BSPPatchGridLevels(nil,map,32,spans));
    assert(!BSPPatchGridLevels(grid,map,64,spans));assert(!BSPPatchGridLevels(grid,map,32,spans+1));
    NSMutableData *wrong=[map mutableCopy];((uint8_t*)wrong.mutableBytes)[wrong.length-1]^=1;
    assert(!BSPPatchGridLevels(grid,wrong,32,spans));
    for (NSNumber *offset in @[@0,@4,@6,@16,@48,@80]) {
        NSMutableData *bad=[grid mutableCopy];((uint8_t*)bad.mutableBytes)[offset.unsignedIntegerValue]^=1;
        assert(!BSPPatchGridLevels(bad,map,32,spans));
    }
    NSMutableData *bad=[grid mutableCopy];((uint8_t*)bad.mutableBytes)[80]|=0x40;assert(!BSPPatchGridLevels(bad,map,32,spans));
    assert(!BSPPatchGridLevels([grid subdataWithRange:NSMakeRange(0,grid.length-1)],map,32,spans));
    puts("PASS valid packet, missing plan, scale/count, stale BSP, version, both digests, reserved levels and truncation");
    return 0;
} }
