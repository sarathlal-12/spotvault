#import <AVFoundation/AVFoundation.h>

@class IndexedAudioSource;

@interface IndexedPlayerItem : AVPlayerItem

@property (readwrite, nonatomic, weak) IndexedAudioSource *audioSource;
// SpotVault: whether AudioPlayer is observing this item.
@property (readwrite, nonatomic) BOOL observed;

@end
