#include <jni.h>
#include <string>
#include <vector>
#include <mutex>
#include "whisper.h"

static std::mutex g_whisper_mutex;
static std::string g_whisper_model_path;
static struct whisper_context *g_whisper_ctx = nullptr;

static void fox_whisper_unload_locked() {
    if (g_whisper_ctx != nullptr) {
        whisper_free(g_whisper_ctx);
        g_whisper_ctx = nullptr;
    }
    g_whisper_model_path.clear();
}

static std::string jstring_to_utf8(JNIEnv *env, jstring s) {
    if (s == nullptr) return "";
    const char *chars = env->GetStringUTFChars(s, nullptr);
    if (!chars) return "";
    std::string out(chars);
    env->ReleaseStringUTFChars(s, chars);
    return out;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_ming_foxmemory_WhisperBridge_nativeIsAvailable(JNIEnv *, jobject) {
    return JNI_TRUE;
}

extern "C" JNIEXPORT void JNICALL
Java_com_ming_foxmemory_WhisperBridge_nativeUnload(JNIEnv *, jobject) {
    std::lock_guard<std::mutex> lock(g_whisper_mutex);
    fox_whisper_unload_locked();
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_ming_foxmemory_WhisperBridge_nativeTranscribe(
    JNIEnv *env,
    jobject,
    jstring jModelPath,
    jfloatArray jSamples,
    jstring jLanguage
) {
    std::string model_path = jstring_to_utf8(env, jModelPath);
    std::string language = jstring_to_utf8(env, jLanguage);
    if (model_path.empty()) {
        return env->NewStringUTF("ERROR: 模型路径为空");
    }
    if (jSamples == nullptr) {
        return env->NewStringUTF("ERROR: 音频数据为空");
    }

    const jsize n_samples = env->GetArrayLength(jSamples);
    if (n_samples <= 0) {
        return env->NewStringUTF("ERROR: 音频采样为空");
    }

    std::vector<float> pcm((size_t)n_samples);
    env->GetFloatArrayRegion(jSamples, 0, n_samples, pcm.data());

    std::lock_guard<std::mutex> lock(g_whisper_mutex);
    if (g_whisper_ctx == nullptr || g_whisper_model_path != model_path) {
        fox_whisper_unload_locked();
        struct whisper_context_params cparams = whisper_context_default_params();
        cparams.use_gpu = false; // CPU backend on Android arm64-v8a
        struct whisper_context *ctx = whisper_init_from_file_with_params(model_path.c_str(), cparams);
        if (ctx == nullptr) {
            return env->NewStringUTF("ERROR: 无法加载本地 Whisper 模型文件");
        }
        g_whisper_ctx = ctx;
        g_whisper_model_path = model_path;
    }

    struct whisper_full_params wparams = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    wparams.print_realtime = false;
    wparams.print_progress = false;
    wparams.print_timestamps = false;
    wparams.print_special = false;
    wparams.translate = false;
    wparams.n_threads = 4;
    wparams.language = language.empty() ? "zh" : language.c_str();
    wparams.no_context = true;
    wparams.single_segment = false;

    int rc = whisper_full(g_whisper_ctx, wparams, pcm.data(), (int)pcm.size());
    if (rc != 0) {
        return env->NewStringUTF("ERROR: 离线语音识别推理失败");
    }

    std::string combined;
    const int n_segments = whisper_full_n_segments(g_whisper_ctx);
    for (int i = 0; i < n_segments; ++i) {
        const char *seg = whisper_full_get_segment_text(g_whisper_ctx, i);
        if (seg) {
            combined += seg;
        }
    }

    return env->NewStringUTF(combined.c_str());
}
