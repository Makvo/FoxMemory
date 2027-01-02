#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WhisperBridge : NSObject

+ (BOOL)isAvailable;
+ (nullable NSString *)transcribeAudioAtPath:(NSString *)audioPath
                                   modelPath:(NSString *)modelPath
                                    language:(nullable NSString *)language
                                       error:(NSError * _Nullable * _Nullable)error;
+ (void)unloadModel;

@end

NS_ASSUME_NONNULL_END
