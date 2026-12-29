#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// An explicit local-development namespace is separate from the release save
// path even if the same signed executable/bundle is used. Neither function
// creates storage or reads any career/checkpoint contents.
NSURL * _Nullable LocalPreviewDirectory(NSURL * _Nullable applicationSupport,NSString *game,NSString * _Nullable bundleIdentifier);
// Refuse redirected directories/files and present nonregular save items.
// Missing directories/files are valid inputs for an actual new save.
NSURL * _Nullable LocalPreviewFileURL(NSURL * _Nullable directory,NSString *filename);
NS_ASSUME_NONNULL_END
