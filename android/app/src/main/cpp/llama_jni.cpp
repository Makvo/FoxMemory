#include <jni.h>
#include <string>
#include <vector>
#include <mutex>
#include <algorithm>
#include <cmath>
#include "llama.h"

static std::mutex g_llama_mutex;
static bool g_backend_initialized = false;
static std::string g_loaded_model_path;
static struct llama_model *g_model = nullptr;
static struct llama_context *g_ctx = nullptr;

static std::mutex g_embed_mutex;
static std::string g_loaded_embed_model_path;
static struct llama_model *g_embed_model = nullptr;
static struct llama_context *g_embed_ctx = nullptr;
static int g_embed_n_ctx = 512;

static void fox_unload_embed_locked() {
    if (g_embed_ctx != nullptr) {
        llama_free(g_embed_ctx);
        g_embed_ctx = nullptr;
    }
    if (g_embed_model != nullptr) {
        llama_model_free(g_embed_model);
        g_embed_model = nullptr;
    }
    g_loaded_embed_model_path.clear();
}

static void fox_unload_locked() {
    if (g_ctx != nullptr) {
        llama_free(g_ctx);
        g_ctx = nullptr;
    }
    if (g_model != nullptr) {
        llama_model_free(g_model);
        g_model = nullptr;
    }
    g_loaded_model_path.clear();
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
Java_com_ming_foxmemory_LlamaNative_nativeIsAvailable(JNIEnv *, jobject) {
    return JNI_TRUE;
}

extern "C" JNIEXPORT void JNICALL
Java_com_ming_foxmemory_LlamaNative_nativeUnload(JNIEnv *, jobject) {
    std::lock_guard<std::mutex> lock(g_llama_mutex);
    fox_unload_locked();
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_ming_foxmemory_LlamaNative_nativeGenerate(
    JNIEnv *env,
    jobject,
    jstring jModelPath,
    jstring jSystemPrompt,
    jstring jUserPrompt,
    jint maxTokens
) {
    std::string model_path = jstring_to_utf8(env, jModelPath);
    std::string system_prompt = jstring_to_utf8(env, jSystemPrompt);
    std::string user_prompt = jstring_to_utf8(env, jUserPrompt);
    if (model_path.empty()) {
        return env->NewStringUTF("ERROR: 模型路径为空");
    }

    std::lock_guard<std::mutex> lock(g_llama_mutex);
    if (!g_backend_initialized) {
        llama_backend_init();
        g_backend_initialized = true;
    }

    if (g_model == nullptr || g_ctx == nullptr || g_loaded_model_path != model_path) {
        fox_unload_locked();
        struct llama_model_params mparams = llama_model_default_params();
        mparams.n_gpu_layers = 0; // CPU backend on Android arm64-v8a
        struct llama_model *model = llama_model_load_from_file(model_path.c_str(), mparams);
        if (model == nullptr) {
            return env->NewStringUTF("ERROR: 无法加载本地 .gguf 模型文件");
        }
        struct llama_context_params cparams = llama_context_default_params();
        cparams.n_ctx = 2048;
        cparams.n_batch = 512;
        cparams.n_threads = 4;
        cparams.n_threads_batch = 4;
        struct llama_context *ctx = llama_init_from_model(model, cparams);
        if (ctx == nullptr) {
            llama_model_free(model);
            return env->NewStringUTF("ERROR: 初始化推理上下文失败");
        }
        g_model = model;
        g_ctx = ctx;
        g_loaded_model_path = model_path;
    }

    llama_memory_clear(llama_get_memory(g_ctx), true);
    const struct llama_vocab *vocab = llama_model_get_vocab(g_model);
    if (vocab == nullptr) {
        return env->NewStringUTF("ERROR: 无法读取模型词表");
    }

    std::string prompt = "<|im_start|>system\n";
    prompt += system_prompt.empty() ? "你是一个温暖、简洁的本地记忆助手。请使用简体中文回答。" : system_prompt;
    prompt += "<|im_end|>\n<|im_start|>user\n";
    prompt += user_prompt;
    prompt += "<|im_end|>\n<|im_start|>assistant\n";

    std::vector<llama_token> tokens(std::max<size_t>(64, prompt.size() + 16));
    int n_tokens = llama_tokenize(vocab, prompt.c_str(), (int32_t)prompt.size(), tokens.data(), (int32_t)tokens.size(), true, true);
    if (n_tokens < 0) {
        tokens.resize((size_t)(-n_tokens) + 8);
        n_tokens = llama_tokenize(vocab, prompt.c_str(), (int32_t)prompt.size(), tokens.data(), (int32_t)tokens.size(), true, true);
    }
    if (n_tokens <= 0) {
        return env->NewStringUTF("ERROR: 提示词分词失败");
    }
    tokens.resize((size_t)n_tokens);

    const int n_ctx = 2048;
    const int n_predict = std::min(std::max((int)maxTokens, 32), 512);
    if (n_tokens > n_ctx - n_predict - 8) {
        int keep = std::max(64, n_ctx - n_predict - 8);
        tokens.erase(tokens.begin(), tokens.end() - keep);
        n_tokens = (int)tokens.size();
    }

    const int batch_size = 512;
    for (int pos = 0; pos < n_tokens; pos += batch_size) {
        const int chunk = std::min(batch_size, n_tokens - pos);
        struct llama_batch prompt_batch = llama_batch_get_one(tokens.data() + pos, chunk);
        if (llama_decode(g_ctx, prompt_batch) != 0) {
            return env->NewStringUTF("ERROR: 提示词解码失败");
        }
    }

    struct llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    struct llama_sampler *smpl = llama_sampler_chain_init(sparams);
    llama_sampler_chain_add(smpl, llama_sampler_init_top_p(0.9f, 1));
    llama_sampler_chain_add(smpl, llama_sampler_init_temp(0.45f));
    llama_sampler_chain_add(smpl, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));

    std::string output;
    char piece_buf[256];
    for (int i = 0; i < n_predict; ++i) {
        llama_token token = llama_sampler_sample(smpl, g_ctx, -1);
        if (llama_vocab_is_eog(vocab, token)) break;
        int n_piece = llama_token_to_piece(vocab, token, piece_buf, sizeof(piece_buf), 0, false);
        if (n_piece > 0) output.append(piece_buf, (size_t)n_piece);
        if (output.find("<|im_end|>") != std::string::npos) break;
        struct llama_batch next_batch = llama_batch_get_one(&token, 1);
        if (llama_decode(g_ctx, next_batch) != 0) break;
    }

    llama_sampler_free(smpl);
    size_t end_pos = output.find("<|im_end|>");
    if (end_pos != std::string::npos) output = output.substr(0, end_pos);
    return env->NewStringUTF(output.c_str());
}

extern "C" JNIEXPORT void JNICALL
Java_com_ming_foxmemory_LlamaNative_nativeUnloadEmbedding(JNIEnv *, jobject) {
    std::lock_guard<std::mutex> lock(g_embed_mutex);
    fox_unload_embed_locked();
}

extern "C" JNIEXPORT jfloatArray JNICALL
Java_com_ming_foxmemory_LlamaNative_nativeEmbedText(
    JNIEnv *env,
    jobject,
    jstring jModelPath,
    jstring jText
) {
    std::string model_path = jstring_to_utf8(env, jModelPath);
    std::string text = jstring_to_utf8(env, jText);
    if (model_path.empty() || text.empty()) {
        return nullptr;
    }

    std::lock_guard<std::mutex> lock(g_embed_mutex);
    if (!g_backend_initialized) {
        llama_backend_init();
        g_backend_initialized = true;
    }

    if (g_embed_model == nullptr || g_embed_ctx == nullptr || g_loaded_embed_model_path != model_path) {
        fox_unload_embed_locked();
        struct llama_model_params mparams = llama_model_default_params();
        mparams.n_gpu_layers = 0;
        struct llama_model *model = llama_model_load_from_file(model_path.c_str(), mparams);
        if (model == nullptr) {
            return nullptr;
        }
        struct llama_context_params cparams = llama_context_default_params();
        cparams.n_ctx = 512;
        cparams.n_batch = 512;
        cparams.n_ubatch = 512;
        cparams.n_threads = 4;
        cparams.n_threads_batch = 4;
        cparams.embeddings = true;
        cparams.pooling_type = LLAMA_POOLING_TYPE_MEAN;
        struct llama_context *ctx = llama_init_from_model(model, cparams);
        if (ctx == nullptr) {
            cparams.pooling_type = LLAMA_POOLING_TYPE_UNSPECIFIED;
            ctx = llama_init_from_model(model, cparams);
            if (ctx == nullptr) {
                llama_model_free(model);
                return nullptr;
            }
        }
        g_embed_model = model;
        g_embed_ctx = ctx;
        g_embed_n_ctx = 512;
        g_loaded_embed_model_path = model_path;
    }

    const struct llama_vocab *vocab = llama_model_get_vocab(g_embed_model);
    if (vocab == nullptr) return nullptr;

    std::vector<llama_token> tokens(std::max<size_t>(32, text.size() + 16));
    int n_tokens = llama_tokenize(vocab, text.c_str(), (int32_t)text.size(), tokens.data(), (int32_t)tokens.size(), true, true);
    if (n_tokens < 0) {
        tokens.resize((size_t)(-n_tokens) + 8);
        n_tokens = llama_tokenize(vocab, text.c_str(), (int32_t)text.size(), tokens.data(), (int32_t)tokens.size(), true, true);
    }
    if (n_tokens <= 0) return nullptr;
    if (n_tokens > g_embed_n_ctx - 2) n_tokens = g_embed_n_ctx - 2;
    tokens.resize((size_t)n_tokens);

    llama_memory_clear(llama_get_memory(g_embed_ctx), true);
    struct llama_batch batch = llama_batch_get_one(tokens.data(), n_tokens);
    int rc = llama_model_has_encoder(g_embed_model)
        ? llama_encode(g_embed_ctx, batch)
        : llama_decode(g_embed_ctx, batch);
    if (rc != 0) return nullptr;

    const int n_embd = llama_model_n_embd(g_embed_model);
    if (n_embd <= 0) return nullptr;

    const float *emb = nullptr;
    if (llama_pooling_type(g_embed_ctx) != LLAMA_POOLING_TYPE_NONE) {
        emb = llama_get_embeddings_seq(g_embed_ctx, 0);
    }
    if (emb == nullptr) emb = llama_get_embeddings_ith(g_embed_ctx, -1);
    if (emb == nullptr) emb = llama_get_embeddings(g_embed_ctx);
    if (emb == nullptr) return nullptr;

    double norm_sq = 0.0;
    for (int i = 0; i < n_embd; ++i) {
        norm_sq += (double)emb[i] * (double)emb[i];
    }
    float inv_norm = (norm_sq > 1e-12) ? (float)(1.0 / std::sqrt(norm_sq)) : 1.0f;

    std::vector<jfloat> norm_vec((size_t)n_embd);
    for (int i = 0; i < n_embd; ++i) {
        norm_vec[(size_t)i] = (jfloat)(emb[i] * inv_norm);
    }
    jfloatArray out = env->NewFloatArray(n_embd);
    if (out != nullptr) {
        env->SetFloatArrayRegion(out, 0, n_embd, norm_vec.data());
    }
    return out;
}
