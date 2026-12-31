package org.cardputer.zero

/** Snapshots never share mutable storage with a later band, even if rendering is behind. */
internal class Frame(val width: Int, val height: Int, val pixels: IntArray, val black: Boolean)

/** One per WebSocket reader. Never conflate messages before reconstructing all the rows. */
internal class FrameDecoder {
    private var previous: Frame? = null
    private var lit = 0

    fun apply(bytes: ByteArray): Frame {
        require(bytes.size in 10..MAX_BYTES && bytes[0].toInt() == 2)
        fun word(i: Int) = (bytes[i].toInt() and 255) or ((bytes[i + 1].toInt() and 255) shl 8)
        val width = word(1)
        val height = word(3)
        val row = word(5)
        val count = word(7)
        require(width in 1..4096 && height in 1..4096 && width * height <= (MAX_BYTES - 10) / 2)
        require(count > 0 && row + count <= height && bytes.size == 10 + count * width * 2)
        val base = previous
        val full = count == height
        val out = if (full) {
            lit = 0
            IntArray(width * height)
        } else {
            require(base != null && base.width == width && base.height == height)
            base.pixels.copyOf()
        }
        var dst = row * width
        for (src in 10 until bytes.size step 2) {
            val rgb = word(src)
            if (!full && out[dst] != BLACK) lit--
            if (rgb != 0) lit++
            val r = rgb shr 11
            val g = (rgb shr 5) and 63
            val b = rgb and 31
            out[dst++] = BLACK or (((r shl 3) or (r shr 2)) shl 16) or
                (((g shl 2) or (g shr 4)) shl 8) or (b shl 3) or (b shr 2)
        }
        return Frame(width, height, out, lit == 0).also { previous = it }
    }

    companion object {
        const val MAX_BYTES = 1 shl 20
        private const val BLACK = -16777216
    }
}
