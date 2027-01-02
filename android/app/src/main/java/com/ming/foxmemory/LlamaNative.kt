package com.ming.foxmemory

object LlamaNative {
    private val loaded: Boolean = runCatching {
        System.loadLibrary("ggml-base")
        System.loadLibrary("ggml-cpu")
        System.loadLibrary("ggml")
        System.loadLibrary("llama")
        System.loadLibrary("foxmemory_llama_jni")
        true
    }.getOrDefault(false)

    val isAvailable: Boolean
        get() = loaded && runCatching { nativeIsAvailable() }.getOrDefault(false)

    fun generate(
        modelPath: String,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int = 256
    ): String? {
        if (!isAvailable) return null
        val res = runCatching {
            nativeGenerate(modelPath, systemPrompt, userPrompt, maxTokens)
        }.getOrNull() ?: return null
        if (res.startsWith("ERROR:")) return null
        return res.trim().ifBlank { null }
    }

    fun embedText(modelPath: String, text: String): FloatArray? {
        if (!isAvailable || text.isBlank()) return null
        return runCatching { nativeEmbedText(modelPath, text) }.getOrNull()
    }

    fun unloadEmbedding() {
        if (loaded) {
            runCatching { nativeUnloadEmbedding() }
        }
    }

    fun unload() {
        if (loaded) {
            runCatching { nativeUnload() }
        }
    }

    private external fun nativeIsAvailable(): Boolean
    private external fun nativeGenerate(
        modelPath: String,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int
    ): String
    private external fun nativeEmbedText(modelPath: String, text: String): FloatArray?
    private external fun nativeUnloadEmbedding()
    private external fun nativeUnload()
}
