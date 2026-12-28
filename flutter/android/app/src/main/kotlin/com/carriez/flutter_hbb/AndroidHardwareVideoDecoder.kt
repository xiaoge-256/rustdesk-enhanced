package com.carriez.flutter_hbb

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import android.view.Surface
import androidx.annotation.Keep
import io.flutter.view.TextureRegistry
import java.util.concurrent.ConcurrentHashMap

/**
 * Zero-copy GPU hardware video decoder feeding directly into a Flutter SurfaceTexture.
 *
 * Mirrors UU Remote's AsyncMediaCodec -> Surface architecture:
 * - Receives compressed H.264 / H.265 Annex-B NAL units from Rust via JNI
 * - Decodes in hardware with low-latency vendor/API30+ flags directly onto Surface
 * - Drains all ready output buffers per frame and renders only the newest one (zero playout delay)
 * - Returns status codes to Rust:
 *     1 = handled on GPU Surface (skip CPU decode & RGBA copy)
 *     2 = surface active but waiting for keyframe (Rust requests refresh + keeps fallback)
 *     0 = surface inactive or decoder broken (Rust falls back seamlessly to CPU / onRgba)
 */
@Keep
object AndroidHardwareVideoDecoder {
    private const val TAG = "RdHwVideoDec"
    const val STATUS_FALLBACK = 0
    const val STATUS_HANDLED = 1
    const val STATUS_NEED_KEYFRAME = 2

    private class DisplaySession(
        val display: Int,
        val entry: TextureRegistry.SurfaceTextureEntry,
        val surface: Surface,
        val onReady: (display: Int, width: Int, height: Int) -> Unit,
    ) {
        val lock = Any()
        var codec: MediaCodec? = null
        var mime: String? = null
        var width: Int = 0
        var height: Int = 0
        var hasRenderedFirstFrame: Boolean = false
        var keyframeRequested: Boolean = false
        var broken: Boolean = false
        var consecutiveErrors: Int = 0

        fun releaseCodecLocked() {
            try {
                codec?.stop()
            } catch (_: Throwable) {
            }
            try {
                codec?.release()
            } catch (_: Throwable) {
            }
            codec = null
            mime = null
        }

        fun destroyLocked() {
            releaseCodecLocked()
            try {
                surface.release()
            } catch (_: Throwable) {
            }
            try {
                entry.release()
            } catch (_: Throwable) {
            }
        }
    }

    private val sessions = ConcurrentHashMap<Int, DisplaySession>()

    fun acquireSurface(
        display: Int,
        textureRegistry: TextureRegistry,
        onReady: (display: Int, width: Int, height: Int) -> Unit,
    ): Long {
        releaseSurface(display)
        val entry = textureRegistry.createSurfaceTexture()
        val surface = Surface(entry.surfaceTexture())
        val session = DisplaySession(display, entry, surface, onReady)
        sessions[display] = session
        Log.i(TAG, "Acquired GPU SurfaceTexture for display=$display textureId=${entry.id()}")
        return entry.id()
    }

    fun releaseSurface(display: Int) {
        val old = sessions.remove(display) ?: return
        synchronized(old.lock) {
            old.destroyLocked()
        }
        Log.i(TAG, "Released GPU SurfaceTexture for display=$display")
    }

    fun releaseAll() {
        val keys = sessions.keys.toList()
        for (k in keys) {
            releaseSurface(k)
        }
    }

    @JvmStatic
    fun isSurfaceActive(display: Int): Boolean {
        val session = sessions[display] ?: return false
        return !session.broken && session.surface.isValid
    }

    @JvmStatic
    fun resetDecoder(display: Int) {
        val session = sessions[display] ?: return
        synchronized(session.lock) {
            session.releaseCodecLocked()
            session.keyframeRequested = false
            session.consecutiveErrors = 0
        }
        Log.i(TAG, "Reset MediaCodec decoder for display=$display")
    }

