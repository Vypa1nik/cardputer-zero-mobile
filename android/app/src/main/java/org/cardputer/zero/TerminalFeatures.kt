package org.cardputer.zero

import android.view.KeyEvent
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.WebSocket
import okio.ByteString.Companion.encodeUtf8
import java.io.IOException

@Composable
fun TerminalPane(client: ZeroClient) = key(client) {
    val owner = LocalLifecycleOwner.current
    var live by remember { mutableStateOf<WebSocket?>(null) }
    var failure by remember { mutableStateOf<FeatureFailure?>(null) }
    var waiting by remember { mutableIntStateOf(0) }
    var retry by remember { mutableIntStateOf(0) }
    var transcript by remember { mutableStateOf("") }
    var resize by remember { mutableStateOf<String?>(null) }
    val scroll = rememberScrollState()
    val style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)
    val measurer = rememberTextMeasurer()
    val cell = remember(style, measurer) { measurer.measure("M", style).size }
    val newShell = stringResource(R.string.feature_new_shell)

    LaunchedEffect(owner, retry) {
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            var backoff = 1
            failure = null
            while (isActive) {
                waiting = 0
                try {
                    client.features.withTerminalSocket { socket, frames ->
                        resize?.let { socket.send(it) }
                        val first = withTimeoutOrNull(8_000) { frames.receive() } ?: throw IOException()
                        val output = TerminalOutput()
                        if (transcript.isNotEmpty()) output.append("— $newShell —\r\n".toByteArray())
                        output.append(first.toByteArray())
                        transcript = output.text()
                        live = socket
                        backoff = 1
                        while (isActive) {
                            output.append(frames.receive().toByteArray())
                            repeat(8) { frames.tryReceive().getOrNull()?.let { output.append(it.toByteArray()) } }
                            transcript = output.text()
                        }
                    }
                } catch (e: CancellationException) { throw e }
                catch (e: FeatureFailure) { failure = e; break }
                catch (_: IOException) { /* Reconnect with a new shell, never replay old input. */ }
                finally { live = null }
                for (left in backoff downTo 1) { waiting = left; delay(1_000) }
                backoff = (backoff * 2).coerceAtMost(30)
            }
        }
    }
    LaunchedEffect(resize, live) { resize?.let { live?.send(it) } }
    LaunchedEffect(transcript) { scroll.scrollTo(scroll.maxValue) }
    fun send(text: String) {
        val socket = live ?: return
        if (!socket.send(text.encodeUtf8())) socket.cancel()
    }

    Column(Modifier.fillMaxSize().imePadding().padding(horizontal = 12.dp)) {
        val error = failure
        when {
            error != null -> FeatureNotice(error.label, retry = { retry++ })
            waiting > 0 -> Text(stringResource(R.string.feature_reconnecting, waiting))
            live == null -> Text(stringResource(R.string.feature_connecting))
        }
        Box(Modifier.weight(1f).fillMaxWidth().onSizeChanged { size ->
            resize = terminalResize(size.width / cell.width.coerceAtLeast(1), size.height / cell.height.coerceAtLeast(1))
        }.verticalScroll(scroll)) {
            SelectionContainer { Text(transcript, style = style) }
        }
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            listOf(R.string.feature_ctrl_c to "\u0003", R.string.feature_ctrl_d to "\u0004",
                R.string.feature_escape to "\u001b", R.string.feature_tab to "\t", R.string.feature_backspace to "\u007f",
                R.string.feature_left to "\u001b[D", R.string.feature_up to "\u001b[A",
                R.string.feature_down to "\u001b[B", R.string.feature_right to "\u001b[C").forEach { (label, sequence) ->
                TextButton(onClick = { send(sequence) }, enabled = live != null) { Text(stringResource(label)) }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            // PTY handles local echo. Never store typed bytes, including responses to password prompts.
            OutlinedTextField(value = "", onValueChange = { input ->
                if (input.length <= 4096 && input.none { it.isISOControl() }) send(input)
            }, modifier = Modifier.weight(1f).onPreviewKeyEvent {
                val event = it.nativeKeyEvent
                if (event.action != KeyEvent.ACTION_DOWN) return@onPreviewKeyEvent false
                val sequence = when (event.keyCode) {
                    KeyEvent.KEYCODE_DEL -> "\u007f"
                    KeyEvent.KEYCODE_ENTER -> "\r"
                    KeyEvent.KEYCODE_DPAD_UP -> "\u001b[A"
                    KeyEvent.KEYCODE_DPAD_DOWN -> "\u001b[B"
                    KeyEvent.KEYCODE_DPAD_RIGHT -> "\u001b[C"
                    KeyEvent.KEYCODE_DPAD_LEFT -> "\u001b[D"
                    KeyEvent.KEYCODE_ESCAPE -> "\u001b"
                    in KeyEvent.KEYCODE_A..KeyEvent.KEYCODE_Z -> if (event.isCtrlPressed)
                        (event.keyCode - KeyEvent.KEYCODE_A + 1).toChar().toString() else null
                    else -> null
                } ?: return@onPreviewKeyEvent false
                send(sequence)
                true
            }, enabled = live != null, singleLine = true, label = { Text(stringResource(R.string.feature_input)) },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = ImeAction.Send),
                keyboardActions = KeyboardActions(onSend = { send("\r") }), visualTransformation = PasswordVisualTransformation())
            TextButton(onClick = { send("\r") }, enabled = live != null) { Text(stringResource(R.string.feature_enter)) }
        }
    }
}
