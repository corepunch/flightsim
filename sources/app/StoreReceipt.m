#import "App.h"

// MARK: - Store receipt

typedef struct {
    const uint8_t *bytes;
    size_t length;
} ASNBytes;

static BOOL ASNRead(ASNBytes *input, uint8_t *tag, ASNBytes *value) {
    if (input->length < 2) return NO;
    const uint8_t *p = input->bytes;
    if ((p[0] & 0x1f) == 0x1f) return NO;
    size_t header = 2, length = p[1];
    if (length & 0x80) {
        size_t count = length & 0x7f;
        if (!count || count > sizeof(size_t) || count > input->length - header || p[header] == 0) return NO;
        length = 0;
        for (size_t i = 0; i < count; i++) {
            if (length > (SIZE_MAX >> 8)) return NO;
            length = (length << 8) | p[header++];
        }
        if (length < 128) return NO;
    }
    if (length > input->length - header) return NO;
    *tag = p[0]; *value = (ASNBytes){p + header, length};
    input->bytes += header + length; input->length -= header + length;
    return YES;
}

static BOOL ASNExpect(ASNBytes *input, uint8_t expected, ASNBytes *value) {
    uint8_t tag;
    return ASNRead(input, &tag, value) && tag == expected;
}

static BOOL ASNInteger(ASNBytes value, uint32_t *number) {
    if (!value.length || value.length > 5 || (value.bytes[0] & 0x80)) return NO;
    if (value.length > 1 && !value.bytes[0] && !(value.bytes[1] & 0x80)) return NO;
    if (value.length == 5 && value.bytes[0] != 0) return NO;
    uint32_t result = 0;
    for (size_t i = 0; i < value.length; i++) result = (result << 8) | value.bytes[i];
    *number = result; return YES;
}

static BOOL ASNChildren(ASNBytes input) {
    while (input.length) {
        uint8_t tag; ASNBytes value;
        if (!ASNRead(&input, &tag, &value)) return NO;
    }
    return YES;
}

static BOOL ASNAttribute(ASNBytes *attributes, uint32_t *type, ASNBytes *content) {
    ASNBytes attribute, integer, version;
    uint32_t ignored;
    return ASNExpect(attributes, 0x30, &attribute) &&
        ASNExpect(&attribute, 0x02, &integer) && ASNInteger(integer, type) &&
        ASNExpect(&attribute, 0x02, &version) && ASNInteger(version, &ignored) &&
        ASNExpect(&attribute, 0x04, content) && !attribute.length;
}

static BOOL ReceiptPurchase(ASNBytes encoded, NSMutableSet<NSString *> *products) {
    ASNBytes attributes;
    if (!ASNExpect(&encoded, 0x31, &attributes) || encoded.length) return NO;
    NSString *product = nil;
    BOOL cancelled = NO;
    while (attributes.length) {
        uint32_t type; ASNBytes content;
        if (!ASNAttribute(&attributes, &type, &content)) return NO;
        if (type == 1702) {
            ASNBytes text;
            if (product || !ASNExpect(&content, 0x0c, &text) || content.length || !text.length || text.length > 512) return NO;
            product = [[NSString alloc] initWithBytes:text.bytes length:text.length encoding:NSUTF8StringEncoding];
            if (!product) return NO;
        } else if (type == 1712) {
            ASNBytes date;
            if (cancelled || !ASNExpect(&content, 0x16, &date) || content.length || !date.length) return NO;
            cancelled = YES;
        }
    }
    if (!product) return NO;
    if (!cancelled) [products addObject:product];
    return YES;
}

NSSet<NSString *> *StoreReceiptPayloadProducts(NSData *data) {
    if (!data.length || data.length > 8 * 1024 * 1024) return nil;
    ASNBytes encoded = {data.bytes, data.length}, attributes;
    if (!ASNExpect(&encoded, 0x31, &attributes) || encoded.length) return nil;
    NSMutableSet<NSString *> *products = [NSMutableSet set];
    while (attributes.length) {
        uint32_t type; ASNBytes content;
        if (!ASNAttribute(&attributes, &type, &content)) return nil;
        if (type == 17 && !ReceiptPurchase(content, products)) return nil;
    }
    return [products copy];
}

NSSet<NSString *> *StoreReceiptProducts(NSData *data) {
    if (!data.length || data.length > 8 * 1024 * 1024) return nil;
    static const uint8_t signedDataOID[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02};
    static const uint8_t dataOID[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01};
    ASNBytes input = {data.bytes, data.length}, outer, oid, explicit, signedData, version, algorithms, content, payload;
    if (!ASNExpect(&input, 0x30, &outer) || input.length ||
        !ASNExpect(&outer, 0x06, &oid) || oid.length != sizeof(signedDataOID) || memcmp(oid.bytes, signedDataOID, sizeof(signedDataOID)) ||
        !ASNExpect(&outer, 0xa0, &explicit) || outer.length ||
        !ASNExpect(&explicit, 0x30, &signedData) || explicit.length ||
        !ASNExpect(&signedData, 0x02, &version) ||
        !ASNExpect(&signedData, 0x31, &algorithms) ||
        !ASNExpect(&signedData, 0x30, &content) ||
        !ASNExpect(&content, 0x06, &oid) || oid.length != sizeof(dataOID) || memcmp(oid.bytes, dataOID, sizeof(dataOID)) ||
        !ASNExpect(&content, 0xa0, &explicit) || content.length ||
        !ASNExpect(&explicit, 0x04, &payload) || explicit.length) return nil;
    uint32_t ignored;
    if (!ASNInteger(version, &ignored) || !ASNChildren(algorithms)) return nil;
    uint8_t tag; ASNBytes remainder;
    if (!ASNRead(&signedData, &tag, &remainder)) return nil;
    if (tag == 0xa0) {
        if (!ASNChildren(remainder) || !ASNRead(&signedData, &tag, &remainder)) return nil;
    }
    if (tag == 0xa1) {
        if (!ASNChildren(remainder) || !ASNRead(&signedData, &tag, &remainder)) return nil;
    }
    if (tag != 0x31 || signedData.length || !ASNChildren(remainder)) return nil;
    return StoreReceiptPayloadProducts([NSData dataWithBytesNoCopy:(void *)payload.bytes length:payload.length freeWhenDone:NO]);
}
