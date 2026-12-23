package app.glos

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.ServerSocket
import java.util.concurrent.CopyOnWriteArrayList

/** Runs the real HTTP client against a tiny local server that answers like Głos Cloud. */
class CloudClientTest {
    data class Req(val line: String, val headers: Map<String, String>, val body: ByteArray)

    private val server = ServerSocket(0)
    private val seen = CopyOnWriteArrayList<Req>()
    private val base get() = "http://127.0.0.1:${server.localPort}/v1"

    private fun serve(status: Int, body: String) {
        Thread {
            server.accept().use { s ->
                val input = s.getInputStream()
                val head = readHead(input)
                val lines = head.split("\r\n")
                val headers = lines.drop(1).filter { it.contains(":") }.associate {
                    it.substringBefore(":").trim().lowercase() to it.substringAfter(":").trim()
                }
                val len = headers["content-length"]?.toInt() ?: 0
                val bytes = ByteArray(len)
                var read = 0
                while (read < len) {
                    val n = input.read(bytes, read, len - read)
                    if (n < 0) break
                    read += n
                }
                seen.add(Req(lines[0], headers, bytes))
                val payload = body.toByteArray(Charsets.UTF_8)
                val out = s.getOutputStream()
                out.write(
                    ("HTTP/1.1 $status X\r\nContent-Type: application/json\r\nContent-Length: ${payload.size}\r\nConnection: close\r\n\r\n")
                        .toByteArray(Charsets.US_ASCII),
                )
                out.write(payload)
                out.flush()
            }
        }.start()
    }

    private fun readHead(input: InputStream): String {
        val buf = ByteArrayOutputStream()
        var last4 = 0
        while (true) {
            val b = input.read()
            if (b < 0) break
            buf.write(b)
            last4 = (last4 shl 8) or b
            if (last4 == 0x0d0a0d0a) break
        }
        return buf.toString("UTF-8")
    }

    @After fun close() = server.close()

    @Test fun transcribeSendsAudioCodeAndLanguage() {
        serve(200, """{"text":"  cześć, będę za chwilę "}""")
        val text = CloudClient(base, " abc123 ").transcribe(Wav.fromPcm16(ByteArray(3200)), "pl")
        assertEquals("cześć, będę za chwilę", text)
        val r = seen.single()
        assertEquals("POST /v1/audio/transcriptions HTTP/1.1", r.line)
        assertEquals("Bearer abc123", r.headers["authorization"])
        assertTrue(r.headers["content-type"]!!.startsWith("multipart/form-data; boundary="))
        val body = String(r.body, Charsets.ISO_8859_1)
        assertTrue(body.contains("name=\"file\"; filename=\"audio.wav\""))
        assertTrue(body.contains("RIFF"))
        assertTrue(body.contains("name=\"language\"\r\n\r\npl\r\n"))
    }

    @Test fun sharedVoiceMessageKeepsItsFormatAndReturnsCleanText() {
        serve(200, """{"text":"eee cześć będę za chwilę","clean":"Cześć, będę za chwilę.","language":"pl","words":5}""")
        val r = CloudClient(base, "c").transcribeShared(byteArrayOf(0x4F, 0x67, 0x67, 0x53), "PTT-2026.opus", "audio/ogg", listOf("Achref"))
        assertEquals("Cześć, będę za chwilę.", r.best)
        assertEquals("pl", r.language)
        val body = String(seen.single().body, Charsets.ISO_8859_1)
        assertTrue(body.contains("name=\"source\"\r\n\r\nshared\r\n"))
        assertTrue(body.contains("name=\"file\"; filename=\"PTT-2026.opus\"\r\nContent-Type: audio/ogg"))
        assertTrue(body.contains("OggS"))
        assertTrue(!body.contains("name=\"language\""))
    }

    @Test fun sharedFallsBackToPlainTranscript() {
        serve(200, """{"text":"ok","clean":null,"language":null}""")
        assertEquals("ok", CloudClient(base, "c").transcribeShared(ByteArray(4), "a.m4a", "audio/mp4").best)
    }

    @Test fun sharedLinkSendsUrlNotFile() {
        serve(200, """{"text":"witam w podcaście","clean":"Witam w podcaście.","language":"pl"}""")
        assertEquals("Witam w podcaście.", CloudClient(base, "c").transcribeSharedLink("https://example.com/ep1.mp3").best)
        val body = String(seen.single().body, Charsets.UTF_8)
        assertTrue(body.contains("name=\"url\"\r\n\r\nhttps://example.com/ep1.mp3\r\n"))
        assertTrue(!body.contains("name=\"file\""))
    }

