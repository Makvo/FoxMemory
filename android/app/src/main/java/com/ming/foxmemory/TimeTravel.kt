package com.ming.foxmemory

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.*

data class TimeTravelContactStat(
    val talker: String,
    val displayName: String,
    val messageCount: Int,
    val mediaCount: Int
)

data class TimeTravelDaySummary(
    val dateKey: String,
    val totalMessages: Int,
    val sentByMe: Int,
    val received: Int,
    val activeSessionCount: Int,
    val peakHour: Int?,
    val imageCount: Int,
    val videoCount: Int,
    val voiceCount: Int,
    val voiceTotalDurationSec: Int = 0,
    val voiceSampleLines: List<String> = emptyList(),
    val emojiCount: Int,
    val linkQuoteCount: Int,
    val fileCount: Int,
    val redPacketTransferCount: Int,
    val locationCount: Int = 0,
    val callCount: Int = 0,
    val miniProgramCount: Int = 0,
    val mergedForwardCount: Int = 0,
    val channelsVideoCount: Int = 0,
    val contactCardCount: Int = 0,
    val patPatRecallCount: Int = 0,
    val specialMessageHighlights: List<String> = emptyList(),
    val topContacts: List<TimeTravelContactStat>,
    val sampleLines: List<String>
) {
    val totalMediaCount: Int
        get() = imageCount + videoCount + voiceCount + emojiCount + linkQuoteCount + fileCount

    val totalSpecialCount: Int
        get() = redPacketTransferCount + locationCount + callCount + miniProgramCount +
            mergedForwardCount + channelsVideoCount + contactCardCount + patPatRecallCount

    fun formattedVoiceDuration(): String {
        if (voiceTotalDurationSec <= 0) return ""
        val mins = voiceTotalDurationSec / 60
        val secs = voiceTotalDurationSec % 60
        return if (mins > 0) {
            if (secs > 0) "${mins}分${secs}秒" else "${mins}分钟"
        } else {
            "${secs}秒"
        }
    }

    private fun mediaParts(): List<String> = buildList {
        if (imageCount > 0) add("$imageCount 张图片")
        if (videoCount > 0) add("$videoCount 段视频")
        if (voiceCount > 0) {
            val dur = formattedVoiceDuration()
            add(if (dur.isEmpty()) "$voiceCount 条语音" else "$voiceCount 条语音（共 $dur）")
        }
        if (emojiCount > 0) add("$emojiCount 个表情")
        if (linkQuoteCount > 0) add("$linkQuoteCount 次引用/链接")
        if (fileCount > 0) add("$fileCount 份文件")
    }

    private fun specialParts(): List<String> = buildList {
        if (redPacketTransferCount > 0) add("$redPacketTransferCount 次红包/转账")
        if (locationCount > 0) add("$locationCount 处位置分享")
        if (callCount > 0) add("$callCount 次音视频通话")
        if (miniProgramCount > 0) add("$miniProgramCount 个小程序")
        if (mergedForwardCount > 0) add("$mergedForwardCount 条合并转发")
        if (channelsVideoCount > 0) add("$channelsVideoCount 条视频号")
        if (contactCardCount > 0) add("$contactCardCount 张名片")
        if (patPatRecallCount > 0) add("$patPatRecallCount 条拍一拍/系统提醒")
    }

    fun buildPositiveSummary(tone: String): String {
        if (totalMessages <= 0) {
            return "这一天十分安静，也许我在认真享受现实世界的美好时光。"
        }
        val topName = topContacts.firstOrNull()?.displayName ?: "重要的人"
        val topCount = topContacts.firstOrNull()?.messageCount ?: 0
        val mParts = mediaParts()
        val mediaSentence = if (mParts.isEmpty()) {
            "这一天主要用纯粹的文字记录下彼此的心情。"
        } else {
            "这一天还分享了${mParts.joinToString("、")}，让对话格外鲜活。"
        }
        val sParts = specialParts()
        val specialSentence = if (sParts.isEmpty()) "" else "同时还留下了${sParts.joinToString("、")}等特别足迹。"
        val peakSentence = when (peakHour) {
            in 5..10 -> "最热闹的时刻落在清晨 $peakHour 点前后，充满崭新的活力。"
            in 11..13 -> "午间 $peakHour 点左右互动最频繁，像是忙碌中温暖的小憩。"
            in 14..17 -> "下午 $peakHour 点前后聊得最投机，节奏舒缓又充实。"
            in 18..21 -> "傍晚 $peakHour 点左右最为热闹，烟火气与陪伴感刚刚好。"
            null -> ""
            else -> "深夜 $peakHour 点依然有人与我相伴聊天，温柔而踏实。"
        }
        return when (tone) {
            "lively" -> "这天一共产生 $totalMessages 条消息，活跃会话 $activeSessionCount 个，「$topName」是当天聊得最多的人。$mediaSentence$specialSentence$peakSentence"
            "poetic" -> "$dateKey 共保存 $totalMessages 条对话，串联 $activeSessionCount 处会话，「$topName」出现最频繁。$mediaSentence$specialSentence$peakSentence"
            "spicy" -> "$dateKey 一共刷了 $totalMessages 条消息、$activeSessionCount 个会话，跟「$topName」聊得最多（$topCount 次）。$mediaSentence$specialSentence$peakSentence"
            else -> "这一天共留下 $totalMessages 条对话，跨过 $activeSessionCount 段会话。与「$topName」互动最多（$topCount 次）。$mediaSentence$specialSentence$peakSentence"
        }
    }

    fun buildModelPrompt(tone: String): String = buildString {
        val styleInstruction = when (tone) {
            "lively" -> "语言轻松明快、自然利落，抓住重点和有意思的地方带过，不要夸张喊口号。"
            "poetic" -> "语言有文学感和节奏感，凝练克制，扎根于真实发生的主题与氛围，不要写空洞抒情套话。"
            "spicy" -> "用犀利、直白、带点幽默吐槽的口吻点评当天的聊天主题与状态，有梗但必须基于真实事实，不要编造或人身攻击。"
            else -> "语言温和自然、克制真诚，像翻看自己写下的简短随笔，不要空喊鸡汤或堆砌形容词。"
        }
        appendLine("请深入理解以下 $dateKey 的聊天记录，为我写一段高度凝练、自然流畅的总结回顾。")
        appendLine("核心要求：1. 主要是总结与归纳，提炼当天真正聊到的主题、发生的事情、达成的决定或互动脉络，绝不要像流水账一样按顺序逐条复述聊天记录或照搬原话。2. 篇幅随内容而定，如果当天事情不多或大多是日常琐事，只需简短几句话概括即可，不要硬凑字数。3. 只在对话中确实有明显可察觉的情绪表达时，才结合语境简要分析情绪或心态；平淡日常不要硬写情绪分析。4. 统计数据仅作背景参考，不要机械报账。")
        appendLine("文风要求：$styleInstruction")
        appendLine("称谓与视角要求：全文统一使用第一人称“我”指代本人，不要使用“你”“您”或“用户”。")
        appendLine("禁止事项：不要自我介绍，不要出现“根据提供的信息”等套话，不要逐句抄录原话，不要编造未出现的事实。")
        appendLine("背景参考：总消息 $totalMessages 条（我发 $sentByMe / 收到 $received），活跃会话 $activeSessionCount 个，最常联系「${topContacts.firstOrNull()?.displayName ?: "无"}」（${topContacts.firstOrNull()?.messageCount ?: 0} 条）。")
        peakHour?.let { appendLine("互动高峰：$it 点前后。") }
        val mParts = mediaParts()
        if (mParts.isNotEmpty()) appendLine("媒体与语音：${mParts.joinToString("、")}。")
        val sParts = specialParts()
        if (sParts.isNotEmpty()) appendLine("特殊消息：${sParts.joinToString("、")}。")
        if (voiceSampleLines.isNotEmpty()) {
            appendLine("语音转写摘录：")
            voiceSampleLines.take(16).forEach { appendLine("- $it") }
        }
        if (specialMessageHighlights.isNotEmpty()) {
            appendLine("特殊消息摘要：")
            specialMessageHighlights.take(20).forEach { appendLine("- $it") }
        }
        if (sampleLines.isNotEmpty()) {
            appendLine("文本对话摘录：")
            sampleLines.take(32).forEach { appendLine("- $it") }
        }
    }
}

