package org.cardputer.zero

import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.Base64

class DeviceFeaturesTest {
    @Test fun malformedAndExternalAssetsCannotReceiveCredentials() {
        assertTrue(deviceAsset("/api/store/asset?u=https%3A%2F%2Fexample.org%2Fa+b.png"))
        for (path in listOf("//host", "https://example.org", "/\\host", "/api/../pair", "/path\n", "/%2e%2e/x", "/a#b")) {
            assertFalse(path, deviceAsset(path))
        }
    }

    @Test fun foregroundNeedsExplicitLauncherAndTerminalAppsNeverOpenById() {
        assertFalse(canLaunchDirectly(JSONObject("""{"launcher":false,"pid":5}""")))
        assertFalse(canLaunchDirectly(JSONObject()))
        assertTrue(canLaunchDirectly(JSONObject("""{"launcher":true}""")))
        assertTrue(parseApp(JSONObject("""{"name":"Shell","id":"x","terminal":true}""")).terminal)
    }

    @Test fun statusUsesSecondsOnlyWhenDischarging() {
        val battery = JSONObject("""{"capacity":"73","status":"Discharging","time_to_empty_now":"5400"}""")
        assertEquals(5400L, parseBattery(battery)?.remaining)
        assertEquals(73, parseBattery(battery)?.percent)
        assertNull(parseBattery(battery.put("status", "Full"))?.remaining)
        assertTrue(parseBattery(battery)!!.charging)
        assertNull(parseBattery(battery.put("capacity", "140")))
    }

    @Test fun catalogToleratesIncompleteMetadataButPreventsSelfUpdate() {
        val apps = parseCatalog(JSONObject("""{"apps":[{}, {"id":"a","package":"demo","permissions":{"camera":false,"audio":true},"categories":null},
          {"id":"b","package":"ZeroDesk-cp0","installed":"1","update":true}] }"""))
        assertEquals(listOf("b", "a"), apps.map { it.id })
        assertFalse(apps.first().canInstall)
        assertEquals("demo", apps.last().title)
        assertEquals(listOf("audio"), apps.last().permissions)
        assertTrue(apps.last().matches("DEM"))
        assertTrue(apps.last().canInstall)
    }

    @Test fun streamingInstallNeverRegressesAndRequiresExit() {
        val progress = mutableListOf<Float>()
        val lines = "[download] 50\ndlstatus::100:x\npmstatus:demo:80:x\nprocessing: install: demo\nstatus: demo: installed\n"
        fun read(tail: String) = readInstallation(Buffer().writeUtf8(lines + tail), "test-secret") { progress.add(it.fraction) }
        read("[exit] 0\n")
        assertEquals(1f, progress.last())
        assertTrue(progress.contains(0.2f))
        assertEquals(progress.sorted(), progress)
        assertEquals(R.string.feature_interrupted, assertThrows(FeatureFailure::class.java) { read("") }.label)
        val failure = assertThrows(FeatureFailure::class.java) { read("E: missing test-secret\n[exit] exit status 100\n") }
        assertTrue(failure.detail.contains("missing"))
        assertFalse(failure.detail.contains("test-secret"))
    }

    @Test fun installErrorsMaskPasswordsInDisplayedText() {
        val password = "sample-value"
        for (line in listOf("E: missing sample-\tvalue\n[exit] 1", "[exit] missing sample-\tvalue")) {
            val failure = assertThrows(FeatureFailure::class.java) {
                readInstallation(Buffer().writeUtf8("$line\n"), password) {}
            }
            assertEquals(R.string.feature_install_error, failure.label)
            assertTrue(failure.detail.contains("missing"))
            assertFalse(failure.detail.contains(password))
            assertFalse(failure.detail.any { it.isISOControl() })
        }
    }

    @Test fun wifiValidatesUtf8AndWpaKeys() {
        assertTrue(validWifi("š".repeat(16), ""))
        assertFalse(validWifi("š".repeat(17), ""))
        assertFalse(validWifi("x\n", "password"))
        assertFalse(validWifi("net", "1234567"))
        assertTrue(validWifi("net", "af".repeat(32)))
        assertFalse(validWifi("net", "gg".repeat(32)))
    }

    // Bash 5.1 and later turn bracketed paste off in front of the first output line.
    @Test fun wifiProtocolAcceptsTheMarkerAfterBracketedPaste() {
        val exchange = WifiExchange("network", "secret-123", "admin-secret")
        val sent = mutableListOf<String>()
        fun receive(data: String) = exchange.receive(data) { sent.add(it) }
        receive("\u001b[?2004h$ ")
        receive(sent.single().trimEnd() + "\r\n")
        assertEquals(1, sent.size)
        receive("\u001b[?2004l\rZERO-GO\r\n")
        assertEquals(2, sent.size)
    }

    @Test fun wifiProtocolWaitsForReadyAndAcceptsOnlyCompleteResults() {
        val exchange = WifiExchange("my 'network", "secret-123", "admin-secret")
        val sent = mutableListOf<String>()
        fun receive(data: String) = exchange.receive(data) { sent.add(it) }
        assertNull(receive("$ "))
        assertTrue(sent.single().contains("stty -echo"))
        receive("ZERO-GO\r\n")
        while (sent.last() != ".\n" && sent.size < 30) {
            assertTrue(sent.last().trim().length in 1..400)
            receive("ZERO-MORE\n")
        }
        assertEquals(".\n", sent.last())
        val script = Base64.getDecoder().decode(sent.drop(1).dropLast(1).joinToString("") { it.trim() }).decodeToString()
        assertTrue(script.contains("sudo -S -k"))
        assertFalse(script.contains("secret"))
        assertFalse(script.contains("connection up"))
        receive("ZERO-REA")
        assertEquals(".\n", sent.last())
        receive("DY\r\n")
        val values = sent.last().trimEnd().lines().map { Base64.getDecoder().decode(it).decodeToString() }
        assertEquals(listOf("admin-secret", "my 'network", "secret-123"), values)
        assertNull(receive("ZERO-FAILED secret-123 admin-secret"))
        assertEquals(R.string.feature_wifi_failed, receive("\r\n"))
    }
}
