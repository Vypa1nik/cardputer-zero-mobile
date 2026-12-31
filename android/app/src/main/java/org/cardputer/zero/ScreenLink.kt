package org.cardputer.zero

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.*
import okio.ByteString

internal enum class Phase { IDLE, CONNECTING, NO_SIGNAL, LIVE, RETRY, UNAUTHORIZED }
internal class ScreenState(val phase: Phase, val frame: Frame? = null, val seconds: Int = 0)

/** Each socket owns its decoder and channel. Stale callbacks cannot publish into a later run. */
private class Viewer(http: OkHttpClient, request: Request) : WebSocketListener() {
    private val decoder = FrameDecoder()
    private val frames = Channel<Frame>(Channel.CONFLATED)
    private var ready = false
    val socket = http.newWebSocket(request, this)

    override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
        try {
            require(bytes.size <= FrameDecoder.MAX_BYTES)
            frames.trySend(decoder.apply(bytes.toByteArray()))
        } catch (_: IllegalArgumentException) {
            frames.close(IOException())
        }
    }

    override fun onMessage(webSocket: WebSocket, text: String) {
        // ZeroDesk uses a text frame to reject input. Stop repeating the rejected key.
        frames.close(IOException())
    }
    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
        frames.close(if (response?.code == 401) PairFailure(PairError.UNAUTHORIZED) else IOException())
    }
    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { frames.close(IOException()) }
    override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { frames.close(IOException()) }

    suspend fun receive() = frames.receive()
    suspend fun first(): Frame {
        val frame = withTimeoutOrNull(8500) { receive() } ?: throw IOException()
        ready = true
        return frame
    }

    fun close() {
        frames.cancel()
        // A queued close frame cannot interrupt a stalled HTTP upgrade. Once live,
        // close gracefully so all pending key-up messages are flushed first.
        if (ready) socket.close(1000, null) else socket.cancel()
    }
}

internal class ScreenLink(
    scope: CoroutineScope, client: ZeroClient, http: OkHttpClient = client.http,
) {
    val state = MutableStateFlow(ScreenState(Phase.IDLE))
    private val transport = http.newBuilder().pingInterval(10, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.SECONDS).build()
    private val request = client.request("/ws/screen").build()
    private val lock = Mutex()
    private val retry = Backoff()
    private var socket: WebSocket? = null
    private fun now() = System.nanoTime() / 1_000_000L
    private val keys = Keys(scope, ::now) { message ->
        socket?.let { if (!it.send(message)) it.cancel() }
    }
    fun down(code: Int, repeat: Boolean = false) { if (socket != null) keys.down(code, repeat) }
    fun up(code: Int) = keys.up(code)
    fun release() = keys.releaseAll()
    fun type(text: String) = socket != null && keys.type(text)

    suspend fun run() = lock.withLock {
        retry.reset()
        try {
            while (currentCoroutineContext().isActive) {
                state.value = ScreenState(Phase.CONNECTING)
                try {
                    stream()
                } catch (_: PairFailure) {
                    state.value = ScreenState(Phase.UNAUTHORIZED)
                    awaitCancellation()
                } catch (_: IOException) {
                    for (left in retry.next() downTo 1) {
                        state.value = ScreenState(Phase.RETRY, seconds = left)
                        delay(1000)
                    }
                }
            }
        } finally {
            state.value = ScreenState(Phase.IDLE)
        }
    }

    private suspend fun stream(): Unit = coroutineScope {
        val signal = launch {
            delay(2500)
            state.value = ScreenState(Phase.NO_SIGNAL)
        }
        // 0.4.2 can replay a stale sequence to the first viewer after idle. Keep a
        // second subscription overlapping until its own *full* frame is decoded.
        val wake = Viewer(transport, request)
        var main: Viewer? = null
        var boost: Job? = null
        try {
            wake.first()
            delay(250)
            val viewer = Viewer(transport, request)
            main = viewer
            var frame = viewer.first()
            signal.cancel()
            wake.close()
            retry.reset()
            socket = viewer.socket
            keys.recover()
            val pulse = Pulse()
            boost = launch {
                while (isActive) {
                    delay(30)
                    if (pulse.due(now(), viewer.socket.queueSize())) viewer.socket.send(keyMessage(766, 0))
                }
            }
            while (isActive) {
                state.value = ScreenState(Phase.LIVE, frame)
                val next = viewer.receive()
                if (!next.black && !frame.pixels.contentEquals(next.pixels)) pulse.frame(now())
                frame = next
            }
        } finally {
            signal.cancel()
            boost?.cancel()
            release()
            socket = null
            main?.close()
            wake.close()
        }
    }
}
