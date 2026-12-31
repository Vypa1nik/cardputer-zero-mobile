package org.cardputer.zero

import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test

class ScreenTest {
    @Test fun upgradeRejectsMissingSession() = runBlocking {
        val client = ZeroClient(fixtureAddress("ZERO_MOCK_PORT"))
        val screen = ScreenLink(this, client, client.fixture())
        val job = launch { screen.run() }
        try {
            assertNotNull(withTimeoutOrNull(4000) { screen.state.first { it.phase == Phase.UNAUTHORIZED } })
        } finally { job.cancelAndJoin() }
    }

    @Test fun overlappingViewersThenBandAndReconnect() = runBlocking {
        val address = fixtureAddress("ZERO_MOCK_PORT")
        val client = ZeroClient(address)
        val pairing = Pairing(client, client.fixture())
        val pending = pairing.start()
        repeat(2) { assertNull(pairing.poll(pending)) }
        val signed = ZeroClient(address, requireNotNull(pairing.poll(pending)))
        val screen = ScreenLink(this, signed, signed.fixture())
        val job = launch { screen.run() }
        try {
            suspend fun waitFor(predicate: (ScreenState) -> Boolean) =
                assertNotNull(withTimeoutOrNull(5000) { screen.state.first(predicate) })
            waitFor { it.phase == Phase.LIVE && it.frame?.width == 320 }
            screen.down(103)
            screen.up(103)
            waitFor { it.frame?.pixels?.contains(-1) == true }
            screen.down(68) // the shared mock drops this connection
            waitFor { it.phase == Phase.RETRY }
            waitFor { it.phase == Phase.LIVE }
            waitFor { it.frame?.pixels?.contains(-1) == true } // recovery sent releases
        } finally { job.cancelAndJoin() }
        assertEquals(Phase.IDLE, screen.state.value.phase)
        assertNull(screen.state.value.frame)
    }
}
