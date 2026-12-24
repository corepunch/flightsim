#import "Checks.h"

static BOOL Equal(HVehicleFinish a,HVehicleFinish b) {
    return a.paint==b.paint && a.disc==b.disc && a.livery==b.livery && a.wear==b.wear;
}
int main(void) {@autoreleasepool {
    NSError *error=nil;
    NSURL *directory=[HDataDirectory() URLByAppendingPathComponent:@"vehicles"];
    NSArray<HCarModel *> *models=[HCarModel lineupIn:directory error:&error];HCheck(models.count==11&&!error);
    NSMutableSet *paints=[NSMutableSet set],*discs=[NSMutableSet set],*liveries=[NSMutableSet set],*wear=[NSMutableSet set];
    for(HCarModel *model in models)for(int ordinal=0;ordinal<64;++ordinal)for(int style=0;style<10;++style) {
        NSString *identifier=[NSString stringWithFormat:@"finish-review-%@-%d",model.identifier,ordinal];
        HCar *car=[[HCar alloc]initWithID:identifier position:(simd_float2){0,0} yaw:0 style:style model:model];
        HVehicleFinish finish=HVehicleFinishForCar(car);HCheck(Equal(finish,HVehicleFinishForCar([car copy])));
        HCheck(finish.disc>=0&&finish.disc<10&&finish.livery>=-1&&finish.livery<16&&finish.wear>=0&&finish.wear<=3);
        [paints addObject:@(finish.paint)];[discs addObject:@(finish.disc)];[liveries addObject:@(finish.livery)];[wear addObject:@(finish.wear)];
        printf("%s %d %06x %ld %ld %ld\n",identifier.UTF8String,style,finish.paint,(long)finish.disc,(long)finish.livery,(long)finish.wear);
    }
    HCheck(paints.count>=16&&discs.count==10&&liveries.count>=10&&wear.count==4);
    fprintf(stderr,"PASS: 7040 actual fleet finishes retain variety and copied/restored identity; %lu paints, %lu discs, %lu liveries, %lu wear levels.\n",(unsigned long)paints.count,(unsigned long)discs.count,(unsigned long)liveries.count,(unsigned long)wear.count);
}return 0;}