    private fun containsKeyConfigNal(isH265: Boolean, data: ByteArray): Boolean {
        val len = data.size
        var i = 0
        while (i + 4 < len) {
            if (data[i].toInt() == 0 && data[i + 1].toInt() == 0) {
                var nalStart = -1
                if (data[i + 2].toInt() == 1) {
                    nalStart = i + 3
                } else if (i + 4 < len && data[i + 2].toInt() == 0 && data[i + 3].toInt() == 1) {
                    nalStart = i + 4
                }
                if (nalStart in 0 until len) {
                    val hdr = data[nalStart].toInt() and 0xFF
                    if (isH265) {
                        val nalType = (hdr shr 1) and 0x3F
                        // VPS=32, SPS=33, PPS=34, IDR_W_RADL=19, IDR_N_LP=20, CRA=21
                        if (nalType == 32 || nalType == 33 || nalType == 19 || nalType == 20 || nalType == 21) {
                            return true
                        }
                    } else {
                        val nalType = hdr and 0x1F
                        // SPS=7, IDR=5
                        if (nalType == 7 || nalType == 5) {
                            return true
                        }
                    }
                    i = nalStart
                    continue
                }
            }
            i++
        }
        return false
    }

    private fun createLowLatencyDecoder(mime: String, surface: Surface): MediaCodec {
        // Stage 1: try hardware low-latency flags (API 30+ KEY_LOW_LATENCY + vendor extensions)
        // Note: do NOT override KEY_MAX_WIDTH/KEY_MAX_HEIGHT/KEY_MAX_INPUT_SIZE here — modern
        // Qualcomm/MediaTek decoders already allocate ~8.8MB buffers up to 4K/8K natively and
        // handle SPS/PPS resolution changes automatically via INFO_OUTPUT_FORMAT_CHANGED.
        var firstAttempt: MediaCodec? = null
        try {
            val codec = MediaCodec.createDecoderByType(mime)
            firstAttempt = codec
            val format = MediaFormat.createVideoFormat(mime, 1920, 1080)
            format.setInteger(MediaFormat.KEY_PRIORITY, 0)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }
            format.setInteger("vendor.qti-ext-dec-low-latency.enable", 1)
            format.setInteger("vendor.low-latency.enable", 1)
            format.setInteger("vendor.rtc-ext-dec-low-latency.enable", 1)
            codec.configure(format, surface, null, 0)
            codec.start()
            Log.i(TAG, "Configured MediaCodec($mime) with low-latency extensions")
            return codec
        } catch (e: Throwable) {
            Log.w(TAG, "Low-latency MediaCodec($mime) configure failed (${e.javaClass.simpleName}), retrying standard Surface config")
            try {
                firstAttempt?.release()
            } catch (_: Throwable) {
            }
        }

