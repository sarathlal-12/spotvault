#import "AudioSource.h"
#import "IndexedPlayerItem.h"
#import <AVFoundation/AVFoundation.h>
#if TARGET_OS_OSX
#import <FlutterMacOS/FlutterMacOS.h>
#else
#import <Flutter/Flutter.h>
#endif

@interface IndexedAudioSource : AudioSource

// SpotVault: created the first time it is needed (see hasPlayerItem).
@property (readonly, nonatomic) IndexedPlayerItem *playerItem;
// SpotVault: false until playerItem has been created. Check this before
// reading playerItem for a source that isn't about to play.
@property (readonly, nonatomic) BOOL hasPlayerItem;
@property (readonly, nonatomic) IndexedPlayerItem *playerItem2;
@property (readwrite, nonatomic) CMTime duration;
@property (readonly, nonatomic) CMTime position;
@property (readonly, nonatomic) CMTime bufferedPosition;
@property (readonly, nonatomic) BOOL isAttached;

- (void)onStatusChanged:(AVPlayerItemStatus)status;
- (void)attach:(AVQueuePlayer *)player initialPos:(CMTime)initialPos;
- (void)play:(AVQueuePlayer *)player;
- (void)pause:(AVQueuePlayer *)player;
- (void)stop:(AVQueuePlayer *)player;
- (void)seek:(CMTime)position;
- (void)seek:(CMTime)position completionHandler:(void (^)(BOOL))completionHandler;
- (void)preparePlayerItem2;
- (void)flip;
- (void)applyPreferredForwardBufferDuration;
- (void)applyCanUseNetworkResourcesForLiveStreamingWhilePaused;
- (void)applyPreferredPeakBitRate;

@end
