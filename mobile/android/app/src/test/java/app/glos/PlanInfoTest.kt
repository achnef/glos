package app.glos

import org.junit.Assert.*
import org.junit.Test

class PlanInfoTest {
    @Test fun parsesPlusInSlowMode() {
        val p = PlanInfo.parse("""{"ok":true,"billing":true,"account":{"id":"abc123","email":"a@b.pl","plan":"plus"},"usage":{"words":120000,"limit":100000,"plan":"plus","phase":"slow","period":"month","resets":"2027-01-01T00:00:00.000Z","warn":false}}""")!!
        assertEquals("abc123", p.accountId)
        assertEquals("slow", p.phase)
        assertEquals(100_000, p.limit)
        assertTrue(p.isPaid)
        assertTrue(p.billing)
        assertNotNull(p.resets)
    }

    @Test fun betaHasNoLimit() {
        val p = PlanInfo.parse("""{"billing":false,"account":{"id":"x","plan":"beta"},"usage":{"words":5,"limit":null,"plan":"beta","phase":"full","period":"week"}}""")!!
        assertNull(p.limit)
        assertFalse(p.billing)
    }

    @Test fun storeKeyOnlyWhenBillingOn() {
        assertEquals("goog_x", PlanInfo.storeKey("""{"billing":true,"revenuecat":{"ios":null,"android":"goog_x"}}"""))
        assertNull(PlanInfo.storeKey("""{"billing":false,"revenuecat":{"android":"goog_x"}}"""))
        assertNull(PlanInfo.storeKey("""{"billing":true,"revenuecat":{"android":null}}"""))
    }
}
