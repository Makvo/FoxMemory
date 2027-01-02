#import <Foundation/Foundation.h>
#import "WhisperBridge.h"

NS_ASSUME_NONNULL_BEGIN

@interface LlamaBridge : NSObject

+ (BOOL)isAvailable;
+ (nullable NSString *)generateWithModelPath:(NSString *)modelPath
                                systemPrompt:(NSString *)systemPrompt
                                  userPrompt:(NSString *)userPrompt
                                   maxTokens:(NSInteger)maxTokens
                                       error:(NSError * _Nullable * _Nullable)error;
+ (nullable NSString *)generateWithModelPath:(NSString *)modelPath
                                systemPrompt:(NSString *)systemPrompt
                                  userPrompt:(NSString *)userPrompt
                                   maxTokens:(NSInteger)maxTokens
                                    onUpdate:(void (^ _Nullable)(NSString *partialText))onUpdate
                                       error:(NSError * _Nullable * _Nullable)error;
+ (nullable NSArray<NSNumber *> *)embedTextWithModelPath:(NSString *)modelPath
                                                    text:(NSString *)text
                                                   error:(NSError * _Nullable * _Nullable)error;
+ (void)unloadEmbeddingModel;
+ (void)unloadModel;

@end

NS_ASSUME_NONNULL_END
