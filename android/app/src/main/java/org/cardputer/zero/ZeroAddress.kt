package org.cardputer.zero

/** Only canonical numeric Tailscale IPv4. No resolver, alternate spelling or implicit host. */
class ZeroAddress private constructor(val host: String, val port: Int) {
    val text = "$host:$port"

    companion object {
        fun parse(input: String): ZeroAddress? {
            if (input.length !in 10..21) return null
            fun decimal(s: String) = s.toIntOrNull()?.takeIf { it.toString() == s }
            val host = input.substringBefore(':')
            val parts = host.split('.')
            if (parts.size != 4 || parts[0] != "100") return null
            val octets = parts.map { decimal(it)?.takeIf { n -> n in 0..255 } ?: return null }
            if (octets[1] !in 64..127) return null
            val port = decimal(input.substringAfter(':', "8686")) ?: return null
            return if (port in 1..65535) ZeroAddress(host, port) else null
        }
    }
}
