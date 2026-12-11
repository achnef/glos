package app.glos

import java.io.ByteArrayOutputStream

/** Minimal multipart/form-data body builder (no external libraries). */
class Multipart(private val boundary: String = "GlosBoundary" + System.nanoTime()) {
    private val out = ByteArrayOutputStream()

    val contentType: String get() = "multipart/form-data; boundary=$boundary"

    private fun line(s: String = "") = out.write((s + "\r\n").toByteArray(Charsets.UTF_8))

    fun field(name: String, value: String): Multipart {
        line("--$boundary")
        line("Content-Disposition: form-data; name=\"$name\"")
        line()
        line(value)
        return this
    }

    fun file(name: String, fileName: String, type: String, bytes: ByteArray): Multipart {
        line("--$boundary")
        line("Content-Disposition: form-data; name=\"$name\"; filename=\"$fileName\"")
        line("Content-Type: $type")
        line()
        out.write(bytes)
        line()
        return this
    }

    fun build(): ByteArray {
        line("--$boundary--")
        return out.toByteArray()
    }
}