    @Test fun sharedRefusedWhenTooLongForThePlan() {
        serve(429, """{"error":"not enough words left","estimate":1200,"left":300}""")
        val e = try { CloudClient(base, "c").transcribeSharedLink("https://example.com/a.mp3"); null } catch (e: CloudError) { e }
        assertEquals(CloudError.Kind.LIMIT, e?.kind)
        assertEquals(Pair(1200, 300), CloudClient.shortfall(e!!))
    }

    @Test fun sharedTruncatedAtTheLimit() {
        serve(200, """{"text":"a b","clean":null,"language":"pl","truncated":true}""")
        assertTrue(CloudClient(base, "c").transcribeSharedLink("https://example.com/a.mp3").truncated)
    }

    @Test fun sharedTranslation() {
        serve(200, """{"translation":" I'll be there in a minute. ","words":5}""")
        assertEquals("I'll be there in a minute.", CloudClient(base, "c").translateShared("Będę za chwilę.", "en"))
        val body = String(seen.single().body, Charsets.UTF_8)
        assertTrue(body.contains("name=\"translate\"\r\n\r\nen\r\n"))
    }

    @Test fun autoLanguageIsNotSent() {
        serve(200, """{"text":"hi"}""")
        CloudClient(base, "c").transcribe(Wav.fromPcm16(ByteArray(10)), "auto")
        assertTrue(!String(seen.single().body, Charsets.ISO_8859_1).contains("name=\"language\""))
    }

    @Test fun chatReturnsContent() {
        serve(200, """{"choices":[{"index":0,"message":{"role":"assistant","content":"Będę za 15 minut"}}]}""")
        val out = CloudClient("$base/", "c").chat("system", "będę za piętnaście minut")
        assertEquals("Będę za 15 minut", out)
        val r = seen.single()
        assertEquals("POST /v1/chat/completions HTTP/1.1", r.line)
        val json = org.json.JSONObject(String(r.body, Charsets.UTF_8))
        assertEquals(2, json.getJSONArray("messages").length())
        assertEquals("będę za piętnaście minut", json.getJSONArray("messages").getJSONObject(1).getString("content"))
    }

    @Test fun checkReadsRegion() {
        serve(200, """{"ok":true,"region":"fra1","provider":"mistral"}""")
        assertEquals("mistral · fra1", CloudClient(base, "c").check())
        assertEquals("GET /v1/me HTTP/1.1", seen.single().line)
    }

    @Test fun wrongCodeIsReported() {
        serve(401, """{"error":"invalid access code"}""")
        try {
            CloudClient(base, "wrong").check(); fail()
        } catch (e: CloudError) {
            assertEquals(CloudError.Kind.BAD_CODE, e.kind)
        }
    }

    @Test fun missingCodeNeverCallsServer() {
        try {
            CloudClient(base, "  ").check(); fail()
        } catch (e: CloudError) {
            assertEquals(CloudError.Kind.NO_CODE, e.kind)
        }
        assertTrue(seen.isEmpty())
    }

    @Test fun offlineIsNetworkError() {
        val port = server.localPort
        server.close()
        try {
            CloudClient("http://127.0.0.1:$port/v1", "c").check(); fail()
        } catch (e: CloudError) {
            assertEquals(CloudError.Kind.NETWORK, e.kind)
        }
    }

    @Test fun fullName() {
        assertEquals("Jan Kowalski", Profile(" Jan ", "Kowalski").fullName)
        assertEquals("", Profile(" ").fullName)
    }

    @Test fun adminFlag() {
        assertEquals(true, PlanInfo.parse("""{"admin":true,"usage":{}}""")?.admin)
        assertEquals(false, PlanInfo.parse("""{"usage":{}}""")?.admin)
    }

    @Test fun blockedAnswer() {
        assertEquals("2026-12-30T00:00:00.000Z", CloudError.blockedUntil("""{"error":"account blocked","until":"2026-12-30T00:00:00.000Z","reason":""}"""))
        assertEquals("", CloudError.blockedUntil("""{"error":"account blocked","until":null,"reason":"x"}"""))
        assertEquals(null, CloudError.blockedUntil("""{"error":"not an admin"}"""))
        assertEquals(null, CloudError.blockedUntil("<html>"))
    }

    @Test fun statusMapping() {
        assertEquals(CloudError.Kind.TOO_LONG, CloudClient.errorFor(413).kind)
        assertEquals(CloudError.Kind.LIMIT, CloudClient.errorFor(429).kind)
        assertEquals(CloudError.Kind.SERVER, CloudClient.errorFor(502).kind)
    }
}