data class TimeTravelModelRec(
    val id: String,
    val name: String,
    val repoId: String,
    val badge: String,
    val params: String,
    val sizeLabel: String,
    val ram: String,
    val modalities: String,
    val license: String,
    val isCommercialFriendly: Boolean,
    val features: String,
    val advice: String,
    val downloadUrl: String,
    val repoUrl: String
) {
    val apiUrl: String get() = "https://huggingface.co/api/models/$repoId"
}

object TimeTravelModels {
    const val MOBILE_WARNING_BYTES: Long = 3L * 1024 * 1024 * 1024
    private const val UPDATE_CHECK_INTERVAL_MS: Long = 6L * 3600L * 1000L

    val curated = listOf(
        TimeTravelModelRec(
            id = "qwen3.5-0.8b",
            name = "Qwen3.5-0.8B (Q4_K_M)",
            repoId = "unsloth/Qwen3.5-0.8B-GGUF",
            badge = "手机超轻首选",
            params = "0.8B",
            sizeLabel = "533 MB",
            ram = "4 GB+ 内存",
            modalities = "文字 / 图片 / 特殊消息总结",
            license = "Apache 2.0",
            isCommercialFriendly = true,
            features = "体积仅 533 MB，中文日常对话归纳快，支持语音转写与引用/卡片/位置等结构化提示。",
            advice = "推荐绝大多数手机作为首选；如需离线识别无转写语音，可搭配 Whisper.cpp Base。",
            downloadUrl = "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf",
            repoUrl = "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF"
        ),
        TimeTravelModelRec(
            id = "qwen3.5-2b",
            name = "Qwen3.5-2B (Q4_K_M)",
            repoId = "unsloth/Qwen3.5-2B-GGUF",
            badge = "均衡推荐",
            params = "2B",
            sizeLabel = "1.28 GB",
            ram = "6 GB+ 内存",
            modalities = "文字 / 图片 / 特殊消息总结",
            license = "Apache 2.0",
            isCommercialFriendly = true,
            features = "总结口吻自然、逻辑更稳，对长聊天摘录、合并转发及多类型消息的提炼更细腻。",
            advice = "6 GB 以上内存手机的主力推荐，兼顾体积、速度与文采。",
            downloadUrl = "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main/Qwen3.5-2B-Q4_K_M.gguf",
            repoUrl = "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF"
        ),
        TimeTravelModelRec(
            id = "gemma4-e2b",
            name = "Gemma 4 E2B (Q4_K_M)",
            repoId = "unsloth/gemma-4-E2B-it-GGUF",
            badge = "原生多模态 · 含音频",
            params = "E2B",
            sizeLabel = "3.11 GB",
            ram = "8 GB+ 内存",
            modalities = "文字 / 图片 / 音频原生输入",
            license = "Apache 2.0",
            isCommercialFriendly = true,
            features = "Google 原生多模态系列，同时支持文字、图像与音频理解，适合直接分析语音消息。",
            advice = "体积略超 3 GB 移动端警戒线，建议仅在 8 GB+ 内存设备或 Wi-Fi 下按需下载。",
            downloadUrl = "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf",
            repoUrl = "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF"
        ),
        TimeTravelModelRec(
            id = "whisper-base-q5",
            name = "Whisper.cpp Base (q5_1)",
            repoId = "ggerganov/whisper.cpp",
            badge = "语音转写搭档",
            params = "Base (q5_1)",
            sizeLabel = "59.7 MB",
            ram = "任意设备",
            modalities = "离线语音转文字 (ASR)",
            license = "MIT",
            isCommercialFriendly = true,
            features = "超轻量化本地语音识别权重（59.7 MB），可将无转写的语音消息转为文字再交由小模型总结。",
            advice = "建议与 Qwen3.5-0.8B / 2B 搭配下载，补齐纯语音消息分析能力。",
            downloadUrl = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin",
            repoUrl = "https://huggingface.co/ggerganov/whisper.cpp/tree/main"
        )
    )

    private fun hfResolveUrl(repoId: String, fileName: String): String =
        Uri.Builder()
            .scheme("https")
            .authority("huggingface.co")
            .appendEncodedPath(repoId)
            .appendPath("resolve")
            .appendPath("main")
            .appendPath(fileName)
            .build()
            .toString()

    val curatedAsr: List<TimeTravelModelRec> = listOf(
        TimeTravelModelRec(
            id = "sensevoice-small-onnx",
            name = "SenseVoiceSmall (INT8 ONNX)",
            repoId = "DennisHuang648/SenseVoiceSmall-onnx",
            badge = "中文极速首选",
            params = "Small (INT8)",
            sizeLabel = "~230 MB",
            ram = "2 GB+ 内存",
            modalities = "中/粤/英/日/韩 ASR + 标点/情绪",
            license = "FunASR Model License v1.1（允许商用，需署名）",
            isCommercialFriendly = true,
            features = "阿里通义非自回归 CTC 语音模型，CPU 推理极快，支持标点恢复、ITN 与情绪标签。",
            advice = "普通话/中英混杂聊天语音首选，体积小且速度远快于 Whisper。",
            downloadUrl = hfResolveUrl("DennisHuang648/SenseVoiceSmall-onnx", "model_quant.onnx"),
            repoUrl = "https://huggingface.co/DennisHuang648/SenseVoiceSmall-onnx"
        ),
        TimeTravelModelRec(
            id = "whisper-small-q5",
            name = "Whisper.cpp Small (q5_1)",
            repoId = "ggerganov/whisper.cpp",
            badge = "轻量均衡",
            params = "Small (q5_1)",
            sizeLabel = "190 MB",
            ram = "2 GB+ 内存",
            modalities = "多语种离线语音转文字 (ASR)",
            license = "MIT",
            isCommercialFriendly = true,
            features = "生态最成熟，中文准确率明显优于 Base，190 MB 适合随手机常驻。",
            advice = "手机端性价比最高的 Whisper 档位。",
            downloadUrl = hfResolveUrl("ggerganov/whisper.cpp", "ggml-small-q5_1.bin"),
            repoUrl = "https://huggingface.co/ggerganov/whisper.cpp/tree/main"
        ),
        TimeTravelModelRec(
            id = "whisper-base-q5",
            name = "Whisper.cpp Base (q5_1)",
            repoId = "ggerganov/whisper.cpp",
            badge = "超轻备用",
            params = "Base (q5_1)",
            sizeLabel = "59.7 MB",
            ram = "任意设备",
            modalities = "离线语音转文字 (ASR)",
            license = "MIT",
            isCommercialFriendly = true,
            features = "仅 59.7 MB，低端机也能极快完成语音转写。",
            advice = "存储空间紧张时可选用。",
            downloadUrl = hfResolveUrl("ggerganov/whisper.cpp", "ggml-base-q5_1.bin"),
            repoUrl = "https://huggingface.co/ggerganov/whisper.cpp/tree/main"
        ),
        TimeTravelModelRec(
            id = "whisper-turbo-q5",
            name = "Whisper.cpp Large-v3-Turbo (q5_0)",
            repoId = "ggerganov/whisper.cpp",
            badge = "高准确率推荐",
            params = "Turbo (q5_0)",
            sizeLabel = "574 MB",
            ram = "4 GB+ 内存",
            modalities = "99 语种高精度离线 ASR",
            license = "MIT",
            isCommercialFriendly = true,
            features = "接近 Large-v3 的准确率且解码速度快得多，复杂口音和长语音更稳。",
            advice = "高配手机推荐。",
            downloadUrl = hfResolveUrl("ggerganov/whisper.cpp", "ggml-large-v3-turbo-q5_0.bin"),
            repoUrl = "https://huggingface.co/ggerganov/whisper.cpp/tree/main"
        ),
        TimeTravelModelRec(
            id = "qwen3-asr-0.6b",
            name = "Qwen3-ASR 0.6B",
            repoId = "Qwen/Qwen3-ASR-0.6B",
            badge = "方言/粤语最强",
            params = "0.6B",
            sizeLabel = "~0.8–1.88 GB",
            ram = "4–6 GB 内存",
            modalities = "30 语言 + 22 种中文方言 ASR",
            license = "Apache 2.0",
            isCommercialFriendly = true,
            features = "2026 年 1 月发布，专门针对中文与方言优化，粤语、川渝等口音表现突出。",
            advice = "有方言/粤语语音转写需求时可从官方仓库选用对应量化版。",
            downloadUrl = "https://huggingface.co/Qwen/Qwen3-ASR-0.6B",
            repoUrl = "https://huggingface.co/Qwen/Qwen3-ASR-0.6B"
        )
    )

