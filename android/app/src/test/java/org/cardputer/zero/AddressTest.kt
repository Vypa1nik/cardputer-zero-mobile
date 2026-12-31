package org.cardputer.zero

import org.junit.Assert.*
import org.junit.Test

class AddressTest {
    @Test fun canonicalRangeAndDefaultPort() {
        assertEquals("100.64.0.0:8686", ZeroAddress.parse("100.64.0.0")?.text)
        assertEquals("100.127.255.255:65535", ZeroAddress.parse("100.127.255.255:65535")?.text)
        assertEquals("100.80.1.1:1", ZeroAddress.parse("100.80.1.1:1")?.text)
    }

    @Test fun rejectsAlternateRepresentationsAndOtherNetworks() {
        for (input in listOf("", "100.63.255.255", "100.128.0.0", "101.64.0.0", "100.64.0.256",
            "100.64.0.00", "100.064.0.1", "100.64.0.1:0", "100.64.0.1:65536", "100.64.0.1:",
            "100.64.0.1:+1", "100.64.0.1:01", "100.64.0.1:١", "100.64.0.1.", "100.64.1",
            "100.64.0.1@other", "http://100.64.0.1", "100.64.0.1/", "100.64.0.1\\other",
            "100.64.0.1\n", "100.64.0.1#x", "localhost", "127.0.0.1", "[::1]")) {
            assertNull(input, ZeroAddress.parse(input))
        }
    }
}
