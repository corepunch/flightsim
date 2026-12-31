#import "../native/CityNative.h"
#import "../../city-authoring/render/CityRender.h"
#import <assert.h>

static void Rectangle(NSMutableData *data,uint32_t x,uint32_t y,uint32_t w,uint32_t h,BOOL reverse) {
    uint32_t a=x+(y<<16),b=a+w,c=b+(h<<16),d=a+(h<<16);
    uint32_t points[]={4,a,reverse?d:b,c,reverse?b:d};
    [data appendBytes:points length:sizeof(points)];
}

static NSUInteger Area(NSMutableData *chart,CGRect clip,double expected) {
    ((uint32_t *)chart.mutableBytes)[2]=(uint32_t)chart.length-12;
    __block double area=0;
    __block NSUInteger vertices=0;
    BOOL ok=HCityChartTriangles(chart,(simd_float2){65535,65535},clip,^(uint32_t rgb,const simd_float2 *v,NSUInteger count){
        assert(rgb==0x123456 && count%3==0);
        vertices+=count;
        for(NSUInteger i=0;i<count;i+=3){
            simd_float2 a=v[i+1]-v[i],b=v[i+2]-v[i];
            area+=fabs(a.x*b.y-a.y*b.x)*.5;
        }
    });
    assert(ok && fabs(area-expected)<.01);
    return vertices;
}

int main(void) {
    @autoreleasepool {
        uint32_t header[]={0x31504348,0x123456,0};
        NSMutableData *chart=[NSMutableData dataWithBytes:header length:sizeof(header)];
        Rectangle(chart,32700,32700,100,100,NO);
        assert(Area(chart,CGRectInfinite,10000)==6);
        Rectangle(chart,32720,32720,60,60,YES);
        assert(Area(chart,CGRectInfinite,6400)==24);
        assert(Area(chart,CGRectMake(-40,-10,40,40),0)==0);
        Area(chart,CGRectMake(-67.5,-32.5,50,100),3200);
        // Unrelated changes on the right must not subdivide a tall rectangle.
        for(int i=0;i<50;i++)Rectangle(chart,33000,32700+i*2,4,1,NO);
        assert(Area(chart,CGRectInfinite,6600)==324);
        chart.length-=4;
        assert(!HCityChartTriangles(chart,(simd_float2){100,100},CGRectInfinite,
            ^(uint32_t rgb,const simd_float2 *v,NSUInteger count){}));
        for(int x=-9;x<=9;x++)for(int z=-9;z<=9;z++){
            simd_int2 d={x,z};
            assert(LCCityDemandForView(d,525)==LCCityStreamDemandAt(d));
            for(int range=96;range<525;range+=4){
                LCCityStreamDemand mask=LCCityDemandForView(d,range);
                if(hypot(MAX(abs(x)-1,0),MAX(abs(z)-1,0))*100<range)assert(mask&LCStreamBase);
                if(mask&LCStreamDetail)assert(mask&LCStreamBase);
            }
        }
        puts("PASS chart winding, courtyard, clip, independent spans, truncation and fog coverage");
    }
}
