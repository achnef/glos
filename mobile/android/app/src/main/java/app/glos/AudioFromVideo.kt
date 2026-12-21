package app.glos

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import java.io.File
import java.nio.ByteBuffer

/**
 * The sound of a shared video, copied out without re-encoding (fast, no quality loss):
 * AAC into .m4a, Opus/Vorbis into .webm. Only this goes to the server, never the picture.
 */
object AudioFromVideo {
    class NoSound : Exception("no audio track")

    data class Audio(val bytes: ByteArray, val extension: String, val mimeType: String)

    fun extract(context: Context, uri: Uri, maxBytes: Int): Audio {
        val extractor = MediaExtractor()
        val out = File.createTempFile("glos-share", null, context.cacheDir)
        try {
            extractor.setDataSource(context, uri, null)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw NoSound()
            val format = extractor.getTrackFormat(track)
            val codec = format.getString(MediaFormat.KEY_MIME).orEmpty()
            val (container, ext, mime) = when (codec) {
                MediaFormat.MIMETYPE_AUDIO_AAC -> Triple(MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4, "m4a", "audio/mp4")
                MediaFormat.MIMETYPE_AUDIO_OPUS, MediaFormat.MIMETYPE_AUDIO_VORBIS ->
                    Triple(MediaMuxer.OutputFormat.MUXER_OUTPUT_WEBM, "webm", "audio/webm")
                else -> throw CloudError(CloudError.Kind.SERVER, "server error 415")
            }
            extractor.selectTrack(track)
            val muxer = MediaMuxer(out.path, container)
            try {
                val dest = muxer.addTrack(format)
                muxer.start()
                val buf = ByteBuffer.allocate(format.takeIf { it.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE) }
                    ?.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)?.coerceAtLeast(64 * 1024) ?: (256 * 1024))
                val info = MediaCodec.BufferInfo()
                while (true) {
                    val n = extractor.readSampleData(buf, 0)
                    if (n < 0) break
                    info.set(0, n, extractor.sampleTime, if (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    muxer.writeSampleData(dest, buf, info)
                    if (out.length() > maxBytes) throw CloudError(CloudError.Kind.TOO_LONG, "too long")
                    extractor.advance()
                }
                muxer.stop()
            } finally {
                try { muxer.release() } catch (_: Exception) {}
            }
            if (out.length() > maxBytes) throw CloudError(CloudError.Kind.TOO_LONG, "too long")
            return Audio(out.readBytes(), ext, mime)
        } finally {
            extractor.release()
            out.delete()
        }
    }
}
