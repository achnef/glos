package app.glos

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.io.ByteArrayOutputStream
import kotlin.math.min
import kotlin.math.sqrt

/** 16 kHz mono microphone capture into memory. Audio is never written to disk. */
class Recorder(private val onLevel: (Float) -> Unit) {
    @Volatile private var running = false
    @Volatile var peak = 0f
        private set
    private var thread: Thread? = null
    private val pcm = ByteArrayOutputStream()

    @SuppressLint("MissingPermission") // checked by the caller
    fun start(): Boolean {
        val minBuf = AudioRecord.getMinBufferSize(Wav.RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (minBuf <= 0) return false
        val rec = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION, Wav.RATE,
                AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(minBuf, Wav.RATE),
            )
        } catch (e: Exception) {
            return false
        }
        if (rec.state != AudioRecord.STATE_INITIALIZED) {
            rec.release(); return false
        }
        try {
            rec.startRecording()
        } catch (e: Exception) {
            rec.release(); return false
        }
        if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            rec.release(); return false // microphone busy (call, another app)
        }
        synchronized(pcm) { pcm.reset() }
        peak = 0f
        running = true
        thread = Thread({
            val buf = ShortArray(1600) // 100 ms
            val bytes = ByteArray(buf.size * 2)
            while (running) {
                val n = rec.read(buf, 0, buf.size)
                if (n < 0) break
                if (n == 0) continue
                var sum = 0.0
                for (i in 0 until n) {
                    val v = buf[i].toInt()
                    sum += (v * v).toDouble()
                    bytes[2 * i] = (v and 0xff).toByte()
                    bytes[2 * i + 1] = (v shr 8 and 0xff).toByte()
                }
                synchronized(pcm) { pcm.write(bytes, 0, n * 2) }
                val level = min(1.0, sqrt(sum / n) / 32768.0 * 7.0).toFloat()
                if (level > peak) peak = level
                onLevel(level)
            }
            try { rec.stop() } catch (_: Exception) {}
            rec.release()
        }, "glos-mic")
        thread?.start()
        return true
    }

    /** Live dictation: PCM captured so far from [byteOffset] on. */
    fun copyFrom(byteOffset: Int): ByteArray = synchronized(pcm) {
        val all = pcm.toByteArray()
        if (byteOffset >= all.size) ByteArray(0) else all.copyOfRange(byteOffset, all.size)
    }

    /** Stops and returns the captured PCM (16-bit little-endian). */
    fun stop(): ByteArray {
        running = false
        thread?.join(1500)
        thread = null
        return synchronized(pcm) { pcm.toByteArray() }
    }
}
