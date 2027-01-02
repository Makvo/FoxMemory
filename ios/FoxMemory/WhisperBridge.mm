#import "WhisperBridge.h"
#import <AVFoundation/AVFoundation.h>

#if __has_include("whisper.h")
#import "whisper.h"
#define FOX_WHISPER_ENABLED 1
#else
#define FOX_WHISPER_ENABLED 0
#endif

#include <mutex>
#include <string>
#include <vector>

static NSError *fox_whisper_error(NSString *message, NSInteger code) {
    return [NSError errorWithDomain:@"com.ming.foxmemory.whisper"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"未知语音转写错误"}];
}

#if FOX_WHISPER_ENABLED
static std::mutex g_whisper_mutex;
static std::string g_whisper_model_path;
static struct whisper_context *g_whisper_ctx = nullptr;

static void fox_whisper_unload_locked(void) {
    if (g_whisper_ctx != nullptr) {
        whisper_free(g_whisper_ctx);
        g_whisper_ctx = nullptr;
    }
    g_whisper_model_path.clear();
}

static bool fox_whisper_ensure_loaded_locked(const std::string &model_path, NSString **outError) {
    if (g_whisper_ctx != nullptr && g_whisper_model_path == model_path) {
        return true;
    }
    fox_whisper_unload_locked();

    struct whisper_context_params cparams = whisper_context_default_params();
    cparams.use_gpu = true;

    struct whisper_context *ctx = whisper_init_from_file_with_params(model_path.c_str(), cparams);
    if (ctx == nullptr) {
        cparams.use_gpu = false;
        ctx = whisper_init_from_file_with_params(model_path.c_str(), cparams);
    }
    if (ctx == nullptr) {
        if (outError) {
            *outError = @"无法加载本地 Whisper 模型文件，请确认文件为 .bin GGML 格式且完整。";
        }
        return false;
    }
    g_whisper_ctx = ctx;
    g_whisper_model_path = model_path;
    return true;
}

static bool fox_decode_audio_to_16k_mono_pcm(NSString *audioPath, std::vector<float> &outSamples, NSString **outError) {
    NSURL *url = [NSURL fileURLWithPath:audioPath];
    NSError *fileErr = nil;
    AVAudioFile *audioFile = [[AVAudioFile alloc] initForReading:url error:&fileErr];
    if (!audioFile || fileErr) {
        if (outError) {
            *outError = @"无法读取该音频文件（若为专有编码需先转码为 WAV/M4A）。";
        }
        return false;
    }

    AVAudioFormat *inFormat = audioFile.processingFormat;
    AVAudioFormat *outFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                                sampleRate:16000.0
                                                                  channels:1
                                                               interleaved:NO];
    AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:inFormat toFormat:outFormat];
    if (!converter) {
        if (outError) {
            *outError = @"无法创建音频采样率转换器。";
        }
        return false;
    }

    const AVAudioFrameCount chunkFrames = 4096;
    AVAudioPCMBuffer *inputBuffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:inFormat frameCapacity:chunkFrames];
    outSamples.clear();
    outSamples.reserve((size_t)(audioFile.length * (16000.0 / inFormat.sampleRate)) + 16000);

    __block BOOL inputDone = NO;
    while (!inputDone) {
        AVAudioPCMBuffer *outputBuffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:outFormat frameCapacity:chunkFrames];
        NSError *convErr = nil;
        __block BOOL didProvide = NO;
        AVAudioConverterOutputStatus status = [converter convertToBuffer:outputBuffer
                                                                   error:&convErr
                                                      withInputFromBlock:^AVAudioBuffer * _Nullable(AVAudioPacketCount inNumberOfPackets, AVAudioConverterInputStatus * _Nonnull outStatus) {
            if (didProvide) {
                *outStatus = AVAudioConverterInputStatus_NoDataNow;
                return nil;
            }
            NSError *readErr = nil;
            BOOL ok = [audioFile readIntoBuffer:inputBuffer frameCount:inNumberOfPackets error:&readErr];
            if (!ok || inputBuffer.frameLength == 0 || readErr) {
                inputDone = YES;
                *outStatus = AVAudioConverterInputStatus_EndOfStream;
                return nil;
            }
            didProvide = YES;
            *outStatus = AVAudioConverterInputStatus_HaveData;
            return inputBuffer;
        }];

        if (outputBuffer.frameLength > 0 && outputBuffer.floatChannelData != nullptr) {
            const float *src = outputBuffer.floatChannelData[0];
            outSamples.insert(outSamples.end(), src, src + outputBuffer.frameLength);
        }
        if (convErr || status == AVAudioConverterOutputStatus_Error || status == AVAudioConverterOutputStatus_EndOfStream) {
            break;
        }
    }

    if (outSamples.empty()) {
        if (outError) {
            *outError = @"音频解码结果为空。";
        }
        return false;
    }
    return true;
}
#endif

@implementation WhisperBridge

+ (BOOL)isAvailable {
    return FOX_WHISPER_ENABLED ? YES : NO;
}

+ (void)unloadModel {
#if FOX_WHISPER_ENABLED
    std::lock_guard<std::mutex> lock(g_whisper_mutex);
    fox_whisper_unload_locked();
#endif
}

+ (nullable NSString *)transcribeAudioAtPath:(NSString *)audioPath
                                   modelPath:(NSString *)modelPath
                                    language:(nullable NSString *)language
                                       error:(NSError * _Nullable * _Nullable)error {
#if !FOX_WHISPER_ENABLED
    if (error) {
        *error = fox_whisper_error(@"当前安装包尚未链接 whisper.xcframework。请在 Mac 运行 ios/scripts/build_whisper_xcframework.sh 并将其加入 Xcode 工程。", -100);
    }
    return nil;
#else
    if (audioPath.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:audioPath]) {
        if (error) *error = fox_whisper_error(@"语音文件不存在。", -1);
        return nil;
    }
    if (modelPath.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:modelPath]) {
        if (error) *error = fox_whisper_error(@"本地 Whisper 模型文件不存在。", -2);
        return nil;
    }

    std::vector<float> pcm;
    NSString *decodeErr = nil;
    if (!fox_decode_audio_to_16k_mono_pcm(audioPath, pcm, &decodeErr)) {
        if (error) *error = fox_whisper_error(decodeErr, -3);
        return nil;
    }

    std::lock_guard<std::mutex> lock(g_whisper_mutex);
    NSString *loadErr = nil;
    if (!fox_whisper_ensure_loaded_locked([modelPath UTF8String], &loadErr)) {
        if (error) *error = fox_whisper_error(loadErr, -4);
        return nil;
    }

    struct whisper_full_params wparams = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    wparams.print_realtime = false;
    wparams.print_progress = false;
    wparams.print_timestamps = false;
    wparams.print_special = false;
    wparams.translate = false;
    wparams.n_threads = 4;
    wparams.language = (language.length > 0) ? [language UTF8String] : "zh";
    wparams.no_context = true;
    wparams.single_segment = false;

    int rc = whisper_full(g_whisper_ctx, wparams, pcm.data(), (int)pcm.size());
    if (rc != 0) {
        if (error) *error = fox_whisper_error(@"离线语音识别推理失败。", -5);
        return nil;
    }

    std::string combined;
    const int n_segments = whisper_full_n_segments(g_whisper_ctx);
    for (int i = 0; i < n_segments; ++i) {
        const char *seg = whisper_full_get_segment_text(g_whisper_ctx, i);
        if (seg) {
            combined += seg;
        }
    }

    NSString *result = [NSString stringWithUTF8String:combined.c_str()] ?: @"";
    return [result stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
#endif
}

@end
