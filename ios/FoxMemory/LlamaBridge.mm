#import "LlamaBridge.h"
#import "llama.h"

#include <mutex>
#include <string>
#include <vector>
#include <algorithm>
#include <cmath>

static std::mutex g_llama_mutex;
static bool g_backend_initialized = false;
static std::string g_loaded_model_path;
static struct llama_model *g_model = nullptr;
static struct llama_context *g_ctx = nullptr;
static int g_n_ctx = 4096;

static std::mutex g_embed_mutex;
static std::string g_loaded_embed_model_path;
static struct llama_model *g_embed_model = nullptr;
static struct llama_context *g_embed_ctx = nullptr;
static int g_embed_n_ctx = 512;

static void fox_unload_embed_locked(void) {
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

static bool fox_ensure_embed_model_loaded_locked(const std::string &model_path, NSString **outError) {
    if (!g_backend_initialized) {
        llama_backend_init();
        g_backend_initialized = true;
    }
    if (g_embed_model != nullptr && g_embed_ctx != nullptr && g_loaded_embed_model_path == model_path) {
        return true;
    }
    fox_unload_embed_locked();

    struct llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = 99;

    struct llama_model *model = llama_model_load_from_file(model_path.c_str(), mparams);
    if (model == nullptr) {
        if (outError) {
            *outError = @"无法加载本地 Embedding .gguf 模型文件。";
        }
        return false;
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
            if (outError) {
                *outError = @"初始化 Embedding 推理上下文失败。";
            }
            return false;
        }
    }

    g_embed_model = model;
    g_embed_ctx = ctx;
    g_embed_n_ctx = 512;
    g_loaded_embed_model_path = model_path;
    return true;
}

static void fox_unload_locked(void) {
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

static bool fox_ensure_model_loaded_locked(const std::string &model_path, NSString **outError) {
    if (!g_backend_initialized) {
        llama_backend_init();
        g_backend_initialized = true;
    }
    if (g_model != nullptr && g_ctx != nullptr && g_loaded_model_path == model_path) {
        return true;
    }

    fox_unload_locked();

    struct llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = 99; // Offload layers to Metal on iOS

    struct llama_model *model = llama_model_load_from_file(model_path.c_str(), mparams);
    if (model == nullptr) {
        if (outError) {
            *outError = @"无法加载本地 .gguf 模型文件，请确认文件完整且为支持的 GGUF 格式。";
        }
        return false;
    }

    struct llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = 4096;
    cparams.n_batch = 512;
    cparams.n_threads = 4;
    cparams.n_threads_batch = 4;

    struct llama_context *ctx = llama_init_from_model(model, cparams);
    if (ctx == nullptr) {
        cparams.n_ctx = 2048;
        ctx = llama_init_from_model(model, cparams);
        if (ctx == nullptr) {
            llama_model_free(model);
            if (outError) {
                *outError = @"初始化推理上下文失败（可能内存不足）。";
            }
            return false;
        }
        g_n_ctx = 2048;
    } else {
        g_n_ctx = 4096;
    }

    g_model = model;
    g_ctx = ctx;
    g_loaded_model_path = model_path;
    return true;
}

static size_t fox_valid_utf8_prefix_len(const std::string &s) {
    size_t len = s.size();
    if (len == 0) return 0;
    size_t i = len;
    while (i > 0 && (static_cast<unsigned char>(s[i - 1]) & 0xC0) == 0x80) {
        --i;
    }
    if (i == 0) return len;
    unsigned char lead = static_cast<unsigned char>(s[i - 1]);
    size_t expected = 1;
    if ((lead & 0xE0) == 0xC0) expected = 2;
    else if ((lead & 0xF0) == 0xE0) expected = 3;
    else if ((lead & 0xF8) == 0xF0) expected = 4;
    if (len - (i - 1) < expected) {
        return i - 1;
    }
    return len;
}

static NSString *fox_utf8_partial_string(const std::string &raw) {
    std::string view = raw;
    size_t end_pos = view.find("<|im_end|>");
    if (end_pos != std::string::npos) {
        view = view.substr(0, end_pos);
    }
    size_t safe_len = fox_valid_utf8_prefix_len(view);
    if (safe_len == 0) return @"";
    NSString *str = [[NSString alloc] initWithBytes:view.data()
                                             length:safe_len
                                           encoding:NSUTF8StringEncoding];
    return str ?: @"";
}

static NSError *fox_make_error(NSString *message, NSInteger code) {
    return [NSError errorWithDomain:@"com.ming.foxmemory.llama"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"未知推理错误"}];
}

@implementation LlamaBridge

+ (BOOL)isAvailable {
    return YES;
}

+ (void)unloadModel {
    std::lock_guard<std::mutex> lock(g_llama_mutex);
    fox_unload_locked();
}

