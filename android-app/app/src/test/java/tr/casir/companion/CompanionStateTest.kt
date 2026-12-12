package tr.casir.companion

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import tr.casir.companion.state.CompanionState

class CompanionStateTest {
    @Test
    fun firstFindIsNew() {
        val state = CompanionState()
        assertTrue(state.applyFind(1.0, 0.0, 2.0, 0.9, 0, 2))
        assertEquals(1, state.finds.size)
    }

    @Test
    fun replayAndMergeAreNotNew() {
        val state = CompanionState()
        state.applyFind(1.0, 0.0, 2.0, 0.9, 0, 2)
        // Identical reconnect replay: no beep.
        assertFalse(state.applyFind(1.0, 0.0, 2.0, 0.9, 0, 2))
        // Same spot, refreshed confidence: still not a new mushroom.
        assertFalse(state.applyFind(1.05, 0.0, 2.0, 0.95, 0, 3))
        assertEquals(1, state.finds.size)
    }

    @Test
    fun distantFindIsNew() {
        val state = CompanionState()
        state.applyFind(1.0, 0.0, 2.0, 0.9, 0, 2)
        assertTrue(state.applyFind(10.0, 0.0, 2.0, 0.9, 0, 2))
        assertEquals(2, state.finds.size)
    }
}
