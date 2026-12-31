package org.cardputer.zero

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class TerminalFeaturesTest {
    @Test fun resizeIsTextAndBounded() {
        assertNull(terminalResize(0, 40))
        assertNull(terminalResize(80, 1000))
        val size = JSONObject(terminalResize(100, 25)!!)
        assertEquals("resize", size.getString("t"))
        assertEquals(100, size.getInt("cols"))
        assertEquals(25, size.getInt("rows"))
    }

    @Test fun terminalKeepsSplitUtf8AndStripsControlSequences() {
        val output = TerminalOutput()
        for (b in "\u001b]0;title\u0007\u001b[32mcafé\u001b[0m\r\nabc\r12\u001b[K".encodeToByteArray()) {
            output.append(byteArrayOf(b))
        }
        assertEquals("café\n12", output.text())
        output.append("\u001b[2J\u001b[Hnew".encodeToByteArray())
        assertEquals("new", output.text())
    }

    @Test fun boundedScrollbackAndCursorRewrites() {
        val output = TerminalOutput()
        output.append(("old\n".repeat(30000) + "test\b!\r\n").encodeToByteArray())
        assertTrue(output.text().length <= 65536)
        assertTrue(output.text().endsWith("tes!\n"))
    }
}