    private const val KEY_ASR_ID = "selected_asr_id"

    fun selectedAsrModel(ctx: Context): TimeTravelModelRec? {
        val id = ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .getString(KEY_ASR_ID, "sensevoice-small-onnx")
        return curatedAsr.firstOrNull { it.id == id }
    }

    fun setSelectedAsrModelId(ctx: Context, id: String) {
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .edit().putString(KEY_ASR_ID, id).apply()
    }

    private const val PREF_NAME = "foxmemory_timetravel"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_TONE = "tone"
    private const val KEY_URL = "custom_url"
    private const val KEY_FILE = "downloaded_file"
    private const val KEY_SIZE = "downloaded_size"
    private const val KEY_LAST_CHECK = "last_update_check"
    private const val KEY_KNOWN_VERSIONS = "known_model_versions"
    private const val KEY_LATEST_VERSIONS = "latest_model_versions"
    private const val KEY_UPDATED_IDS = "updated_model_ids"

    // Reactive Compose state for non-popup update badges across Settings / MainActivity
    val updatedModelIdsState = mutableStateOf<Set<String>>(emptySet())
    val latestVersionsState = mutableStateOf<Map<String, String>>(emptyMap())
    val isCheckingUpdatesState = mutableStateOf(false)
    val updateCheckMessageState = mutableStateOf<String?>(null)
    val lastCheckTimeState = mutableStateOf(0L)

    fun hydrateUpdateState(ctx: Context) {
        val prefs = ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        updatedModelIdsState.value = prefs.getStringSet(KEY_UPDATED_IDS, emptySet())?.toSet() ?: emptySet()
        latestVersionsState.value = loadMap(prefs.getString(KEY_LATEST_VERSIONS, null))
        lastCheckTimeState.value = prefs.getLong(KEY_LAST_CHECK, 0L)
    }

    private fun loadMap(raw: String?): Map<String, String> {
        if (raw.isNullOrBlank()) return emptyMap()
        return runCatching {
            val obj = JSONObject(raw)
            buildMap {
                obj.keys().forEach { k -> put(k, obj.optString(k, "")) }
            }
        }.getOrDefault(emptyMap())
    }

    private fun saveMap(map: Map<String, String>): String =
        JSONObject().apply { map.forEach { (k, v) -> put(k, v) } }.toString()

    suspend fun checkForUpdatesIfNeeded(ctx: Context, force: Boolean = false) {
        hydrateUpdateState(ctx)
        if (isCheckingUpdatesState.value) return
        val now = System.currentTimeMillis()
        if (!force && lastCheckTimeState.value > 0L && now - lastCheckTimeState.value < UPDATE_CHECK_INTERVAL_MS) {
            return
        }
        isCheckingUpdatesState.value = true
        if (force) updateCheckMessageState.value = "正在检测模型更新…"

        val prefs = ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        val known = loadMap(prefs.getString(KEY_KNOWN_VERSIONS, null)).toMutableMap()
        val latest = loadMap(prefs.getString(KEY_LATEST_VERSIONS, null)).toMutableMap()
        val updated = (prefs.getStringSet(KEY_UPDATED_IDS, emptySet()) ?: emptySet()).toMutableSet()
        val baselineEmpty = known.isEmpty()

        val fetched = withContext(Dispatchers.IO) {
            val results = mutableMapOf<String, String>()
            for (m in curated) {
                runCatching {
                    val conn = (URL(m.apiUrl).openConnection() as HttpURLConnection).apply {
                        requestMethod = "GET"
                        connectTimeout = 8000
                        readTimeout = 8000
                        setRequestProperty("Accept", "application/json")
                    }
                    if (conn.responseCode in 200..299) {
                        val body = conn.inputStream.bufferedReader().use { it.readText() }
                        val json = JSONObject(body)
                        val token = json.optString("lastModified").ifBlank { json.optString("sha") }
                        if (token.isNotBlank()) results[m.id] = token
                    }
                    conn.disconnect()
                }
            }
            results
        }

        isCheckingUpdatesState.value = false
        lastCheckTimeState.value = now
        prefs.edit().putLong(KEY_LAST_CHECK, now).apply()

        if (fetched.isEmpty()) {
            if (force) updateCheckMessageState.value = "暂无法连接模型元数据接口，稍后再试。"
            return
        }

        for ((id, token) in fetched) {
            latest[id] = token
            if (baselineEmpty) {
                known[id] = token
            } else {
                val prev = known[id]
                if (prev == null) {
                    known[id] = token
                } else if (prev != token) {
                    updated.add(id)
                }
            }
        }

        prefs.edit()
            .putString(KEY_KNOWN_VERSIONS, saveMap(known))
            .putString(KEY_LATEST_VERSIONS, saveMap(latest))
            .putStringSet(KEY_UPDATED_IDS, updated)
            .apply()

        latestVersionsState.value = latest
        updatedModelIdsState.value = updated
        updateCheckMessageState.value = if (updated.isEmpty()) {
            "已检测 ${fetched.size} 个预置模型，当前均为最新版本。"
        } else {
            "检测到 ${updated.size} 个模型有新版本发布，可在下方按需更新。"
        }
    }

