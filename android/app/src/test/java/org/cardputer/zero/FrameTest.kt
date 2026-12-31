package org.cardputer.zero

import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.*
import org.junit.Test

class FrameTest {
    private val frames = FrameDecoder()
    private fun band(w: Int, h: Int, y: Int, n: Int, vararg colors: Int): ByteArray =
        ByteBuffer.allocate(10 + colors.size * 2).order(ByteOrder.LITTLE_ENDIAN).apply {
            put(2); putShort(w.toShort()); putShort(h.toShort()); putShort(y.toShort()); putShort(n.toShort())
            put(0); colors.forEach { putShort(it.toShort()) }
        }.array()

    @Test fun rgbAndImmutableSnapshots() {
        val first = frames.apply(band(2, 2, 0, 2, 0xf800, 0x07e0, 0x001f, 0xffff))
        val next = frames.apply(band(2, 2, 1, 1, 0, 0))
        assertArrayEquals(intArrayOf(-65536, -16711936, -16776961, -1), first.pixels)
        assertFalse(next.black)
        assertTrue(frames.apply(band(2, 2, 0, 1, 0, 0)).black)
        assertFalse(frames.apply(band(1, 1, 0, 1, 1)).black)
    }

    @Test fun validateBeforeAllocationOrMutation() {
        val row = band(1, 2, 0, 1, 1)
        val full = band(1, 2, 0, 2, 0, 0)
        assertThrows(IllegalArgumentException::class.java) { frames.apply(row) }
        frames.apply(full)
        for (invalid in listOf(ByteArray(9), full.clone().apply { set(0, 1) }, full + 1.toByte(),
            full.copyOf(12), band(0, 0, 0, 0), band(1, 2, 2, 1, 1), band(1, 2, 0, 0),
            band(1, 3, 0, 1, 1), band(1, 65535, 0, 1, 0), band(65535, 65535, 0, 65535))) {
            assertThrows(IllegalArgumentException::class.java) { frames.apply(invalid) }
        }
        assertFalse(frames.apply(row).black)
    }
}