+ (nullable NSString *)generateWithModelPath:(NSString *)modelPath
                                systemPrompt:(NSString *)systemPrompt
                                  userPrompt:(NSString *)userPrompt
                                   maxTokens:(NSInteger)maxTokens
                                       error:(NSError * _Nullable * _Nullable)error {
    return [self generateWithModelPath:modelPath
                          systemPrompt:systemPrompt
                            userPrompt:userPrompt
                             maxTokens:maxTokens
                              onUpdate:nil
                                 error:error];
}

+ (nullable NSString *)generateWithModelPath:(NSString *)modelPath
                                systemPrompt:(NSString *)systemPrompt
                                  userPrompt:(NSString *)userPrompt
                                   maxTokens:(NSInteger)maxTokens
                                    onUpdate:(void (^ _Nullable)(NSString *partialText))onUpdate
                                       error:(NSError * _Nullable * _Nullable)error {
    if (modelPath.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:modelPath]) {
        if (error) *error = fox_make_error(@"本地模型文件不存在。", -1);
        return nil;
    }

    std::lock_guard<std::mutex> lock(g_llama_mutex);
    NSString *loadErr = nil;
    if (!fox_ensure_model_loaded_locked([modelPath UTF8String], &loadErr)) {
        if (error) *error = fox_make_error(loadErr, -2);
        return nil;
    }

    llama_memory_clear(llama_get_memory(g_ctx), true);

    const struct llama_vocab *vocab = llama_model_get_vocab(g_model);
    if (vocab == nullptr) {
        if (error) *error = fox_make_error(@"模型词表读取失败。", -3);
        return nil;
    }

    std::string prompt = "<|im_start|>system\n";
    prompt += systemPrompt.length > 0 ? [systemPrompt UTF8String] : "你是一个严谨、客观的本地记忆助手。请使用简体中文回答。";
    prompt += "<|im_end|>\n<|im_start|>user\n";
    prompt += userPrompt.length > 0 ? [userPrompt UTF8String] : "";
    prompt += "<|im_end|>\n<|im_start|>assistant\n";

    const int n_prompt_max = (int)prompt.size() + 16;
    std::vector<llama_token> tokens(std::max(64, n_prompt_max));
    int n_tokens = llama_tokenize(
        vocab,
        prompt.c_str(),
        (int32_t)prompt.size(),
        tokens.data(),
        (int32_t)tokens.size(),
        true,
        true
    );
    if (n_tokens < 0) {
        tokens.resize((size_t)(-n_tokens) + 8);
        n_tokens = llama_tokenize(
            vocab,
            prompt.c_str(),
            (int32_t)prompt.size(),
            tokens.data(),
            (int32_t)tokens.size(),
            true,
            true
        );
    }
    if (n_tokens <= 0) {
        if (error) *error = fox_make_error(@"提示词分词失败。", -4);
        return nil;
    }
    tokens.resize((size_t)n_tokens);

    const int max_prompt_tokens = std::max(128, g_n_ctx - 520);
    if (n_tokens > max_prompt_tokens) {
        tokens.erase(tokens.begin(), tokens.end() - max_prompt_tokens);
        n_tokens = (int)tokens.size();
    }
    const int remaining_ctx = std::max(32, g_n_ctx - n_tokens - 8);
    const int n_predict = (maxTokens <= 0)
        ? std::min(512, remaining_ctx)
        : (int)std::min<NSInteger>(std::max<NSInteger>(maxTokens, 16), remaining_ctx);

    const int batch_size = 512;
    for (int pos = 0; pos < n_tokens; pos += batch_size) {
        const int chunk = std::min(batch_size, n_tokens - pos);
        struct llama_batch prompt_batch = llama_batch_get_one(tokens.data() + pos, chunk);
        int rc = llama_decode(g_ctx, prompt_batch);
        if (rc != 0) {
            if (error) *error = fox_make_error([NSString stringWithFormat:@"提示词解码失败（code=%d, pos=%d/%d）。", rc, pos, n_tokens], -5);
            return nil;
        }
    }

    struct llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    struct llama_sampler *smpl = llama_sampler_chain_init(sparams);
    llama_sampler_chain_add(smpl, llama_sampler_init_top_p(0.9f, 1));
    llama_sampler_chain_add(smpl, llama_sampler_init_temp(0.45f));
    llama_sampler_chain_add(smpl, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));

    std::string output;
    char piece_buf[256];
    int tokens_since_update = 0;
    for (int i = 0; i < n_predict; ++i) {
        llama_token token = llama_sampler_sample(smpl, g_ctx, -1);
        if (llama_vocab_is_eog(vocab, token)) {
            break;
        }
        int n_piece = llama_token_to_piece(vocab, token, piece_buf, sizeof(piece_buf), 0, false);
        bool hit_boundary = false;
        if (n_piece > 0) {
            output.append(piece_buf, (size_t)n_piece);
            for (int k = 0; k < n_piece; ++k) {
                if (piece_buf[k] == '\n') { hit_boundary = true; break; }
            }
        }
        if (output.find("<|im_end|>") != std::string::npos) {
            break;
        }
        ++tokens_since_update;
        if (onUpdate && (tokens_since_update >= 3 || hit_boundary)) {
            NSString *partial = [fox_utf8_partial_string(output) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (partial.length > 0) {
                onUpdate(partial);
            }
            tokens_since_update = 0;
        }
        struct llama_batch next_batch = llama_batch_get_one(&token, 1);
        if (llama_decode(g_ctx, next_batch) != 0) {
            break;
        }
    }

    llama_sampler_free(smpl);

    size_t end_pos = output.find("<|im_end|>");
    if (end_pos != std::string::npos) {
        output = output.substr(0, end_pos);
    }

    NSString *result = fox_utf8_partial_string(output);
    NSString *trimmedResult = [result stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (onUpdate && trimmedResult.length > 0) {
        onUpdate(trimmedResult);
    }
    return trimmedResult;
}

+ (void)unloadEmbeddingModel {
    std::lock_guard<std::mutex> lock(g_embed_mutex);
    fox_unload_embed_locked();
}

+ (nullable NSArray<NSNumber *> *)embedTextWithModelPath:(NSString *)modelPath
                                                    text:(NSString *)text
                                                   error:(NSError * _Nullable * _Nullable)error {
    if (modelPath.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:modelPath]) {
        if (error) *error = fox_make_error(@"本地 Embedding 模型文件不存在。", -1);
        return nil;
    }
    if (text.length == 0) {
        return nil;
    }

    std::lock_guard<std::mutex> lock(g_embed_mutex);
    NSString *loadErr = nil;
    if (!fox_ensure_embed_model_loaded_locked([modelPath UTF8String], &loadErr)) {
        if (error) *error = fox_make_error(loadErr, -2);
        return nil;
    }

    const struct llama_vocab *vocab = llama_model_get_vocab(g_embed_model);
    if (vocab == nullptr) {
        if (error) *error = fox_make_error(@"Embedding 词表读取失败。", -3);
        return nil;
    }

    const char *utf8 = [text UTF8String];
    if (utf8 == nullptr) return nil;
    const int32_t text_len = (int32_t)strlen(utf8);
    if (text_len == 0) return nil;

    std::vector<llama_token> tokens(std::max(32, text_len + 16));
    int n_tokens = llama_tokenize(vocab, utf8, text_len, tokens.data(), (int32_t)tokens.size(), true, true);
    if (n_tokens < 0) {
        tokens.resize((size_t)(-n_tokens) + 8);
        n_tokens = llama_tokenize(vocab, utf8, text_len, tokens.data(), (int32_t)tokens.size(), true, true);
    }
    if (n_tokens <= 0) {
        if (error) *error = fox_make_error(@"Embedding 分词失败。", -4);
        return nil;
    }
    if (n_tokens > g_embed_n_ctx - 2) {
        n_tokens = g_embed_n_ctx - 2;
    }
    tokens.resize((size_t)n_tokens);

    llama_memory_clear(llama_get_memory(g_embed_ctx), true);
    struct llama_batch batch = llama_batch_get_one(tokens.data(), n_tokens);
    int rc = llama_model_has_encoder(g_embed_model)
        ? llama_encode(g_embed_ctx, batch)
        : llama_decode(g_embed_ctx, batch);
    if (rc != 0) {
        if (error) *error = fox_make_error([NSString stringWithFormat:@"Embedding 计算失败（code=%d）。", rc], -5);
        return nil;
    }

    const int n_embd = llama_model_n_embd(g_embed_model);
    if (n_embd <= 0) {
        if (error) *error = fox_make_error(@"Embedding 维度异常。", -6);
        return nil;
    }

    const float *emb = nullptr;
    if (llama_pooling_type(g_embed_ctx) != LLAMA_POOLING_TYPE_NONE) {
        emb = llama_get_embeddings_seq(g_embed_ctx, 0);
    }
    if (emb == nullptr) {
        emb = llama_get_embeddings_ith(g_embed_ctx, -1);
    }
    if (emb == nullptr) {
        emb = llama_get_embeddings(g_embed_ctx);
    }
    if (emb == nullptr) {
        if (error) *error = fox_make_error(@"无法读取 Embedding 输出向量。", -7);
        return nil;
    }

    double norm_sq = 0.0;
    for (int i = 0; i < n_embd; ++i) {
        norm_sq += (double)emb[i] * (double)emb[i];
    }
    float inv_norm = (norm_sq > 1e-12) ? (float)(1.0 / std::sqrt(norm_sq)) : 1.0f;

    NSMutableArray<NSNumber *> *result = [NSMutableArray arrayWithCapacity:(NSUInteger)n_embd];
    for (int i = 0; i < n_embd; ++i) {
        [result addObject:@(emb[i] * inv_norm)];
    }
    return result;
}

@end
