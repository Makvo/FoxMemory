package com.ming.foxmemory

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteOrder
import kotlin.math.roundToInt

/**
 * Safe JNI wrapper for whisper.cpp (libwhisper.so).
 * Gracefully reports unavailable when native libraries haven't been built/bundled yet.
 */
object WhisperBridge {
    private val loaded: Boolean = runCatching {
        System.loadLibrary("ggml-base")
        System.loadLibrary("ggml-cpu")
        System.loadLibrary("ggml")
        System.loadLibrary("whisper")
        System.loadLibrary("foxmemory_whisper_jni")
        nativeIsAvailable()
    }.getOrDefault(false)

    fun isAvailable(): Boolean = loaded

    private external fun nativeIsAvailable(): Boolean

    private external fun nativeTranscribe(
        modelPath: String,
        samples: FloatArray,
        language: String
    ): String?

    private external fun nativeUnload()

    fun unloadModel() {
        if (loaded) {
            runCatching { nativeUnload() }
        }
    }

    fun transcribe(
        audioFile: File,
        modelFile: File,
        language: String = "zh"
    ): Result<String> {
        if (!loaded) {
            return Result.failure(
                IllegalStateException("当前安装包尚未包含 libwhisper.so / foxmemory_whisper_jni，请在 Mac 运行 android/scripts/build_whisper_ndk.sh 后重新打包。")
            )
        }
        if (!audioFile.exists()) {
            return Result.failure(IllegalArgumentException("语音文件不存在。"))
        }
        if (!modelFile.exists()) {
            return Result.failure(IllegalArgumentException("本地 Whisper 模型文件不存在。"))
        }
        val pcm = decodeTo16kMonoFloat(audioFile)
            ?: return Result.failure(IllegalStateException("无法解码该音频文件（若为专有编码需先转码为 WAV/M4A）。"))
        if (pcm.isEmpty()) {
            return Result.failure(IllegalStateException("音频解码结果为空。"))
        }
        return runCatching {
            val out = nativeTranscribe(modelFile.absolutePath, pcm, language)?.trim().orEmpty()
            if (out.startsWith("ERROR:")) {
                throw IllegalStateException(out.removePrefix("ERROR:").trim())
            }
            if (out.isEmpty()) {
                throw IllegalStateException("本地语音模型未识别出有效文字。")
            }
            out
        }
    }

    private fun decodeTo16kMonoFloat(file: File): FloatArray? {
        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(file.absolutePath)
            var trackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME).orEmpty()
                if (mime.startsWith("audio/")) {
                    trackIndex = i
                    format = f
                    break
                }
            }
            if (trackIndex < 0 || format == null) return null
            extractor.selectTrack(trackIndex)
            val mime = format.getString(MediaFormat.KEY_MIME) ?: return null
            val codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()

            val sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val channelCount = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            val rawShorts = ArrayList<Short>(sampleRate * 4)
            val info = MediaCodec.BufferInfo()
            var inputEos = false
            var outputEos = false

            while (!outputEos) {
                if (!inputEos) {
                    val inIdx = codec.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx) ?: continue
                        val read = extractor.readSampleData(inBuf, 0)
                        if (read < 0) {
                            codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputEos = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, read, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val outIdx = codec.dequeueOutputBuffer(info, 10_000)
                if (outIdx >= 0) {
                    val outBuf = codec.getOutputBuffer(outIdx)
                    if (outBuf != null && info.size > 0) {
                        outBuf.position(info.offset)
                        outBuf.limit(info.offset + info.size)
                        val shortBuf = outBuf.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                        val temp = ShortArray(shortBuf.remaining())
                        shortBuf.get(temp)
                        if (channelCount <= 1) {
                            for (s in temp) rawShorts.add(s)
                        } else {
                            var idx = 0
                            while (idx + channelCount <= temp.size) {
                                var sum = 0
                                for (c in 0 until channelCount) sum += temp[idx + c].toInt()
                                rawShorts.add((sum / channelCount).toShort())
                                idx += channelCount
                            }
                        }
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        outputEos = true
                    }
                }
            }
            codec.stop()
            codec.release()

            if (rawShorts.isEmpty()) return FloatArray(0)
            val ratio = sampleRate.toDouble() / 16000.0
            val outLen = (rawShorts.size / ratio).roundToInt().coerceAtLeast(1)
            FloatArray(outLen) { i ->
                val srcPos = (i * ratio).coerceIn(0.0, (rawShorts.size - 1).toDouble())
                val idx0 = srcPos.toInt()
                val idx1 = (idx0 + 1).coerceAtMost(rawShorts.size - 1)
                val frac = (srcPos - idx0).toFloat()
                val v0 = rawShorts[idx0] / 32768f
                val v1 = rawShorts[idx1] / 32768f
                v0 + (v1 - v0) * frac
            }
        } catch (_: Throwable) {
            null
        } finally {
            runCatching { extractor.release() }
        }
    }
}
