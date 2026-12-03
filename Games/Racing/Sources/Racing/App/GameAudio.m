#import "../Racing.h"

static NSString *const SoundKey = @"audio.enabled";
static NSString *const MenuTrack = @"music-menu-pit-lane";

@implementation GameAudio {
    BOOL _sceneActive, _interrupted, _racing, _racePaused, _isEnabled;
    BOOL _engineLoaded, _skidLoaded, _impactLoaded;
    NSUInteger _nextRaceTrack;
    NSString *_track;
    AVAudioPlayer *_music, *_engine, *_skid, *_impact;
    id _interruptionObserver;
}
+ (GameAudio *)shared {
    static GameAudio *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [GameAudio new]; });
    return shared;
}
+ (AVAudioPlayer *)player:(NSString *)name
                extension:(NSString *)extension
                     loop:(BOOL)loop
           adjustableRate:(BOOL)adjustableRate {
    NSURL *url = [NSBundle.mainBundle URLForResource:name withExtension:extension subdirectory:@"Audio"];
    if (!url) return nil;
    AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithContentsOfURL:url error:nil];
    player.numberOfLoops = loop ? -1 : 0;
    player.enableRate = adjustableRate;
    player.volume = 0;
    return player;
}
- (instancetype)init {
    if ((self = [super init])) {
        _track = MenuTrack;
        id enabled = [NSUserDefaults.standardUserDefaults objectForKey:SoundKey];
        _isEnabled = enabled ? [enabled boolValue] : YES;
        AVAudioSession *session = AVAudioSession.sharedInstance;
        [session setCategory:AVAudioSessionCategoryAmbient error:nil];
        __weak typeof(self) weakSelf = self;
        _interruptionObserver = [NSNotificationCenter.defaultCenter
            addObserverForName:AVAudioSessionInterruptionNotification
                        object:session
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *notification) {
                        NSNumber *value = notification.userInfo[AVAudioSessionInterruptionTypeKey];
                        if (!value) return;
                        typeof(self) self = weakSelf;
                        if (!self) return;
                        self->_interrupted =
                            value.unsignedIntegerValue == AVAudioSessionInterruptionTypeBegan;
                        [self updatePlayback];
                    }];
    }
    return self;
}
- (void)dealloc {
    if (_interruptionObserver) [NSNotificationCenter.defaultCenter removeObserver:_interruptionObserver];
}
- (BOOL)isEnabled {
    return _isEnabled;
}
- (void)setIsEnabled:(BOOL)enabled {
    _isEnabled = enabled;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:SoundKey];
    [self updatePlayback];
}
- (AVAudioPlayer *)engine {
    if (!_engineLoaded) {
        _engineLoaded = YES;
        _engine = [GameAudio player:@"engine" extension:@"m4a" loop:YES adjustableRate:YES];
    }
    return _engine;
}
- (AVAudioPlayer *)skid {
    if (!_skidLoaded) {
        _skidLoaded = YES;
        _skid = [GameAudio player:@"skid" extension:@"m4a" loop:YES adjustableRate:NO];
    }
    return _skid;
}
- (AVAudioPlayer *)impact {
    if (!_impactLoaded) {
        _impactLoaded = YES;
        _impact = [GameAudio player:@"impact" extension:@"m4a" loop:NO adjustableRate:NO];
    }
    return _impact;
}
- (BOOL)canPlay {
    return _isEnabled && _sceneActive && !_interrupted && !_racePaused;
}
- (void)setSceneActive:(BOOL)active {
    _sceneActive = active;
    if (active) _interrupted = NO;
    [self updatePlayback];
}
- (void)startRace {
    static NSArray<NSString *> *tracks;
    static dispatch_once_t once;
    dispatch_once(&once,
                  ^{ tracks = @[ @"music-race-redline", @"music-race-apex", @"music-race-slipstream" ]; });
    _racing = YES;
    _racePaused = NO;
    [self stopEffects];
    [self selectTrack:tracks[_nextRaceTrack]];
    _nextRaceTrack = (_nextRaceTrack + 1) % tracks.count;
}
- (void)endRace {
    _racing = NO;
    _racePaused = NO;
    [self stopEffects];
    [self selectTrack:MenuTrack];
}
- (void)setRacePaused:(BOOL)paused {
    _racePaused = paused;
    [self updatePlayback];
}
- (void)updateCarSpeed:(float)speed
              skidding:(float)skidding
              boosting:(BOOL)boosting
         engineRunning:(BOOL)engineRunning {
    if (!self.canPlay || !_racing) return;
    if (!engineRunning) {
        [self.engine pause];
        [self.skid pause];
        return;
    }
    AVAudioPlayer *engine = self.engine;
    engine.rate = 0.75f + 0.60f * speed + (boosting ? 0.12f : 0);
    float volume = 0.10f + 0.20f * speed + (boosting ? 0.06f : 0);
    engine.volume += 0.20f * (volume - engine.volume);
    if (!engine.playing) [engine play];
    AVAudioPlayer *skid = self.skid;
    skid.volume += 0.24f * (0.32f * skidding - skid.volume);
    if (skid.volume > 0.008f) {
        if (!skid.playing) [skid play];
    } else if (skid.playing)
        [skid pause];
}
- (void)playImpactStrength:(float)strength {
    if (!self.canPlay || !_racing) return;
    AVAudioPlayer *impact = self.impact;
    if (!impact || (impact.playing && impact.currentTime <= 0.2)) return;
    impact.volume = fminf(0.7f, 0.16f + 0.027f * strength);
    impact.currentTime = 0;
    [impact play];
}
- (void)selectTrack:(NSString *)name {
    if (![_track isEqualToString:name]) {
        [_music stop];
        _music = nil;
        _track = name;
    }
    [self updatePlayback];
}
- (void)updatePlayback {
    if (!self.canPlay) {
        [_music pause];
        if (_racing) [self stopEffects];
        return;
    }
    if (!_music) _music = [GameAudio player:_track extension:@"mp3" loop:YES adjustableRate:NO];
    _music.volume = _racing ? 0.40f : 0.52f;
    if (!_music.playing) [_music play];
}
- (void)stopEffects {
    for (AVAudioPlayer *player in
         @[ (id)self.engine ?: NSNull.null, (id)self.skid ?: NSNull.null, (id)self.impact ?: NSNull.null ]) {
        if ((id)player == NSNull.null) continue;
        [player pause];
        player.currentTime = 0;
        player.volume = 0;
    }
}
@end
