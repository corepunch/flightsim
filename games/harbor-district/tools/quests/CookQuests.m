#import "../../cgame/Harbor.h"
#import <JavaScriptCore/JavaScriptCore.h>

static void Fail(NSString *message) __attribute__((noreturn));
static void Fail(NSString *message) {
    fprintf(stderr, "Quest pack: %s\n", message.UTF8String);
    exit(1);
}

static NSData *ReadBounded(NSURL *url, NSUInteger limit) {
    NSNumber *regular = nil;
    if (![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] || !regular.boolValue)
        Fail([NSString stringWithFormat:@"Expected a regular file: %@", url.lastPathComponent]);
    NSError *error = nil;
    NSFileHandle *file = [NSFileHandle fileHandleForReadingFromURL:url error:&error];
    if (!file) Fail(error.localizedDescription);
    NSData *data = [file readDataUpToLength:limit+1 error:&error];
    [file closeFile];
    if (error) Fail(error.localizedDescription);
    if (data.length > limit)
        Fail([NSString stringWithFormat:@"%@ exceeds %lu bytes", url.lastPathComponent, (unsigned long)limit]);
    return data ?: NSData.data;
}

static NSData *Evaluate(NSURL *source) {
    NSString *script = [[NSString alloc] initWithData:ReadBounded(source, 65536) encoding:NSUTF8StringEncoding];
    if (!script) Fail(@"Quest script must use UTF-8");

    // No host objects, filesystem, network or import callbacks.
    JSContext *context = [JSContext new];
    if (!context) Fail(@"Could not start JavaScriptCore");
    __block NSString *exception = nil;
    context.exceptionHandler = ^(JSContext *ctx, JSValue *value) {
        exception = value.toString ?: @"Unknown JavaScript error";
    };
    JSValue *stringify = [context evaluateScript:@"JSON.stringify"];
    JSValue *value = [context evaluateScript:script withSourceURL:source];
    JSValue *json = value.isArray ? [stringify callWithArguments:@[value]] : nil;
    if (exception) Fail([@"JavaScript: " stringByAppendingString:exception]);
    if (!json || json.isUndefined) Fail(@"The script's final value must be an array of quest definitions");
    NSData *input = [json.toString dataUsingEncoding:NSUTF8StringEncoding];
    if (input.length > 131072) Fail(@"Quest output exceeds 128 KiB");
    return input;
}

static void ValidatePackSize(NSArray *custom) {
    if (![custom isKindOfClass:NSArray.class] || !custom.count || custom.count > 32)
        Fail(@"A quest pack needs 1–32 quests");
    for (NSDictionary *mission in custom) {
        if (![mission isKindOfClass:NSDictionary.class]) Fail(@"Expected a quest object");
        if ([mission[@"steps"] isKindOfClass:NSArray.class] && [mission[@"steps"] count] > 48)
            Fail(@"A quest pack allows up to 48 steps per quest");
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3 && argc != 4) Fail(@"Expected author.js, stock missions JSON, and optional cooked map directory");
        NSData *input = Evaluate([NSURL fileURLWithPath:@(argv[1])]);
        NSError *error = nil;
        NSArray *custom = [NSJSONSerialization JSONObjectWithData:input options:0 error:&error];
        if (!custom) Fail(error.localizedDescription);
        ValidatePackSize(custom);
        NSData *stock = ReadBounded([NSURL fileURLWithPath:@(argv[2])], 131072);
        NSURL *directory = argc == 4 ? [NSURL fileURLWithPath:@(argv[3]) isDirectory:YES] : nil;
        HWorld *world = [[HWorld alloc] initWithDirectory:directory content:stock error:&error];
        if (![world installQuestPack:input error:&error])
            Fail([@"Game rejected quest content: " stringByAppendingString:error.localizedDescription]);
        NSJSONWritingOptions format = NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes;
        NSData *output = [NSJSONSerialization dataWithJSONObject:custom options:format error:&error];
        if (!output) Fail(error.localizedDescription);
        if (fwrite(output.bytes, 1, output.length, stdout) != output.length || putchar('\n') == EOF) return 1;
    }
    return 0;
}
