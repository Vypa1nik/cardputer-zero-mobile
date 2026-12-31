package org.cardputer.zero

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okio.ByteString.Companion.encodeUtf8
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Base64

// Tools/test.py provides a randomized token and an isolated mock PTY (fake sudo and nmcli).
// fixture() rewrites only the test destination to 127.0.0.1 before any network I/O.
class LoopbackFeaturesTest {
    private fun endpoint(): FeatureTransport {
        val address = fixtureAddress("ZERO_MOCK_PORT")
        val client = ZeroClient(address, Session(address, "zd_token", requireNotNull(System.getenv("ZERO_MOCK_KEY"))))
        return FeatureTransport(client, client.fixture())
    }

    @Test fun statusAndCatalogRequireJson() = runBlocking {
        val api = endpoint()
        assertEquals(8_000_000_000L, api.deviceStatus().freeDisk)
        assertTrue(api.featureCatalog(true).first().selfUpdate)
        val error = runCatching { api.featureJson("/fixture/redirect") }.exceptionOrNull()
        assertTrue(error is FeatureFailure)
        assertTrue(runCatching { api.featureJson("/fixture/fallback") }.exceptionOrNull() is FeatureFailure)
    }

    @Test fun installStatusAndTruncatedStream() = runBlocking {
        val api = endpoint()
        val app = api.featureCatalog(false).first { it.canInstall }
        val password = "secrét \"horse\\"
        val progress = mutableListOf<Float>()
        api.installFeatureApp(app.copy(id = "ok"), password) { progress.add(it.fraction) }
        assertEquals(1f, progress.last())
        suspend fun failure(id: String, key: String = password): FeatureFailure {
            val error = runCatching { api.installFeatureApp(app.copy(id = id), key) {} }.exceptionOrNull()
            return error as? FeatureFailure ?: throw AssertionError("Expected install failure for $id", error)
        }
        assertEquals(R.string.feature_denied, failure("ok", "wrong").label)
        assertEquals(R.string.feature_busy, failure("busy").label)
        assertEquals(R.string.feature_interrupted, failure("cut").label)
        assertTrue(failure("bad").detail.contains("libfoo"))
    }

    @Test fun fileRoundTripAndTrashConflict() = runBlocking {
        val api = endpoint()
        val home = api.featureFolder("")
        val dir = "new;+& folder"
        api.changeFile(home, FileChange.Folder, null, dir)
        val path = childPath(home.path, dir)
        val bytes = byteArrayOf(0, 1, 13, 10, 23, -1)
        suspend fun put() = api.uploadFeatureFile(path, "a;+.txt", bytes.size.toLong(), { bytes.inputStream() }) {}
        assertEquals("a;+.txt", put())
        assertEquals("a;+ 2.txt", put())
        val listing = api.featureFolder(path)
        val file = listing.entries.single { it.name == "a;+.txt" }
        assertNotNull(file.modified)
        val output = ByteArrayOutputStream()
        api.downloadFeatureFile(file, { output }) {}
        assertArrayEquals(bytes, output.toByteArray())
        api.changeFile(listing, FileChange.Rename, file, "usb")
        val updated = api.featureFolder(path)
        val protected = updated.entries.single { it.name == "usb" }
        val blocked = runCatching { api.changeFile(updated, FileChange.Trash, protected, "") }.exceptionOrNull()
        assertEquals(R.string.feature_cannot_trash, (blocked as FeatureFailure).label)
        api.changeFile(updated, FileChange.Trash, updated.entries.first { it.name != "usb" }, "")
        assertEquals("usb", api.featureFolder(path).entries.single().name)
    }

    @Test fun unauthorizedShellStopsInsteadOfRetrying() = runBlocking {
        val client = ZeroClient(fixtureAddress("ZERO_MOCK_PORT"))
        val api = FeatureTransport(client, client.fixture())
        val error = runCatching {
            withTimeout(4_000) { api.withTerminalSocket { _, frames -> frames.receive() } }
        }.exceptionOrNull()
        assertEquals(R.string.feature_pair, (error as? FeatureFailure)?.label)
    }

    @Test fun shellReceivesResizeTextThenBinaryInput() = runBlocking {
        val api = endpoint()
        withTimeout(8_000) {
            api.withTerminalSocket { socket, frames ->
                frames.receive()
                assertTrue(socket.send(terminalResize(91, 23)!!))
                assertTrue(socket.send("stty size\n".encodeUtf8()))
                var output = ""
                while (!output.contains("23 91")) output += frames.receive().utf8()
            }
        }
    }

    @Test fun wifiUsesStdinAndDoesNotSwitchOrEchoSecrets() = runBlocking {
        val api = endpoint()
        val admin = "secrét 'horse\" staple"
        val network = "Test ' & ; network"
        val pass = "wifi ' \" x"
        assertEquals(R.string.feature_wifi_saved, api.saveFeatureWifi(network, pass, admin))
        assertEquals(R.string.feature_wifi_known, api.saveFeatureWifi("Known café", "", admin))
        assertEquals(R.string.feature_denied, api.saveFeatureWifi(network, pass, "wrong"))
        assertEquals(R.string.feature_wifi_failed, api.saveFeatureWifi("forbidden", pass, admin))
        val log = requireNotNull(System.getenv("ZERO_MOCK_LOG"))
        val calls = File("$log.nmcli").readText()
        assertTrue(calls.contains("[connection][add]"))
        assertTrue(calls.contains("[ssid][$network]"))
        assertTrue(calls.contains("[wifi-sec.psk][$pass]"))
        assertFalse(calls.contains("[up]"))
        val exposed = File("$log.term").readText() + File("$log.nmcli.sudo").readText()
        for (value in listOf(admin, pass, network)) {
            assertFalse(exposed.contains(value))
            assertFalse(exposed.contains(Base64.getEncoder().encodeToString(value.toByteArray())))
        }
    }
}
