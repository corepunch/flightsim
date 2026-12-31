#import "Harbor.h"
#import "Common.h"
#import "../../../plugins/city/native/CityPresentation.h"
#if TARGET_OS_OSX

typedef struct { uint32_t color, first, count; } HChartLayer;

@implementation HPolygonChart {
    NSData *_chart, *_layers;
    id<MTLBuffer> _mesh;
    simd_float2 _span;
    CGPoint _middle;
    CGRect _window;
}
- (instancetype)initWithCity:(id<HCity>)city low:(CGPoint)low high:(CGPoint)high {
    if(!(self=[super init]))return nil;
    _chart=HCityChartData(city);
    if(!_chart)return nil;
    _span=city.high-city.low;
    _middle=PointScale(PointAdd(low,high),.5);
    return self;
}
- (BOOL)prepare:(CGRect)visible canvas:(FXHUDCanvas *)canvas {
    if(_layers && CGRectContainsRect(_window,visible) && _window.size.width<=visible.size.width*3)return YES;
    CGRect window=CGRectInset(visible,-64,-64);
    NSMutableData *points=[NSMutableData data],*layers=[NSMutableData data];
    if(!HCityChartTriangles(_chart,_span,window,^(uint32_t rgb,const simd_float2 *v,NSUInteger n){
        HChartLayer layer={(rgb<<8)|255,(uint32_t)(points.length/sizeof(*v)),(uint32_t)n};
        [layers appendBytes:&layer length:sizeof(layer)];
        [points appendBytes:v length:n*sizeof(*v)];
    }))return NO;
    id<MTLBuffer> mesh=[canvas uploadPoints:points];
    if(points.length && !mesh)return NO;
    _mesh=mesh; _layers=layers; _window=window;
    return YES;
}
- (void)drawOn:(FXHUDCanvas *)canvas center:(CGPoint)worldCenter origin:(CGPoint)origin
         scale:(CGFloat)scale yaw:(CGFloat)yaw bounds:(CGRect)bounds {
    if(scale<=0 || CGRectIsEmpty(bounds))return;
    CGPoint p=PointSub(worldCenter,_middle);
    CGFloat r=.5*hypot(bounds.size.width,bounds.size.height)/scale;
    if(![self prepare:CGRectMake(p.x-r,-p.y-r,2*r,2*r) canvas:canvas])return;
    CGFloat c=cos(yaw)*scale,s=sin(yaw)*scale;
    CGAffineTransform xf=CGAffineTransformMake(c,s,-s,c,origin.x-p.x*c-p.y*s,origin.y-p.x*s+p.y*c);
    const HChartLayer *layers=_layers.bytes;
    for(NSUInteger i=0;i<_layers.length/sizeof(*layers);i++) {
        HChartLayer layer=layers[i];
        [canvas mesh:_mesh first:layer.first count:layer.count transform:xf color:layer.color];
    }
}
@end

void HPolygonSymbol(FXHUDCanvas *canvas,HMapSymbol symbol,CGPoint p,CGFloat angle,CGFloat scale) {
    const uint32_t ink=0x09252aff,mint=0x74f5c4ff;
    for(int outline=1;outline>=0;outline--){
        CGFloat r=scale*(7+2*outline);
        switch(symbol){
            case HMapPlayer: {
                CGFloat c=cos(angle)*r,s=sin(angle)*r;
                CGAffineTransform xf=CGAffineTransformMake(c,s,-s,c,p.x,p.y);
                const simd_float2 arrow[]={{0,1.35},{-.91,-.9},{0,-.45},{0,1.35},{0,-.45},{.91,-.9}};
                [canvas triangles:arrow count:6 transform:xf color:outline?ink:mint];
                break;
            }
            case HMapParked:
                [canvas fill:CGRectMake(p.x-r*.6,p.y-r*.6,1.2*r,1.2*r) color:outline?ink:0xf9efd5ff];
                break;
            case HMapWaypoint:
                [canvas disc:p radius:r color:outline?ink:0x91b8ffff];
                if(!outline)[canvas disc:p radius:r*.3 color:ink];
                break;
            default: {
                uint32_t color=outline?ink:(symbol==HMapObjective?0xffc262ff:mint);
                CGPoint l=CGPointMake(p.x-r,p.y),right=CGPointMake(p.x+r,p.y);
                [canvas triangle:l b:right c:CGPointMake(p.x,p.y+r) color:color];
                [canvas triangle:l b:right c:CGPointMake(p.x,p.y-r) color:color];
                break;
            }
        }
    }
}
#endif