        // Stage 2: universal zero-copy Surface MediaCodec config (compatible with all decoders)
        val codec = MediaCodec.createDecoderByType(mime)
        try {
            val format = MediaFormat.createVideoFormat(mime, 1920, 1080)
            codec.configure(format, surface, null, 0)
            codec.start()
            Log.i(TAG, "Configured MediaCodec($mime) with standard zero-copy Surface mode")
            return codec
        } catch (e: Throwable) {
            try {
                codec.release()
            } catch (_: Throwable) {
            }
            throw e
        }
    }

    private fun drainOutputsLocked(
        session: DisplaySession,
        codec: MediaCodec,
        initialWaitUs: Long,
    ): Boolean {
        val info = MediaCodec.BufferInfo()
        val readyIndices = ArrayList<Int>(4)
        var waitUs = initialWaitUs
        while (true) {
            val outIdx = codec.dequeueOutputBuffer(info, waitUs)
            waitUs = 0L
            if (outIdx >= 0) {
                readyIndices.add(outIdx)
            } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val fmt = codec.outputFormat
                val rawW = fmt.getInteger(MediaFormat.KEY_WIDTH)
                val rawH = fmt.getInteger(MediaFormat.KEY_HEIGHT)
                val w = if (fmt.containsKey("crop-right") && fmt.containsKey("crop-left")) {
                    fmt.getInteger("crop-right") - fmt.getInteger("crop-left") + 1
                } else {
                    rawW
                }
                val h = if (fmt.containsKey("crop-bottom") && fmt.containsKey("crop-top")) {
                    fmt.getInteger("crop-bottom") - fmt.getInteger("crop-top") + 1
                } else {
                    rawH
                }
                if (w > 0 && h > 0 && (w != session.width || h != session.height)) {
                    session.width = w
                    session.height = h
                    try {
                        session.entry.surfaceTexture().setDefaultBufferSize(w, h)
                    } catch (_: Throwable) {
                    }
                    Log.i(
                        TAG,
                        "GPU decoder output format ready: display=${session.display} ${w}x${h} mime=${session.mime}"
                    )
                    if (session.hasRenderedFirstFrame) {
                        session.onReady(session.display, w, h)
                    }
                }
            } else {
                break
            }
        }
        if (readyIndices.isEmpty()) {
            return false
        }
        // Zero playout delay: drop stale queued frames and render only the newest frame on GPU
        val lastPos = readyIndices.size - 1
        for (i in 0 until lastPos) {
            codec.releaseOutputBuffer(readyIndices[i], false)
        }
        codec.releaseOutputBuffer(readyIndices[lastPos], true)
        if (!session.hasRenderedFirstFrame) {
            session.hasRenderedFirstFrame = true
            session.onReady(session.display, session.width, session.height)
        }
        return true
    }

    @JvmStatic
    fun submitEncodedFrame(
        display: Int,
        isH265: Boolean,
        ptsMs: Long,
        isKey: Boolean,
        data: ByteArray,
    ): Int {
        val session = sessions[display] ?: return STATUS_FALLBACK
        if (session.broken || !session.surface.isValid) {
            return STATUS_FALLBACK
        }
        if (data.isEmpty()) {
            return STATUS_HANDLED
        }
        synchronized(session.lock) {
            if (session.broken || !session.surface.isValid) {
                return STATUS_FALLBACK
            }
            val mime = if (isH265) MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
            val keyLike = isKey || containsKeyConfigNal(isH265, data)

            if (session.codec == null || session.mime != mime) {
                if (!keyLike) {
                    val status = if (!session.keyframeRequested) {
                        session.keyframeRequested = true
                        STATUS_NEED_KEYFRAME
                    } else {
                        STATUS_FALLBACK
                    }
                    return status
                }
                session.releaseCodecLocked()
                try {
                    session.codec = createLowLatencyDecoder(mime, session.surface)
                    session.mime = mime
                    session.keyframeRequested = false
                    session.consecutiveErrors = 0
                    Log.i(TAG, "Started zero-copy MediaCodec($mime) for display=$display")
                } catch (e: Throwable) {
                    Log.e(TAG, "Failed to start MediaCodec($mime) on Surface: ${e.message}", e)
                    session.releaseCodecLocked()
                    session.broken = true
                    return STATUS_FALLBACK
                }
            }

            val codec = session.codec ?: return STATUS_FALLBACK
            try {
                var inIdx = codec.dequeueInputBuffer(8_000L)
                if (inIdx < 0) {
                    drainOutputsLocked(session, codec, 0L)
                    inIdx = codec.dequeueInputBuffer(4_000L)
                }
                if (inIdx < 0) {
                    // Input queue saturated: drop non-keyframe to stay low-latency
                    drainOutputsLocked(session, codec, 0L)
                    return STATUS_HANDLED
                }
                val inputBuf = codec.getInputBuffer(inIdx) ?: return STATUS_FALLBACK
                inputBuf.clear()
                if (inputBuf.capacity() < data.size) {
                    codec.queueInputBuffer(inIdx, 0, 0, 0L, 0)
                    return STATUS_FALLBACK
                }
                inputBuf.put(data)
                val ptsUs = if (ptsMs > 0L) ptsMs * 1000L else System.nanoTime() / 1000L
                val flags = if (keyLike) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                codec.queueInputBuffer(inIdx, 0, data.size, ptsUs, flags)

                // Drain immediately (wait up to 2ms so newly decoded frame renders this tick)
                drainOutputsLocked(session, codec, 2_000L)
                session.consecutiveErrors = 0
                return STATUS_HANDLED
            } catch (e: Throwable) {
                session.consecutiveErrors++
                Log.w(TAG, "MediaCodec surface decode error (#${session.consecutiveErrors}): ${e.message}")
                session.releaseCodecLocked()
                if (session.consecutiveErrors >= 3) {
                    session.broken = true
                    return STATUS_FALLBACK
                }
                session.keyframeRequested = true
                return STATUS_NEED_KEYFRAME
            }
        }
    }
}