    fun markModelSeen(ctx: Context, id: String) {
        val prefs = ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        val known = loadMap(prefs.getString(KEY_KNOWN_VERSIONS, null)).toMutableMap()
        val latest = loadMap(prefs.getString(KEY_LATEST_VERSIONS, null))
        latest[id]?.let { known[id] = it }
        val updated = (prefs.getStringSet(KEY_UPDATED_IDS, emptySet()) ?: emptySet()).toMutableSet()
        updated.remove(id)
        prefs.edit()
            .putString(KEY_KNOWN_VERSIONS, saveMap(known))
            .putStringSet(KEY_UPDATED_IDS, updated)
            .apply()
        updatedModelIdsState.value = updated
        if (updated.isEmpty()) {
            updateCheckMessageState.value = "所有模型更新提示已清除。"
        }
    }

    fun markAllUpdatesSeen(ctx: Context) {
        val prefs = ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        val known = loadMap(prefs.getString(KEY_KNOWN_VERSIONS, null)).toMutableMap()
        val latest = loadMap(prefs.getString(KEY_LATEST_VERSIONS, null))
        known.putAll(latest)
        prefs.edit()
            .putString(KEY_KNOWN_VERSIONS, saveMap(known))
            .putStringSet(KEY_UPDATED_IDS, emptySet())
            .apply()
        updatedModelIdsState.value = emptySet()
        updateCheckMessageState.value = "已标记当前版本为已知最新。"
    }

    fun shortVersionLabel(modelId: String): String? {
        val raw = latestVersionsState.value[modelId] ?: return null
        if (raw.isBlank()) return null
        return if (raw.length >= 10 && raw.contains("-")) raw.take(10) else raw.take(8)
    }

    fun isEnabled(ctx: Context): Boolean =
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).getBoolean(KEY_ENABLED, true)

    fun setEnabled(ctx: Context, value: Boolean) {
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).edit().putBoolean(KEY_ENABLED, value).apply()
    }

    fun getTone(ctx: Context): String =
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).getString(KEY_TONE, "warm") ?: "warm"

    fun setTone(ctx: Context, tone: String) {
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).edit().putString(KEY_TONE, tone).apply()
    }

    fun getCustomUrl(ctx: Context): String =
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).getString(KEY_URL, "") ?: ""

    fun setCustomUrl(ctx: Context, url: String) {
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).edit().putString(KEY_URL, url).apply()
    }

    fun getDownloadedFile(ctx: Context): String =
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).getString(KEY_FILE, "") ?: ""

    fun getDownloadedSize(ctx: Context): Long =
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).getLong(KEY_SIZE, 0L)

    fun getDownloadedAsrFile(ctx: Context): String =
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).getString("timetravel_downloaded_asr_file", "") ?: ""

    fun getDownloadedAsrSize(ctx: Context): Long =
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).getLong("timetravel_downloaded_asr_size", 0L)

    fun isAsrFileName(fileName: String): Boolean {
        val lower = fileName.lowercase(Locale.US)
        if (curatedAsr.any {
                val urlName = it.downloadUrl.substringAfterLast('/').lowercase(Locale.US)
                urlName.isNotEmpty() && (lower == urlName || lower.contains(it.id.lowercase(Locale.US)))
            }
        ) return true
        return lower.endsWith(".onnx") ||
            lower.contains("whisper") ||
            lower.contains("sensevoice") ||
            lower.contains("paraformer") ||
            lower.contains("funasr") ||
            lower.contains("moonshine") ||
            lower.contains("asr")
    }

    fun modelsDir(ctx: Context): File = File(ctx.filesDir, "models").apply { mkdirs() }

    fun setDownloaded(ctx: Context, fileName: String, sizeBytes: Long) {
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).edit()
            .putString(KEY_FILE, fileName)
            .putLong(KEY_SIZE, sizeBytes)
            .apply()
    }

    fun setDownloadedAsr(ctx: Context, fileName: String, sizeBytes: Long) {
        ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).edit()
            .putString("timetravel_downloaded_asr_file", fileName)
            .putLong("timetravel_downloaded_asr_size", sizeBytes)
            .apply()
    }

    fun clearDownloaded(ctx: Context) {
        val name = getDownloadedFile(ctx)
        if (name.isNotEmpty()) {
            File(modelsDir(ctx), name).delete()
        }
        setDownloaded(ctx, "", 0L)
    }

    fun clearDownloadedAsr(ctx: Context) {
        val name = getDownloadedAsrFile(ctx)
        if (name.isNotEmpty()) {
            File(modelsDir(ctx), name).delete()
        }
        setDownloadedAsr(ctx, "", 0L)
    }

    fun formatBytes(bytes: Long): String {
        if (bytes <= 0) return "0 B"
        val gb = bytes / (1024.0 * 1024.0 * 1024.0)
        if (gb >= 1.0) return String.format(Locale.US, "%.2f GB", gb)
        val mb = bytes / (1024.0 * 1024.0)
        if (mb >= 1.0) return String.format(Locale.US, "%.1f MB", mb)
        return String.format(Locale.US, "%.0f KB", bytes / 1024.0)
    }

    suspend fun headCheckSize(urlString: String): Pair<Boolean, String> = withContext(Dispatchers.IO) {
        val trimmed = urlString.trim()
        val parsed = runCatching { URL(trimmed) }.getOrNull()
            ?: return@withContext (true to "请输入有效的 http/https 模型权重直链。")
        val protocol = parsed.protocol.lowercase(Locale.US)
        if (protocol != "https" && protocol != "http") {
            return@withContext (true to "仅支持 http/https 模型直链。")
        }
        try {
            val conn = (parsed.openConnection() as HttpURLConnection).apply {
                requestMethod = "HEAD"
                connectTimeout = 15000
                readTimeout = 15000
                instanceFollowRedirects = true
            }
            val code = conn.responseCode
            val len = conn.contentLengthLong
            conn.disconnect()
            if (code !in 200..399) {
                return@withContext (true to "链接返回状态码 $code，请检查地址或权限。")
            }
            if (len <= 0L) {
                return@withContext (true to "服务器未返回 Content-Length，手机端建议控制在 3 GB 以内。")
            }
            val label = formatBytes(len)
            if (len > MOBILE_WARNING_BYTES) {
                true to "体积偏大（$label）：超过移动端建议上限 3 GB，可能导致内存不足，建议改用 Qwen3.5-0.8B / 2B 量化版。"
            } else {
                (protocol == "http") to "检测到文件大小约 $label${if (protocol == "http") "（非 HTTPS，建议优先使用 HTTPS）" else "，适合当前设备存放。"}"
            }
        } catch (e: Exception) {
            true to "检测失败：${e.localizedMessage ?: "网络错误"}"
        }
    }

    fun listDownloadedModels(ctx: Context): List<Pair<String, Long>> {
        val dir = modelsDir(ctx)
        val files = dir.listFiles() ?: return emptyList()
        return files
            .filter { it.isFile && !it.name.endsWith(".tmp") && !it.name.endsWith(".part") }
            .sortedByDescending { it.lastModified() }
            .map { it.name to it.length() }
    }

    fun deleteModelFile(ctx: Context, fileName: String) {
        val target = File(modelsDir(ctx), fileName)
        if (target.exists()) target.delete()
        if (getDownloadedFile(ctx) == fileName) {
            setDownloaded(ctx, "", 0L)
        }
        if (getDownloadedAsrFile(ctx) == fileName) {
            setDownloadedAsr(ctx, "", 0L)
        }
    }

    suspend fun downloadModel(
        ctx: Context,
        urlString: String,
        onProgress: (written: Long, total: Long) -> Unit = { _, _ -> }
    ): String = withContext(Dispatchers.IO) {
        val trimmed = urlString.trim()
        val parsed = runCatching { URL(trimmed) }.getOrNull() ?: return@withContext "无效链接，无法下载。"
        val fileName = parsed.path.substringAfterLast('/').ifBlank { "custom_model.gguf" }
        val dest = File(modelsDir(ctx), fileName)
        val tmp = File(modelsDir(ctx), "$fileName.tmp")
        return@withContext try {
            val conn = (parsed.openConnection() as HttpURLConnection).apply {
                connectTimeout = 20000
                readTimeout = 60000
                instanceFollowRedirects = true
            }
            val total = conn.contentLengthLong
            var written = 0L
            var lastReportMs = 0L
            conn.inputStream.use { input ->
                FileOutputStream(tmp).use { output ->
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buf)
                        if (read == -1) break
                        output.write(buf, 0, read)
                        written += read
                        val now = System.currentTimeMillis()
                        if (now - lastReportMs >= 150L) {
                            lastReportMs = now
                            onProgress(written, total)
                        }
                    }
                }
            }
            conn.disconnect()
            onProgress(written, total)
            if (dest.exists()) dest.delete()
            if (!tmp.renameTo(dest)) {
                tmp.copyTo(dest, overwrite = true)
                tmp.delete()
            }
            val size = dest.length()
            if (isAsrFileName(fileName)) {
                setDownloadedAsr(ctx, fileName, size)
                curatedAsr.firstOrNull { it.downloadUrl == trimmed }?.let { markModelSeen(ctx, it.id) }
                "下载完成并已启用语音转文字模型：$fileName（${formatBytes(size)}）"
            } else {
                setDownloaded(ctx, fileName, size)
                curated.firstOrNull { it.downloadUrl == trimmed }?.let { markModelSeen(ctx, it.id) }
                "下载完成并已启用时间旅行模型：$fileName（${formatBytes(size)}）"
            }
        } catch (e: Exception) {
            tmp.delete()
            "下载失败：${e.localizedMessage ?: "未知错误"}"
        }
    }
}

