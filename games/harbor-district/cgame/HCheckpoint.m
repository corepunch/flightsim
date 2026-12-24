#import "LocalPreviewStorage.h"
#import "Harbor.h"
#import <CommonCrypto/CommonDigest.h>
#include <errno.h>

static const NSUInteger HCheckpointLimit = 32 * 1024;
static BOOL MissingFile(NSError *error) {
    return ([error.domain isEqual:NSCocoaErrorDomain] &&
        (error.code==NSFileNoSuchFileError || error.code==NSFileReadNoSuchFileError)) ||
        ([error.domain isEqual:NSPOSIXErrorDomain] && error.code==ENOENT);
}

BOOL HCheckpointInteger(id value, NSUInteger maximum, NSUInteger *out) {
    if (!HNumber(value)) return NO;
    double n = [value doubleValue];
    // JSON's exactly representable integer range also avoids an undefined
    // double-to-NSUInteger conversion at the rounded 2^64 boundary.
    if (n < 0 || n > 9007199254740991.0 || n > (double)maximum || floor(n) != n) return NO;
    if (out) *out = (NSUInteger)n;
    return YES;
}
BOOL HCheckpointKeys(id value, NSArray<NSString *> *required, NSArray<NSString *> *optional) {
    if (![value isKindOfClass:NSDictionary.class]) return NO;
    NSSet *keys = [NSSet setWithArray:[value allKeys]];
    return [[NSSet setWithArray:required] isSubsetOfSet:keys] &&
           [keys isSubsetOfSet:[NSSet setWithArray:[required arrayByAddingObjectsFromArray:optional]]];
}
NSString *HCheckpointIdentity(NSArray *definitions, NSString *map) {
    NSData *canonical = [NSJSONSerialization dataWithJSONObject:@{@"map":map, @"campaign":definitions}
        options:NSJSONWritingSortedKeys error:NULL];
    if (!canonical || canonical.length > UINT32_MAX) return nil;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(canonical.bytes,(CC_LONG)canonical.length,hash);
    NSMutableString *hex = [NSMutableString stringWithCapacity:2*sizeof(hash)];
    for (NSUInteger i=0;i<sizeof(hash);++i) [hex appendFormat:@"%02x",hash[i]];
    return hex;
}

