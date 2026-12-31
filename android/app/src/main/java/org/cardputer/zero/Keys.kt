package org.cardputer.zero

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal fun keyMessage(code: Int, value: Int) = """{"t":"key","c":$code,"v":$value}"""

private class Stroke(val code: Int, val shift: Boolean)
private val keyboard = buildMap {
    fun row(first: Int, plain: String, shifted: String = plain.uppercase()) {
        plain.forEachIndexed { index, c ->
            put(c, Stroke(first + index, false))
            if (shifted[index] != c) put(shifted[index], Stroke(first + index, true))
        }
    }
    row(2, "1234567890-=", "!@#$%^&*()_+")
    row(16, "qwertyuiop"); row(26, "[]", "{}")
    row(30, "asdfghjkl"); row(39, ";'`", ":\"~")
    row(43, "\\", "|"); row(44, "zxcvbnm"); row(51, ",./", "<>?")
    row(15, "\t"); row(28, "\n"); row(28, "\r"); row(57, " ")
}

/** Main-thread confined. Send and release in order, never one asynchronous send per key. */
internal class Keys(
    private val scope: CoroutineScope,
    private val now: () -> Long,
    private val send: (String) -> Unit,
) {
    private class Press(val since: Long, var repeatJob: Job? = null, var release: Job? = null)
    private val pressed = mutableMapOf<Int, Press>()
    private val touched = sortedSetOf<Int>()
    private var typer: Job? = null

    fun down(code: Int, repeat: Boolean = false) {
        finish(code)
        val press = Press(now())
        pressed[code] = press
        touched += code
        send(keyMessage(code, 1))
        if (repeat) press.repeatJob = scope.launch {
            delay(400)
            while (pressed[code] === press) {
                send(keyMessage(code, 2))
                delay(110)
            }
        }
    }

    fun up(code: Int) {
        val press = pressed[code] ?: return
        press.repeatJob?.cancel()
        val left = press.since + 60 - now()
        if (left <= 0) finish(code) else if (press.release == null) {
            press.release = scope.launch {
                delay(left)
                if (pressed[code] === press) finish(code)
            }
        }
    }

    private fun finish(code: Int) {
        val press = pressed.remove(code) ?: return
        press.repeatJob?.cancel()
        press.release?.cancel()
        send(keyMessage(code, 0))
    }

    fun releaseAll() {
        typer?.cancel()
        typer = null
        pressed.keys.toList().asReversed().forEach(::finish)
    }

    fun recover() {
        // OkHttp exposes no per-message ACK. Repeat idempotent ups for touched keys
        // on every fresh connection; the set is bounded by the hardware key map.
        touched.forEach { send(keyMessage(it, 0)) }
    }

    fun type(text: String): Boolean {
        if (text.isEmpty() || text.length > 256 || text.any { it !in keyboard } || typer?.isActive == true) return false
        typer = scope.launch {
            for (char in text) {
                val stroke = keyboard.getValue(char)
                if (stroke.shift) down(42)
                down(stroke.code)
                delay(60)
                finish(stroke.code)
                if (stroke.shift) finish(42)
                delay(25)
            }
        }
        return true
    }
}

internal class Backoff {
    private var wait = 1
    fun next(): Int = wait.also { wait = (wait * 2).coerceAtMost(10) }
    fun reset() { wait = 1 }
}

internal class Pulse {
    private var activeUntil = 0L
    private var slowUntil = 0L
    fun frame(now: Long) { activeUntil = now + 250 }
    fun due(now: Long, queue: Long): Boolean {
        if (queue > 0) slowUntil = now + 3000
        return now >= slowUntil && now < activeUntil
    }
}
