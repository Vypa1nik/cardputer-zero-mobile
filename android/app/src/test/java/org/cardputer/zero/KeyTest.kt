package org.cardputer.zero

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.*
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class KeyTest {
    @Test fun repeatReleaseAndRecovery() = runTest {
        val sent = mutableListOf<String>()
        val keys = Keys(this, { currentTime }) { sent += it }
        keys.down(103, repeat = true)
        advanceTimeBy(400)
        assertEquals(listOf("""{"t":"key","c":103,"v":1}"""), sent)
        runCurrent()
        keys.up(103)
        advanceTimeBy(500)
        assertEquals(listOf(1, 2, 0), sent.map { it.dropLast(1).last().digitToInt() })
        keys.down(28)
        keys.releaseAll()
        sent.clear()
        keys.recover()
        assertEquals(listOf(28, 103), sent.map { it.substringAfter("\"c\":").substringBefore(',').toInt() })
        assertTrue(sent.all { it.endsWith(":0}") })
    }

    @Test fun fastTapDoesNotCancelANewerPress() = runTest {
        val sent = mutableListOf<String>()
        val keys = Keys(this, { currentTime }) { sent += it }
        keys.down(28); keys.up(28)
        advanceTimeBy(40)
        assertEquals(1, sent.size)
        keys.down(28)
        advanceTimeBy(25)
        assertEquals(3, sent.size)
        keys.releaseAll()
        assertEquals(4, sent.size)
    }

    @Test fun shiftedAsciiAndCancelTyping() = runTest {
        val sent = mutableListOf<String>()
        val keys = Keys(this, { currentTime }) { sent += it }
        assertFalse(keys.type("č"))
        assertTrue(keys.type("A!"))
        advanceTimeBy(70)
        keys.releaseAll()
        advanceUntilIdle()
        assertEquals(listOf(42, 30, 30, 42), sent.map { it.substringAfter("\"c\":").substringBefore(',').toInt() })
    }

    @Test fun backoffAndPulseLimits() {
        val retry = Backoff()
        assertEquals(listOf(1, 2, 4, 8, 10, 10), List(6) { retry.next() })
        retry.reset()
        assertEquals(1, retry.next())
        val pulse = Pulse()
        assertFalse(pulse.due(0, 0))
        pulse.frame(0)
        assertTrue(pulse.due(30, 0))
        assertFalse(pulse.due(50, 1))
        assertFalse(pulse.due(60, 0))
        assertFalse(pulse.due(4000, 0))
        pulse.frame(4010)
        assertTrue(pulse.due(4020, 0))
    }
}
