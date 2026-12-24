#import "Net.h"

@implementation RaceMsgWriter {
    NSMutableData *_buffer;
}
- (instancetype)init {
    if ((self = [super init])) _buffer = [NSMutableData dataWithCapacity:256];
    return self;
}
- (NSData *)data {
    return [_buffer copy];
}
- (NSUInteger)count {
    return _buffer.length;
}
- (void)u8:(uint8_t)v {
    [_buffer appendBytes:&v length:1];
}
- (void)u16:(uint16_t)v {
    for (int i = 0; i < 2; i++) [self u8:(uint8_t)(v >> (8 * i))];
}
- (void)u32:(uint32_t)v {
    for (int i = 0; i < 4; i++) [self u8:(uint8_t)(v >> (8 * i))];
}
- (void)u64:(uint64_t)v {
    for (int i = 0; i < 8; i++) [self u8:(uint8_t)(v >> (8 * i))];
}
- (void)i8:(int8_t)v {
    [self u8:(uint8_t)v];
}
- (void)i16:(int16_t)v {
    [self u16:(uint16_t)v];
}
- (void)i32:(int32_t)v {
    [self u32:(uint32_t)v];
}
- (void)f32:(float)v {
    uint32_t bits;
    memcpy(&bits, &v, 4);
    [self u32:bits];
}
- (void)f64:(double)v {
    uint64_t bits;
    memcpy(&bits, &v, 8);
    [self u64:bits];
}
- (void)vec3:(simd_float3)v {
    [self f32:v.x];
    [self f32:v.y];
    [self f32:v.z];
}
- (void)bool:(BOOL)v {
    [self u8:v ? 1 : 0];
}
- (void)string:(NSString *)s {
    [self string:s maxBytes:255];
}
- (void)string:(NSString *)s maxBytes:(NSUInteger)maxBytes {
    NSUInteger limit = MIN(maxBytes, 255);
    __block NSUInteger end = 0;
    [s enumerateSubstringsInRange:NSMakeRange(0, s.length)
                          options:NSStringEnumerationByComposedCharacterSequences
                       usingBlock:^(NSString *part, NSRange range, NSRange enclosing, BOOL *stop) {
                           if ([[s substringToIndex:NSMaxRange(range)]
                                   lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > limit)
                               *stop = YES;
                           else
                               end = NSMaxRange(range);
                       }];
    NSData *d = [[s substringToIndex:end] dataUsingEncoding:NSUTF8StringEncoding];
    [self u8:(uint8_t)d.length];
    [self bytes:d];
}
- (void)blob:(NSData *)d {
    NSUInteger n = MIN(d.length, UINT16_MAX);
    [self u16:(uint16_t)n];
    [_buffer appendBytes:d.bytes length:n];
}
- (void)bytes:(NSData *)d {
    [_buffer appendData:d];
}
- (void)message:(uint8_t)type {
    [self message:type body:^(RaceMsgWriter *w){}];
}
- (void)message:(uint8_t)type body:(void (^)(RaceMsgWriter *))body {
    RaceMsgWriter *w = [RaceMsgWriter new];
    body(w);
    [self u8:type];
    [self u16:(uint16_t)MIN(w.count, UINT16_MAX)];
    [self bytes:w.data];
}
+ (NSData *)message:(uint8_t)type {
    return [self message:type body:^(RaceMsgWriter *w){}];
}
+ (NSData *)message:(uint8_t)type body:(void (^)(RaceMsgWriter *))body {
    RaceMsgWriter *w = [self new];
    [w message:type body:body];
    return w.data;
}
@end

@implementation RaceMsgReader {
    NSData *_data;
    NSUInteger _pos;
    BOOL _overflow;
}
- (instancetype)initWithData:(NSData *)data {
    if ((self = [super init])) _data = [data copy];
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    RaceMsgReader *r = [[RaceMsgReader allocWithZone:zone] initWithData:_data];
    r->_pos = _pos;
    r->_overflow = _overflow;
    return r;
}
- (BOOL)overflow {
    return _overflow;
}
- (NSUInteger)remaining {
    return _data.length - _pos;
}
- (uint64_t)readInt:(NSUInteger)n {
    if (self.remaining < n) {
        _overflow = YES;
        _pos = _data.length;
        return 0;
    }
    const uint8_t *p = _data.bytes;
    uint64_t v = 0;
    for (NSUInteger i = 0; i < n; i++) v |= (uint64_t)p[_pos + i] << (8 * i);
    _pos += n;
    return v;
}
- (uint8_t)u8 {
    return (uint8_t)[self readInt:1];
}
- (uint16_t)u16 {
    return (uint16_t)[self readInt:2];
}
- (uint32_t)u32 {
    return (uint32_t)[self readInt:4];
}
- (uint64_t)u64 {
    return [self readInt:8];
}
- (int8_t)i8 {
    return (int8_t)[self u8];
}
- (int16_t)i16 {
    return (int16_t)[self u16];
}
- (int32_t)i32 {
    return (int32_t)[self u32];
}
- (float)f32 {
    uint32_t bits = [self u32];
    float v;
    memcpy(&v, &bits, 4);
    return v;
}
- (double)f64 {
    uint64_t bits = [self u64];
    double v;
    memcpy(&v, &bits, 8);
    return v;
}
- (simd_float3)vec3 {
    float x = [self f32], y = [self f32], z = [self f32];
    return (simd_float3){x, y, z};
}
- (BOOL)bool {
    return [self u8] != 0;
}
- (NSString *)string {
    NSData *d = [self bytes:[self u8]];
    const uint8_t *p = d.bytes;
    NSUInteger n = d.length, i = 0;
    NSMutableString *out = [NSMutableString string];
    while (i < n) {
        uint8_t a = p[i];
        NSUInteger len = a < 0x80 ? 1
                                  : (a >= 0xc2 && a <= 0xdf
                                         ? 2
                                         : (a >= 0xe0 && a <= 0xef ? 3 : (a >= 0xf0 && a <= 0xf4 ? 4 : 0)));
        NSUInteger consumed = len ? 1 : 0;
        if (len > 1 && i + 1 < n) {
            uint8_t b = p[i + 1];
            BOOL valid = b >= 0x80 && b <= 0xbf && !(a == 0xe0 && b < 0xa0) && !(a == 0xed && b > 0x9f) &&
                         !(a == 0xf0 && b < 0x90) && !(a == 0xf4 && b > 0x8f);
            if (valid) {
                consumed++;
                while (consumed < len && i + consumed < n && p[i + consumed] >= 0x80 &&
                       p[i + consumed] <= 0xbf)
                    consumed++;
            }
        }
        if (len && consumed == len) {
            NSString *part = [[NSString alloc] initWithBytes:p + i length:len encoding:NSUTF8StringEncoding];
            [out appendString:part];
            i += len;
        } else {
            [out appendString:@"�"];
            i += MAX(consumed, 1);
        }
    }
    return out;
}
- (NSData *)blob {
    return [self bytes:[self u16]];
}
- (NSData *)bytes:(NSInteger)n {
    if (n < 0 || (NSUInteger)n > self.remaining) {
        _overflow = YES;
        _pos = _data.length;
        return [NSData data];
    }
    NSData *d = [_data subdataWithRange:NSMakeRange(_pos, (NSUInteger)n)];
    _pos += (NSUInteger)n;
    return d;
}
- (NSData *)rest {
    return [self bytes:self.remaining];
}
- (BOOL)message:(uint8_t *)type body:(RaceMsgReader **)body {
    if (self.remaining < 3) return NO;
    uint8_t t = [self u8];
    NSData *d = [self bytes:[self u16]];
    if (_overflow) return NO;
    if (type) *type = t;
    if (body) *body = [[RaceMsgReader alloc] initWithData:d];
    return YES;
}
@end
