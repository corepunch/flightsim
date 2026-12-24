#import "LocalPreviewStorage.h"
#import <errno.h>

static BOOL SafeName(NSString *value,BOOL periods) {
    if (!value.length || value.length>160 || [value hasPrefix:@"."] || [value containsString:@".."]) return NO;
    NSString *characters=periods?@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-":
                                  @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-";
    NSCharacterSet *allowed=[NSCharacterSet characterSetWithCharactersInString:characters];
    return [value rangeOfCharacterFromSet:allowed.invertedSet].location==NSNotFound;
}
static BOOL Missing(NSError *error) {
    return ([error.domain isEqual:NSCocoaErrorDomain] &&
            (error.code==NSFileNoSuchFileError || error.code==NSFileReadNoSuchFileError)) ||
           ([error.domain isEqual:NSPOSIXErrorDomain] && error.code==ENOENT);
}
static BOOL SafeItem(NSURL *url,NSString *expectedType) {
    if (!url.isFileURL || ![url.path isEqual:url.URLByResolvingSymlinksInPath.path]) return NO;
    NSError *error=nil;
    NSDictionary *attributes=[NSFileManager.defaultManager attributesOfItemAtPath:url.path error:&error];
    return attributes ? [attributes[NSFileType] isEqual:expectedType] : Missing(error);
}
NSURL *LocalPreviewDirectory(NSURL *applicationSupport,NSString *game,NSString *bundleIdentifier) {
    if (!applicationSupport.isFileURL || !SafeName(game,NO) || !SafeName(bundleIdentifier,YES)) return nil;
    NSURL *base=applicationSupport.URLByResolvingSymlinksInPath;
    NSURL *root=[base URLByAppendingPathComponent:[game stringByAppendingString:@"LocalCharacterPreviews"] isDirectory:YES];
    NSURL *directory=[root URLByAppendingPathComponent:bundleIdentifier isDirectory:YES];
    return SafeItem(directory,NSFileTypeDirectory)?directory:nil;
}
NSURL *LocalPreviewFileURL(NSURL *directory,NSString *filename) {
    if (!SafeName(filename,YES) || !SafeItem(directory,NSFileTypeDirectory)) return nil;
    NSURL *file=[directory URLByAppendingPathComponent:filename];
    return SafeItem(file,NSFileTypeRegular)?file:nil;
}