// The save remains local to this game and exact campaign. On tvOS, only
// the small defaults database is persistent (ordinary files are purgeable).
// On Mac/iOS use an atomic file so a failed I/O never truncates the previous
// save. Explicit directories serve disposable reviews and validated local previews.
@implementation HCheckpointStore {
    NSURL *_file;
    BOOL _strictDirectory;
#if TARGET_OS_TV
    NSString *_defaultsKey;
#endif
}
- (instancetype)initWithIdentity:(NSString *)identity directory:(NSURL *)directory {
    return [self initWithIdentity:identity directory:directory strictDirectory:NO];
}
- (instancetype)initWithIdentity:(NSString *)identity directory:(NSURL *)directory strictDirectory:(BOOL)strict {
    if (!(self=[super init]) || (strict&&!directory)) return nil;
    _strictDirectory=strict;
    if (identity.length != 64 || [identity rangeOfCharacterFromSet:
        [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location != NSNotFound) return nil;
    _identity=[identity copy];
#if TARGET_OS_TV
    if (!directory) {
        _defaultsKey=[@"HarborDistrict.MissionCheckpoint." stringByAppendingString:_identity];
        return self;
    }
#endif
    NSURL *root=directory;
    if (!root) {
        root=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        NSString *bundle=NSBundle.mainBundle.bundleIdentifier ?: @"com.corepunch.flightsim";
        root=[[root URLByAppendingPathComponent:bundle isDirectory:YES] URLByAppendingPathComponent:@"HarborDistrict" isDirectory:YES];
    }
    if (!root) return nil;
    NSString *filename=[_identity stringByAppendingPathExtension:@"json"];
    if (_strictDirectory) {
        _file=LocalPreviewFileURL(root,filename);
        if (!_file || ![NSFileManager.defaultManager createDirectoryAtURL:root
            withIntermediateDirectories:YES attributes:nil error:NULL] ||
            !LocalPreviewFileURL(root,filename)) return nil;
    } else _file=[root URLByAppendingPathComponent:filename];
    return self;
}
- (BOOL)strictPathValid:(NSError **)error {
    if (!_strictDirectory || LocalPreviewFileURL(_file.URLByDeletingLastPathComponent,_file.lastPathComponent)) return YES;
    return HInvalid(error,@"Local preview checkpoint path is redirected or unavailable");
}
- (NSDictionary *)read:(NSError **)error {
    if (![self strictPathValid:error]) return nil;
    NSData *data=nil;
#if TARGET_OS_TV
    if (_defaultsKey) {
        id stored=[NSUserDefaults.standardUserDefaults objectForKey:_defaultsKey];
        if (!stored) return nil;
        if (![stored isKindOfClass:NSData.class]) { HInvalid(error,@"Invalid checkpoint data");return nil; }
        data=stored;
    } else
#endif
    {
        NSError *local=nil;
        // Fresh attributes, no NSURL resource-value cache. A symlink or
        // directory is not a checkpoint, even if its target contains JSON.
        NSDictionary *attributes=[NSFileManager.defaultManager attributesOfItemAtPath:_file.path error:&local];
        if (!attributes) {
            if (!MissingFile(local)) {
                if (error) *error=local;
            }
            return nil;
        }
        if (![attributes[NSFileType] isEqual:NSFileTypeRegular] || [attributes[NSFileSize] unsignedLongLongValue]>HCheckpointLimit) {
            HInvalid(error,@"Checkpoint is not a small regular file");return nil;
        }
        data=[NSData dataWithContentsOfURL:_file options:0 error:error];
        if (!data) return nil;
    }
    if (!data.length || data.length>HCheckpointLimit) {HInvalid(error,@"Invalid checkpoint size");return nil;}
    id root=[NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    NSUInteger version=0;
    if (!HCheckpointKeys(root,@[@"version",@"identity",@"world"],@[]) ||
        !HCheckpointInteger(root[@"version"],1,&version) || version!=1 ||
        ![_identity isEqual:root[@"identity"]] || ![root[@"world"] isKindOfClass:NSDictionary.class]) {
        HInvalid(error,@"Checkpoint format or campaign does not match");return nil;
    }
    return root[@"world"];
}
- (BOOL)write:(NSDictionary *)world error:(NSError **)error {
    if (![self strictPathValid:error]) return NO;
    if (![world isKindOfClass:NSDictionary.class]) return HInvalid(error,@"Expected validated checkpoint world");
    NSDictionary *root=@{@"version":@1,@"identity":_identity,@"world":world};
    if (![NSJSONSerialization isValidJSONObject:root]) return HInvalid(error,@"Checkpoint contains invalid values");
    NSData *data=[NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingSortedKeys error:error];
    if (!data) return NO;
    if (data.length>HCheckpointLimit) return HInvalid(error,@"Checkpoint exceeds storage limit");
#if TARGET_OS_TV
    if (_defaultsKey) {
        [NSUserDefaults.standardUserDefaults setObject:data forKey:_defaultsKey];
        return YES;
    }
#endif
    NSFileManager *files=NSFileManager.defaultManager;
    if (![files createDirectoryAtURL:_file.URLByDeletingLastPathComponent
         withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSError *local=nil;
    NSDictionary *existing=[files attributesOfItemAtPath:_file.path error:&local];
    if (existing && ![existing[NSFileType] isEqual:NSFileTypeRegular])
        return HInvalid(error,@"Refusing to replace non-regular checkpoint");
    if (!existing && !MissingFile(local)) {if(error)*error=local;return NO;}
    return [data writeToURL:_file options:NSDataWritingAtomic error:error];
}
- (BOOL)clear:(NSError **)error {
    if (![self strictPathValid:error]) return NO;
#if TARGET_OS_TV
    if (_defaultsKey) {[NSUserDefaults.standardUserDefaults removeObjectForKey:_defaultsKey];return YES;}
#endif
    NSError *local=nil;
    if ([NSFileManager.defaultManager removeItemAtURL:_file error:&local]) return YES;
    if (MissingFile(local)) return YES;
    if (error) *error=local;
    return NO;
}
@end
