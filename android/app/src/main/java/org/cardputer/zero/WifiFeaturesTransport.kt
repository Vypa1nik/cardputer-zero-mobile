package org.cardputer.zero

import kotlinx.coroutines.withTimeoutOrNull
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONArray
import java.io.IOException
import java.util.Base64

internal data class NearbyNetwork(val ssid: String, val signal: Int, val security: String, val connected: Boolean, val known: Boolean)

internal suspend fun FeatureTransport.featureNetworks(): List<NearbyNetwork> {
    val data = featureJson("/api/wifi/networks") as JSONArray
    return (0 until data.length()).mapNotNull { i ->
        val row = data.getJSONObject(i)
        val ssid = row.field("ssid").ifEmpty { return@mapNotNull null }
        NearbyNetwork(ssid, row.optInt("signal").coerceIn(0, 100), row.field("security"),
            row.get("in_use") as Boolean, row.get("known") as Boolean)
    }
}

private fun safeLine(value: String) = value.none { it.isISOControl() }
internal fun validWifi(ssid: String, password: String): Boolean {
    if (ssid.toByteArray().size !in 1..32 || !safeLine(ssid) || !safeLine(password)) return false
    return password.isEmpty() || password.toByteArray().size in 8..63 || password.matches(Regex("[0-9a-fA-F]{64}"))
}
private fun encoded(value: String) = Base64.getEncoder().encodeToString(value.toByteArray())

// Only the fixed script is sent to sh. All three values are read separately from the PTY,
// with echo disabled, and passed to sudo over stdin, never as part of the sudo command.
private val wifiLoader = """ sh -c 'stty -echo || exit; printf "ZERO-%s\n" GO; a=; while IFS= read -r l && [ "${'$'}l" != . ]; do a=${'$'}a${'$'}l; printf "ZERO-%s\n" MORE; done; sh -c "$(printf %s "${'$'}a" | base64 -d)"'; exit""" + "\n"

private val wifiParts = encoded("""
    stty -echo || exit
    printf "ZERO-%s\n" READY
    IFS= read -r w && IFS= read -r s && IFS= read -r p || exit
    w=$(printf %s "${'$'}w" | base64 -d)
    if printf "%s\n" "${'$'}w" | sudo -S -k -p "" true >/dev/null 2>&1; then
      printf "%s\nZERO-DATA\n%s\n%s\n" "${'$'}w" "${'$'}s" "${'$'}p" | sudo -S -k -p "" sh -c '
        IFS= read -r m
        [ "${'$'}m" = ZERO-DATA ] || IFS= read -r m
        [ "${'$'}m" = ZERO-DATA ] || exit 1
        IFS= read -r s && IFS= read -r p || exit 1
        s=$(printf %s "${'$'}s" | base64 -d); p=$(printf %s "${'$'}p" | base64 -d)
        if nmcli connection show id "${'$'}s" >/dev/null 2>&1; then printf "ZERO-%s\n" KNOWN; exit; fi
        if [ -n "${'$'}p" ]; then set -- wifi-sec.key-mgmt wpa-psk wifi-sec.psk "${'$'}p"; else set --; fi
        if nmcli connection add type wifi ifname "*" con-name "${'$'}s" ssid "${'$'}s" "$@" >/dev/null 2>&1; then printf "ZERO-%s\n" SAVED
        else printf "ZERO-%s\n" FAILED; fi
      ' 2>/dev/null || printf "ZERO-%s\n" FAILED
    else printf "ZERO-%s\n" DENIED; fi
    stty echo
""".trimIndent()).chunked(400)

internal class WifiExchange(ssid: String, password: String, admin: String) {
    init {
        require(validWifi(ssid, password) && admin.isNotEmpty() && safeLine(admin) && admin.toByteArray().size <= 256)
    }
    private var input = listOf(admin, ssid, password).joinToString("") { encoded(it) + "\n" }
    private var expected = ""
    private var part = 0
    private var buffer = ""

    // Ignore echoes and partial lines. Never include PTY output, even on failure, in UI or logs.
    fun receive(text: String, send: (String) -> Unit): Int? {
        if (text.isEmpty()) return null
        if (expected.isEmpty()) {
            expected = "ZERO-GO"
            send(wifiLoader)
            return null
        }
        buffer += text
        if (buffer.length > 8192) throw FeatureFailure(R.string.feature_wifi_failed)
        while ('\n' in buffer) {
            // Bash 5.1 and later write "ESC[?2004l CR" in front of the first output line.
            val line = buffer.substringBefore('\n').removeSuffix("\r").substringAfterLast('\r')
            buffer = buffer.substringAfter('\n')
            if (expected == "result") {
                when {
                    line == "ZERO-SAVED" -> return R.string.feature_wifi_saved
                    line == "ZERO-KNOWN" -> return R.string.feature_wifi_known
                    line == "ZERO-DENIED" -> return R.string.feature_denied
                    line.startsWith("ZERO-FAILED") -> return R.string.feature_wifi_failed
                }
            } else if (line == expected) {
                buffer = ""
                when {
                    expected == "ZERO-READY" -> {
                        expected = "result"
                        send(input)
                        input = ""
                    }
                    part < wifiParts.size -> {
                        expected = "ZERO-MORE"
                        send(wifiParts[part++] + "\n")
                    }
                    else -> {
                        expected = "ZERO-READY"
                        send(".\n")
                    }
                }
                break
            }
        }
        return null
    }
}

internal suspend fun FeatureTransport.saveFeatureWifi(ssid: String, password: String, admin: String): Int {
    val exchange = WifiExchange(ssid, password, admin)
    return withTimeoutOrNull(30_000) {
        withTerminalSocket { socket, frames ->
            var result: Int? = null
            while (result == null) {
                result = exchange.receive(frames.receive().utf8()) {
                    if (!socket.send(it.encodeUtf8())) throw IOException()
                }
            }
            result
        }
    } ?: R.string.feature_wifi_failed
}