@Composable
fun TimeTravelOrbButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    isRunning: Boolean = false
) {
    val transition = rememberInfiniteTransition(label = "orb_pulse")
    val pulse by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(2400), RepeatMode.Reverse),
        label = "pulse"
    )
    Box(
        modifier = modifier
            .size(38.dp)
            .clip(CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Canvas(modifier = Modifier.size(34.dp)) {
            val center = Offset(size.width / 2f, size.height / 2f)
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(
                        Color(0xFF42D9D6).copy(alpha = 0.28f + 0.25f * pulse),
                        Color(0xFF0B2A30).copy(alpha = 0f)
                    ),
                    center = center,
                    radius = 17.dp.toPx()
                ),
                radius = 17.dp.toPx(),
                center = center
            )
            val ringAngle = -26f + pulse * 4f
            rotate(degrees = ringAngle, pivot = center) {
                drawOval(
                    color = Color(0xFFA7F3EE).copy(alpha = 0.88f),
                    topLeft = Offset(center.x - 14.dp.toPx(), center.y - 5.dp.toPx()),
                    size = Size(28.dp.toPx(), 10.dp.toPx()),
                    style = Stroke(width = 1.4.dp.toPx())
                )
            }
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(
                        Color.White,
                        Color(0xFFE6FBF9),
                        Color(0xFF42D9D6),
                        Color(0xFF103A42)
                    ),
                    center = Offset(center.x - 2.5.dp.toPx(), center.y - 2.5.dp.toPx()),
                    radius = 10.dp.toPx()
                ),
                radius = 8.5.dp.toPx(),
                center = center
            )
        }
    }
}

