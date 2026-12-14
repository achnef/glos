package app.glos

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RealtimeStreamTest {
    @Test
    fun ticketOnlyForMistral() {
        assertEquals("rt_a", RealtimeStream.Ticket.parse("""{"token":"rt_a","url":"wss://api.mistral.ai/v1/audio/transcriptions/realtime?model=m"}""")?.token)
        assertNull(RealtimeStream.Ticket.parse("""{"token":"rt_a","url":"wss://evil.example/x"}"""))
        assertNull(RealtimeStream.Ticket.parse("""{"error":"streaming off"}"""))
    }

    @Test
    fun sessionUpdateLeavesMixedLanguageOpen() {
        val auto = JSONObject(RealtimeStream.sessionUpdate("auto", listOf("Głos"), 480)).getJSONObject("session")
        assertFalse(auto.has("language"))
        assertEquals("Głos", auto.getJSONArray("context_bias").getString(0))
        assertEquals(480, auto.getInt("target_streaming_delay_ms"))
        val pl = JSONObject(RealtimeStream.sessionUpdate("pl", emptyList(), 480)).getJSONObject("session")
        assertEquals("pl", pl.getString("language"))
        assertFalse(pl.has("context_bias"))
    }

    @Test
    fun appendAndParse() {
        val j = JSONObject(RealtimeStream.appendMessage(byteArrayOf(1, 0)) { "AQA=" })
        assertEquals("input_audio.append", j.getString("type"))
        assertEquals("AQA=", j.getString("audio"))
        assertEquals(RealtimeStream.Event.Delta("Cześć"), RealtimeStream.parse("""{"type":"transcription.text.delta","text":"Cześć"}"""))
        assertEquals(RealtimeStream.Event.Done("Cześć."), RealtimeStream.parse("""{"type":"transcription.done","text":"Cześć."}"""))
        assertTrue(RealtimeStream.parse("""{"type":"error","error":{"message":"x"}}""") is RealtimeStream.Event.Error)
        assertEquals(RealtimeStream.Event.Other, RealtimeStream.parse("not json"))
    }
}
