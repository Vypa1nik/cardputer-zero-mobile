package org.cardputer.zero

import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.encodeUtf8
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.CharBuffer
import java.nio.charset.CodingErrorAction
import java.util.concurrent.TimeUnit

internal suspend fun <T> FeatureTransport.withTerminalSocket(block: suspend (WebSocket, ReceiveChannel<ByteString>) -> T): T {
    val frames = Channel<ByteString>(capacity = 32)
    val transport = http.newBuilder().pingInterval(10, TimeUnit.SECONDS)
        .connectTimeout(8, TimeUnit.SECONDS).retryOnConnectionFailure(false).build()
    val ws = transport.newWebSocket(request("/ws/term").build(), object : WebSocketListener() {
        override fun onMessage(webSocket: WebSocket, text: String) = onMessage(webSocket, text.encodeUtf8())
        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            if (bytes.size > 256 * 1024 || frames.trySend(bytes).isFailure) {
                frames.close(IOException())
                webSocket.cancel()
            }
        }
        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(1000, null)
            frames.close(IOException())
        }
        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            val rejected = response?.code in listOf(401, 403)
            response?.close()
            frames.close(if (rejected) FeatureFailure(R.string.feature_pair) else IOException())
        }
    })
    return try { block(ws, frames) } finally {
        frames.cancel()
        ws.cancel()
    }
}

internal fun terminalResize(cols: Int, rows: Int): String? {
    if (cols !in 1..999 || rows !in 1..999) return null
    return """{"t":"resize","cols":$cols,"rows":$rows}"""
}

// A bounded, line-oriented transcript, not a VT screen emulator. Keep decoder and escape state
// across WebSocket frame boundaries; never interpret OSC clipboard, link or title commands.
internal class TerminalOutput {
    private val decoder = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPLACE)
    private var partial = byteArrayOf()
    private val lines = ArrayDeque<String>()
    private val current = StringBuilder()
    private var previousLength = 0
    private var cursor = 0
    private val args = StringBuilder()
    private enum class State { Text, Escape, Csi, Osc, OscEscape }
    private var state = State.Text

    fun append(frame: ByteArray) {
        val data = ByteBuffer.wrap(partial + frame)
        val chars = CharBuffer.allocate(data.remaining())
        decoder.decode(data, chars, false)
        partial = ByteArray(data.remaining()).also { data.get(it) }
        chars.flip()
        while (chars.hasRemaining()) consume(chars.get())
    }

    fun text() = buildString { lines.forEach { append(it) }; append(current) }

    private fun consume(c: Char) {
        when (state) {
            State.Osc -> when (c) {
                '\u0007' -> state = State.Text
                '\u001b' -> state = State.OscEscape
            }
            State.OscEscape -> state = if (c == '\\') State.Text else State.Osc
            State.Escape -> state = when (c) {
                '[' -> { args.clear(); State.Csi }
                ']', 'P', '^', '_' -> State.Osc
                else -> State.Text
            }
            State.Csi -> if (c in '@'..'~') {
                val n = args.toString().toIntOrNull()?.coerceIn(0, 4096) ?: 1
                when (c) {
                    'J' -> if (n == 2 || n == 3) {
                        lines.clear(); current.clear(); previousLength = 0; cursor = 0
                    }
                    'K' -> if (n == 2) { current.clear(); cursor = 0 } else current.setLength(cursor)
                    'D' -> cursor = (cursor - n).coerceAtLeast(0)
                    'C' -> cursor = (cursor + n).coerceAtMost(current.length)
                    'G' -> cursor = (n - 1).coerceIn(0, current.length)
                    'H' -> cursor = 0
                }
                state = State.Text
            } else if (args.length < 48) args.append(c) else state = State.Text
            State.Text -> when (c) {
                '\u001b' -> state = State.Escape
                '\r' -> cursor = 0
                '\b' -> cursor = (cursor - 1).coerceAtLeast(0)
                '\n' -> newLine()
                '\t' -> repeat(8 - cursor % 8) { put(' ') }
                else -> if (!c.isISOControl()) put(c)
            }
        }
    }

    private fun put(c: Char) {
        if (cursor >= 4096) newLine()
        if (cursor == current.length) current.append(c) else current[cursor] = c
        cursor++
    }
    private fun newLine() {
        lines.addLast(current.append('\n').toString())
        previousLength += current.length
        current.clear()
        cursor = 0
        while (previousLength > 61440 || lines.size > 1500) previousLength -= lines.removeFirst().length
    }
}