@Composable
fun TimeTravelDialog(
    db: DatabaseManager,
    onDismiss: () -> Unit
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var activeDates by remember { mutableStateOf<List<String>>(emptyList()) }
    var selectedDate by remember { mutableStateOf("") }
    var summary by remember { mutableStateOf<TimeTravelDaySummary?>(null) }
    var isLoading by remember { mutableStateOf(false) }
    var showDayChatsDialog by remember { mutableStateOf(false) }
    var daySessions by remember { mutableStateOf<List<DatabaseManager.DayChatSessionEntry>>(emptyList()) }
    var loadingDaySessions by remember { mutableStateOf(false) }
    val enabled = remember { TimeTravelModels.isEnabled(ctx) }
    val tone = remember { TimeTravelModels.getTone(ctx) }
    val fmt = remember { SimpleDateFormat("yyyy-MM-dd", Locale.CHINA) }

    fun loadDay(dateKey: String) {
        val parsed = runCatching { fmt.parse(dateKey) }.getOrNull() ?: return
        val startSec = parsed.time / 1000L
        val endSec = startSec + 86400L
        selectedDate = dateKey
        isLoading = true
        scope.launch {
            val res = withContext(Dispatchers.IO) { db.fetchDayArchive(dateKey, startSec, endSec) }
            summary = res
            isLoading = false
        }
    }

    LaunchedEffect(Unit) {
        val dates = withContext(Dispatchers.IO) { db.fetchActiveDates() }
        activeDates = dates
        // 默认不自动分析任何日期，等待用户选择日期或点击「时间裂缝」
        if (selectedDate.isEmpty() && dates.isNotEmpty()) {
            selectedDate = dates.first()
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth(0.94f)
                .fillMaxHeight(0.86f),
            shape = RoundedCornerShape(20.dp),
            tonalElevation = 6.dp
        ) {
            Column(modifier = Modifier.fillMaxSize()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(Brush.horizontalGradient(listOf(Color(0xFF0B2A30), Color(0xFF103A42))))
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    TimeTravelOrbButton(onClick = {}, isRunning = isLoading)
                    Spacer(Modifier.width(10.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text("让 Fox 带你回到那一天", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                        val modelName = TimeTravelModels.getDownloadedFile(ctx)
                        Text(
                            if (modelName.isNotEmpty()) "本地离线 · 已挂载 $modelName" else "本地离线 · 支持文字 / 语音转写 / 特殊消息归纳",
                            color = Color(0xFFA7F3EE),
                            fontSize = 11.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Filled.Close, contentDescription = "关闭", tint = Color.White)
                    }
                }

                if (!enabled) {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Text("时间旅行已关闭，请在设置页「时间旅行」中重新开启。")
                    }
                } else {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        item {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                Button(
                                    onClick = {
                                        if (activeDates.isNotEmpty()) {
                                            val idx = activeDates.indexOf(selectedDate)
                                            val next = activeDates[(idx + 1) % activeDates.size]
                                            loadDay(next)
                                        }
                                    },
                                    modifier = Modifier.weight(1f),
                                    enabled = activeDates.isNotEmpty(),
                                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF1C8F94))
                                ) {
                                    Icon(Icons.Filled.CalendarMonth, null, modifier = Modifier.size(18.dp))
                                    Spacer(Modifier.width(6.dp))
                                    Text("上一天记录", maxLines = 1)
                                }
                                OutlinedButton(
                                    onClick = { if (activeDates.isNotEmpty()) loadDay(activeDates.random()) },
                                    modifier = Modifier.weight(1f),
                                    enabled = activeDates.isNotEmpty()
                                ) {
                                    Icon(Icons.Filled.AutoAwesome, null, modifier = Modifier.size(18.dp))
                                    Spacer(Modifier.width(6.dp))
                                    Text("时间裂缝", maxLines = 1)
                                }
                            }
                        }

                        if (activeDates.isNotEmpty()) {
                            item {
                                Text(
                                    "共发现 ${activeDates.size} 天有聊天记录 · 当前：$selectedDate",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }

                        if (isLoading) {
                            item {
                                val loadingPulse = rememberInfiniteTransition(label = "ai_loading")
                                val pulseScale by loadingPulse.animateFloat(
                                    initialValue = 0.92f,
                                    targetValue = 1.08f,
                                    animationSpec = infiniteRepeatable(tween(900), RepeatMode.Reverse),
                                    label = "pulse_scale"
                                )
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(vertical = 28.dp),
                                    horizontalArrangement = Arrangement.Center,
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Icon(
                                        Icons.Filled.AutoAwesome,
                                        contentDescription = null,
                                        tint = Color(0xFF1C8F94),
                                        modifier = Modifier.size((20 * pulseScale).dp)
                                    )
                                    Spacer(Modifier.width(8.dp))
                                    Text(
                                        "Fox 正在翻阅那一天的记忆…",
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                            }
                        } else if (summary != null) {
                            val s = summary!!
                            val hasLocalModel = TimeTravelModels.getDownloadedFile(ctx).isNotBlank()
                            if (showDayChatsDialog) {
                                item {
                                    LaunchedEffect(s.dateKey) {
                                        loadingDaySessions = true
                                        daySessions = withContext(Dispatchers.IO) { db.fetchSessionsOnDate(s.dateKey) }
                                        loadingDaySessions = false
                                    }
                                    AlertDialog(
                                        onDismissRequest = { showDayChatsDialog = false },
                                        title = { Text("${s.dateKey} 聊天列表") },
                                        text = {
                                            if (loadingDaySessions) {
                                                Text("正在加载当日会话列表…")
                                            } else if (daySessions.isEmpty()) {
                                                Text("当天未找到聊天记录。")
                                            } else {
                                                LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                                    items(daySessions.size) { i ->
                                                        val entry = daySessions[i]
                                                        Row(modifier = Modifier.fillMaxWidth()) {
                                                            Text(entry.session.title, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                            Text("${entry.messageCount} 条", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                                        }
                                                    }
                                                }
                                            }
                                        },
                                        confirmButton = {
                                            TextButton(onClick = { showDayChatsDialog = false }) { Text("关闭") }
                                        }
                                    )
                                }
                            }
                            item {
                                androidx.compose.animation.AnimatedVisibility(
                                    visible = true,
                                    enter = androidx.compose.animation.fadeIn(tween(260)) + androidx.compose.animation.expandVertically()
                                ) {
                                ElevatedCard(shape = RoundedCornerShape(16.dp)) {
                                    Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                                            Text(s.dateKey, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                                            if (!hasLocalModel) {
                                                Text("仅统计模式", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                            }
                                        }
                                        if (hasLocalModel) {
                                            Text(s.buildPositiveSummary(tone), style = MaterialTheme.typography.bodyMedium)
                                        } else {
                                            Text("未启用本地模型，当前仅展示该日期的消息统计。", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                        }
                                        Column(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(10.dp))
                                                .clickable { showDayChatsDialog = true }
                                        ) {
                                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                                StatChip("总消息", "${s.totalMessages}", Modifier.weight(1f))
                                                StatChip("我发送", "${s.sentByMe}", Modifier.weight(1f))
                                                StatChip("收到", "${s.received}", Modifier.weight(1f))
                                                StatChip("会话", "${s.activeSessionCount}", Modifier.weight(1f))
                                            }
                                            Spacer(Modifier.height(4.dp))
                                            Text(
                                                "点击查看 ${s.dateKey} 的全部聊天列表 ›",
                                                style = MaterialTheme.typography.labelSmall,
                                                color = Color(0xFF147478)
                                            )
                                        }
                                        val mediaDesc = buildList {
                                            if (s.imageCount > 0) add("图片 ${s.imageCount}")
                                            if (s.videoCount > 0) add("视频 ${s.videoCount}")
                                            if (s.voiceCount > 0) {
                                                val dur = s.formattedVoiceDuration()
                                                add(if (dur.isEmpty()) "语音 ${s.voiceCount}" else "语音 ${s.voiceCount}($dur)")
                                            }
                                            if (s.emojiCount > 0) add("表情 ${s.emojiCount}")
                                            if (s.linkQuoteCount > 0) add("引用/链接 ${s.linkQuoteCount}")
                                            if (s.fileCount > 0) add("文件 ${s.fileCount}")
                                            if (s.redPacketTransferCount > 0) add("红包/转账 ${s.redPacketTransferCount}")
                                            if (s.locationCount > 0) add("位置 ${s.locationCount}")
                                            if (s.callCount > 0) add("通话 ${s.callCount}")
                                            if (s.miniProgramCount > 0) add("小程序 ${s.miniProgramCount}")
                                            if (s.mergedForwardCount > 0) add("合并转发 ${s.mergedForwardCount}")
                                            if (s.channelsVideoCount > 0) add("视频号 ${s.channelsVideoCount}")
                                            if (s.contactCardCount > 0) add("名片 ${s.contactCardCount}")
                                            if (s.patPatRecallCount > 0) add("拍一拍/系统 ${s.patPatRecallCount}")
                                        }
                                        if (mediaDesc.isNotEmpty()) {
                                            Text(
                                                "当日统计：${mediaDesc.joinToString(" · ")}",
                                                style = MaterialTheme.typography.labelMedium,
                                                color = Color(0xFF147478)
                                            )
                                        }
                                        if (hasLocalModel && s.voiceSampleLines.isNotEmpty()) {
                                            Text("语音消息摘录", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold)
                                            s.voiceSampleLines.take(4).forEach { line ->
                                                Text(line, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                            }
                                        }
                                        if (hasLocalModel && s.specialMessageHighlights.isNotEmpty()) {
                                            Text("特殊消息摘要", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold)
                                            s.specialMessageHighlights.take(6).forEach { line ->
                                                Text("· $line", style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                            }
                                        }
                                        if (s.topContacts.isNotEmpty()) {
                                            Text("那天最常联系", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold)
                                            s.topContacts.take(5).forEach { c ->
                                                Row(modifier = Modifier.fillMaxWidth()) {
                                                    Text(c.displayName, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                    Text("${c.messageCount} 条", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                                }
                                            }
                                        }
                                        if (hasLocalModel && s.sampleLines.isNotEmpty()) {
                                            Text("拾起的对话碎片（仅本地展示）", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold)
                                            s.sampleLines.take(4).forEach { line ->
                                                Text("“$line”", style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                            }
                                        }
                                    }
                                }
                                }
                            }
                        } else if (activeDates.isEmpty()) {
                            item { Text("当前账号暂无可用于时间旅行的聊天记录。") }
                        } else {
                            item {
                                ElevatedCard(shape = RoundedCornerShape(16.dp), modifier = Modifier.fillMaxWidth()) {
                                    Column(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(vertical = 28.dp, horizontal = 16.dp),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(8.dp)
                                    ) {
                                        Icon(
                                            Icons.Filled.CalendarMonth,
                                            contentDescription = null,
                                            tint = Color(0xFF1C8F94),
                                            modifier = Modifier.size(28.dp)
                                        )
                                        Text(
                                            "请选择一个日期，或点击「时间裂缝」",
                                            style = MaterialTheme.typography.bodyMedium,
                                            fontWeight = FontWeight.Medium
                                        )
                                        Text(
                                            "共检测到 ${activeDates.size} 个有聊天记录的日期",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun StatChip(label: String, value: String, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(10.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(value, fontWeight = FontWeight.Bold, fontSize = 15.sp)
        Text(label, fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
fun TimeTravelSettingsCard() {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var enabled by remember { mutableStateOf(TimeTravelModels.isEnabled(ctx)) }
    var tone by remember { mutableStateOf(TimeTravelModels.getTone(ctx)) }
    var customUrl by remember { mutableStateOf(TimeTravelModels.getCustomUrl(ctx)) }
    var sizeMsg by remember { mutableStateOf<String?>(null) }
    var sizeWarning by remember { mutableStateOf(false) }
    var isChecking by remember { mutableStateOf(false) }
    var isDownloading by remember { mutableStateOf(false) }
    var downloadedName by remember { mutableStateOf(TimeTravelModels.getDownloadedFile(ctx)) }
    var downloadedSize by remember { mutableStateOf(TimeTravelModels.getDownloadedSize(ctx)) }
    var downloadStatus by remember { mutableStateOf<String?>(null) }
    var showModels by remember { mutableStateOf(true) }
    var pendingDeleteModel by remember { mutableStateOf<Pair<String, Long>?>(null) }

    val updatedIds by TimeTravelModels.updatedModelIdsState
    val isCheckingUpdates by TimeTravelModels.isCheckingUpdatesState
    val updateMsg by TimeTravelModels.updateCheckMessageState

    LaunchedEffect(Unit) {
        TimeTravelModels.checkForUpdatesIfNeeded(ctx)
    }

    ElevatedCard(modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("时间旅行", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                if (updatedIds.isNotEmpty()) {
                    Surface(
                        color = Color(0xFFFFF7ED),
                        shape = RoundedCornerShape(999.dp)
                    ) {
                        Text(
                            "有 ${updatedIds.size} 个模型可更新",
                            color = Color(0xFFD97706),
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp)
                        )
                    }
                }
            }

            if (updatedIds.isNotEmpty()) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(Color(0xFFFFF7ED))
                        .padding(10.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Text(
                        "检测到 ${updatedIds.size} 个预置模型有新版本发布（非弹框提示）。预置直链始终指向最新 Release，可按需更新。",
                        fontSize = 12.sp,
                        color = Color(0xFF9A3412)
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { TimeTravelModels.markAllUpdatesSeen(ctx) }) {
                            Text("我知道了", fontSize = 12.sp)
                        }
                        TextButton(
                            onClick = { scope.launch { TimeTravelModels.checkForUpdatesIfNeeded(ctx, force = true) } },
                            enabled = !isCheckingUpdates
                        ) {
                            Text(if (isCheckingUpdates) "检测中…" else "重新检测", fontSize = 12.sp)
                        }
                    }
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("启用首页光球与时间旅行", modifier = Modifier.weight(1f))
                Switch(
                    checked = enabled,
                    onCheckedChange = {
                        enabled = it
                        TimeTravelModels.setEnabled(ctx, it)
                    }
                )
            }

            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                listOf("warm" to "温暖治愈", "lively" to "活力元气", "poetic" to "诗意回望", "spicy" to "辛辣评判").forEach { (key, label) ->
                    FilterChip(
                        selected = tone == key,
                        onClick = {
                            tone = key
                            TimeTravelModels.setTone(ctx, key)
                        },
                        label = { Text(label, fontSize = 12.sp) }
                    )
                }
            }

            OutlinedTextField(
                value = customUrl,
                onValueChange = {
                    customUrl = it
                    TimeTravelModels.setCustomUrl(ctx, it)
                },
                label = { Text("模型权重直链（默认最新 Release，建议 ≤ 3 GB）") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )

            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(
                    onClick = {
                        isChecking = true
                        scope.launch {
                            val (warn, msg) = TimeTravelModels.headCheckSize(customUrl)
                            sizeWarning = warn
                            sizeMsg = msg
                            isChecking = false
                        }
                    },
                    enabled = !isChecking && customUrl.isNotBlank()
                ) {
                    Text(if (isChecking) "检测中…" else "检测大小")
                }
                var downloadProgress by remember { mutableStateOf(0f) }
                var downloadTotalBytes by remember { mutableStateOf(0L) }
                var downloadedModels by remember { mutableStateOf(TimeTravelModels.listDownloadedModels(ctx)) }
                Button(
                    onClick = {
                        isDownloading = true
                        downloadProgress = 0f
                        downloadTotalBytes = 0L
                        downloadStatus = "正在连接并准备下载…"
                        scope.launch {
                            val status = TimeTravelModels.downloadModel(ctx, customUrl) { written, total ->
                                downloadTotalBytes = total
                                if (total > 0L) {
                                    val pct = (written.toFloat() / total.toFloat()).coerceIn(0f, 1f)
                                    downloadProgress = pct
                                    downloadStatus = "正在下载：${TimeTravelModels.formatBytes(written)} / ${TimeTravelModels.formatBytes(total)}（${(pct * 100).toInt()}%）"
                                } else {
                                    downloadStatus = "正在下载：已接收 ${TimeTravelModels.formatBytes(written)}"
                                }
                            }
                            downloadStatus = status
                            downloadedName = TimeTravelModels.getDownloadedFile(ctx)
                            downloadedSize = TimeTravelModels.getDownloadedSize(ctx)
                            downloadedModels = TimeTravelModels.listDownloadedModels(ctx)
                            isDownloading = false
                        }
                    },
                    enabled = !isDownloading && customUrl.isNotBlank()
                ) {
                    Icon(Icons.Filled.Download, null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text(if (isDownloading) "下载中…" else "下载")
                }
            }

            sizeMsg?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = if (sizeWarning) Color(0xFFD97706) else Color(0xFF15803D))
            }
            if (isDownloading) {
                LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
            }
            downloadStatus?.let { Text(it, style = MaterialTheme.typography.bodySmall) }

            val allDownloaded = TimeTravelModels.listDownloadedModels(ctx)
            if (allDownloaded.isNotEmpty()) {
                var activeAsrName by remember { mutableStateOf(TimeTravelModels.getDownloadedAsrFile(ctx)) }
                val llmLabel = if (downloadedName.isNotEmpty()) downloadedName else "未启用"
                val asrLabel = if (activeAsrName.isNotEmpty()) activeAsrName else "未启用"
                Text(
                    "当前已启用（可同时开启）：时间旅行：$llmLabel · 语音转文字：$asrLabel",
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Text("已下载模型（按类型独立启用）", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
                allDownloaded.forEach { (fileName, fileSize) ->
                    val isAsr = TimeTravelModels.isAsrFileName(fileName)
                    val isActive = if (isAsr) activeAsrName == fileName else downloadedName == fileName
                    val roleTag = if (isAsr) "语音转文字" else "时间旅行"
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                "$fileName · $roleTag",
                                style = MaterialTheme.typography.bodySmall,
                                fontWeight = if (isActive) FontWeight.SemiBold else FontWeight.Normal,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                "${TimeTravelModels.formatBytes(fileSize)} · 已下载",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                        if (isActive) {
                            Text("已启用", fontSize = 12.sp, color = Color(0xFF15803D), fontWeight = FontWeight.SemiBold)
                        } else {
                            TextButton(onClick = {
                                if (isAsr) {
                                    TimeTravelModels.setDownloadedAsr(ctx, fileName, fileSize)
                                    activeAsrName = fileName
                                    downloadStatus = "已启用语音转文字模型：$fileName（可与时间旅行模型同时启用）"
                                } else {
                                    TimeTravelModels.setDownloaded(ctx, fileName, fileSize)
                                    downloadedName = fileName
                                    downloadedSize = fileSize
                                    downloadStatus = "已启用时间旅行模型：$fileName（可与语音转文字模型同时启用）"
                                }
                            }) {
                                Text("启用", fontSize = 12.sp)
                            }
                        }
                        IconButton(onClick = {
                            pendingDeleteModel = fileName to fileSize
                        }) {
                            Icon(Icons.Filled.Delete, contentDescription = "删除模型")
                        }
                    }
                }
            }

            pendingDeleteModel?.let { (targetName, targetSize) ->
                AlertDialog(
                    onDismissRequest = { pendingDeleteModel = null },
                    title = { Text("确认删除模型？") },
                    text = {
                        Text("将永久删除本地模型文件「$targetName」（${TimeTravelModels.formatBytes(targetSize)}），删除后需重新下载才能使用。")
                    },
                    confirmButton = {
                        TextButton(onClick = {
                            TimeTravelModels.deleteModelFile(ctx, targetName)
                            downloadedName = TimeTravelModels.getDownloadedFile(ctx)
                            downloadedSize = TimeTravelModels.getDownloadedSize(ctx)
                            downloadStatus = "已删除模型文件：$targetName"
                            pendingDeleteModel = null
                        }) {
                            Text("确认删除", color = Color(0xFFFF3B30))
                        }
                    },
                    dismissButton = {
                        TextButton(onClick = { pendingDeleteModel = null }) {
                            Text("取消")
                        }
                    }
                )
            }

            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                TextButton(onClick = { showModels = !showModels }, modifier = Modifier.weight(1f)) {
                    Text(if (showModels) "收起预置推荐模型（5 款）" else "展开预置推荐模型（5 款）")
                }
                TextButton(
                    onClick = { scope.launch { TimeTravelModels.checkForUpdatesIfNeeded(ctx, force = true) } },
                    enabled = !isCheckingUpdates
                ) {
                    Icon(Icons.Filled.Refresh, null, modifier = Modifier.size(15.dp))
                    Spacer(Modifier.width(3.dp))
                    Text(if (isCheckingUpdates) "检测中" else "检查更新", fontSize = 12.sp)
                }
            }

            updateMsg?.let {
                Text(it, style = MaterialTheme.typography.labelSmall, color = if (updatedIds.isNotEmpty()) Color(0xFFD97706) else MaterialTheme.colorScheme.onSurfaceVariant)
            }

            if (showModels) {
                TimeTravelModels.curated.forEach { m ->
                    val hasUpdate = m.id in updatedIds
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.55f))
                            .padding(10.dp),
                        verticalArrangement = Arrangement.spacedBy(3.dp)
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(m.name, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, modifier = Modifier.weight(1f))
                            if (hasUpdate) {
                                Text(
                                    "有新版本",
                                    fontSize = 10.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = Color(0xFFD97706),
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(999.dp))
                                        .background(Color(0xFFFFF7ED))
                                        .padding(horizontal = 6.dp, vertical = 2.dp)
                                )
                            }
                            Text(
                                m.badge,
                                fontSize = 10.sp,
                                color = if (m.isCommercialFriendly) Color(0xFF147478) else Color(0xFFD97706)
                            )
                        }
                        Text(
                            "${m.params} · ${m.sizeLabel} · ${m.ram} · ${m.license}",
                            fontSize = 11.sp,
                            color = if (m.isCommercialFriendly) MaterialTheme.colorScheme.onSurfaceVariant else Color(0xFFD97706)
                        )
                        Text("能力：${m.modalities}", fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text("特点：${m.features}", fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text("建议：${m.advice}", fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        TimeTravelModels.shortVersionLabel(m.id)?.let { ver ->
                            Text("远端最新标识：$ver", fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                            modifier = Modifier.padding(top = 4.dp)
                        ) {
                            OutlinedButton(
                                onClick = {
                                    customUrl = m.downloadUrl
                                    TimeTravelModels.setCustomUrl(ctx, m.downloadUrl)
                                    sizeMsg = null
                                    if (hasUpdate && !isDownloading) {
                                        isDownloading = true
                                        downloadStatus = "正在下载 ${m.name} 最新版本…"
                                        scope.launch {
                                            val status = TimeTravelModels.downloadModel(ctx, m.downloadUrl)
                                            downloadStatus = status
                                            downloadedName = TimeTravelModels.getDownloadedFile(ctx)
                                            downloadedSize = TimeTravelModels.getDownloadedSize(ctx)
                                            isDownloading = false
                                        }
                                    }
                                },
                                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)
                            ) {
                                Text(if (hasUpdate) "下载最新" else "使用此链接", fontSize = 11.sp)
                            }
                            Text(
                                "查看仓库 →",
                                fontSize = 11.sp,
                                color = Color(0xFF1C8F94),
                                modifier = Modifier.clickable {
                                    ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(m.repoUrl)))
                                }
                            )
                            if (hasUpdate) {
                                Text(
                                    "忽略",
                                    fontSize = 11.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.clickable { TimeTravelModels.markModelSeen(ctx, m.id) }
                                )
                            }
                        }
                    }
                }
            }

            HorizontalDivider(thickness = 0.5.dp)
            Text("语音转文字模型（ASR，独立下载与更新）", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
            Text(
                "纯文本模型（Qwen3.5）无法直接识别原始音频；如需离线转写无 <voicetrans> 的语音，可选用下方轻量 ASR 模型：",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            var currentAsrId by remember { mutableStateOf(TimeTravelModels.selectedAsrModel(ctx)?.id ?: "sensevoice-small-onnx") }
            TimeTravelModels.curatedAsr.forEach { asr ->
                val isSelected = currentAsrId == asr.id
                Surface(
                    shape = RoundedCornerShape(10.dp),
                    color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.55f),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(asr.name, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                            if (isSelected) Text("当前选用", fontSize = 10.sp, color = Color(0xFF00A896), fontWeight = FontWeight.SemiBold)
                        }
                        Text("${asr.badge} · ${asr.sizeLabel} · ${asr.modalities}", fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text("建议：${asr.advice} · 许可：${asr.license}", fontSize = 10.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                            OutlinedButton(onClick = {
                                TimeTravelModels.setSelectedAsrModelId(ctx, asr.id)
                                currentAsrId = asr.id
                            }) {
                                Text(if (isSelected) "已设为默认" else "设为默认 ASR", fontSize = 11.sp)
                            }
                            Text(
                                "打开仓库",
                                fontSize = 11.sp,
                                color = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.clickable {
                                    ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(asr.repoUrl)))
                                }
                            )
                        }
                    }
                }
            }

            Text(
                "所有聊天、语音转写与特殊消息分析均在本地离线完成；启动检测仅查询 Hugging Face 公开元数据。预置推荐仅包含允许商用的开源模型（Apache 2.0 / MIT / FunASR v1.1）；用户自行通过链接添加的模型不受此限制。",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}
