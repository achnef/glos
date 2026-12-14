package app.glos

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class NoteTest {
    @Test
    fun latestEditWins() {
        val local = listOf(Note("a", "new", 20.0), Note("b", "only here", 5.0))
        val remote = listOf(Note("a", "old", 10.0), Note("c", "from phone", 7.0))
        val (all, push) = Note.merge(local, remote)
        assertEquals(setOf("a", "b", "c"), all.map { it.id }.toSet())
        assertEquals("new", all.first { it.id == "a" }.text)
        assertEquals(setOf("a", "b"), push.map { it.id }.toSet())
    }

    @Test
    fun remoteDeletionWins() {
        val (all, push) = Note.merge(listOf(Note("a", "x", 10.0)), listOf(Note("a", "", 30.0, deleted = true)))
        assertTrue(all.first().deleted)
        assertTrue(push.isEmpty())
    }
}
