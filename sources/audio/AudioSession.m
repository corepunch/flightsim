#import "Audio.h"

#if TARGET_OS_IOS || TARGET_OS_TV
#import <AVFoundation/AVFoundation.h>

BOOL AudioSessionConfigureAmbient(NSError **error) {
    return [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryAmbient error:error];
}

void AudioSessionActivate(void) {
    [AVAudioSession.sharedInstance setActive:YES error:nil];
}

id AudioSessionObserveInterruptions(NSOperationQueue *queue, void (^changed)(BOOL interrupted)) {
    return [NSNotificationCenter.defaultCenter addObserverForName:AVAudioSessionInterruptionNotification
                                                           object:AVAudioSession.sharedInstance
                                                            queue:queue
                                                       usingBlock:^(NSNotification *note) {
        NSNumber *type = note.userInfo[AVAudioSessionInterruptionTypeKey];
        if (type) changed(type.unsignedIntegerValue == AVAudioSessionInterruptionTypeBegan);
    }];
}
#endif
