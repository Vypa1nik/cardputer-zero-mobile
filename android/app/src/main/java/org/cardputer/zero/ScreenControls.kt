package org.cardputer.zero

import android.graphics.Bitmap
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Backspace
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay

/** Pure UI entry point. The lifecycle and socket stay in LivePane. */
@Composable
internal fun ScreenControls(
    state: ScreenState,
    down: (Int, Boolean) -> Unit,
    up: (Int) -> Unit,
    type: (String) -> Boolean,
    retry: () -> Unit,
    forget: () -> Unit,
) {
    val live = state.phase == Phase.LIVE
    var keyboard by remember(live) { mutableStateOf(false) }
    val controls = @Composable {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.tab_screen), style = MaterialTheme.typography.headlineSmall,
                    fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                if (live) {
                    Box(Modifier.size(8.dp).background(liveIndicator, CircleShape))
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(R.string.remote_live), style = MaterialTheme.typography.labelLarge)
                    Spacer(Modifier.width(10.dp))
                }
                IconButton(onClick = { keyboard = true }, enabled = live) {
                    Icon(Icons.Outlined.Keyboard, stringResource(R.string.remote_keyboard))
                }
            }
            Pad(live, down, up)
            Text(stringResource(R.string.remote_hold), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        if (maxWidth >= 600.dp && maxWidth > maxHeight) {
            Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(20.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { Display(state, retry, forget) }
                Box(Modifier.width(248.dp).verticalScroll(rememberScrollState()).padding(vertical = 8.dp)) { controls() }
            }
        } else {
            Column(Modifier.widthIn(max = 640.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Display(state, retry, forget)
                Box(Modifier.widthIn(max = 380.dp)) { controls() }
            }
        }
    }
    if (keyboard) KeyboardDialog(type) { keyboard = false }
}

@Composable
private fun Display(state: ScreenState, retry: () -> Unit, forget: () -> Unit) {
    val frame = state.frame
    var hint by remember { mutableStateOf(false) }
    LaunchedEffect(frame?.black) {
        hint = false
        if (frame?.black == true) { delay(2500); hint = true }
    }
    val shape = RoundedCornerShape(14.dp)
    Box(Modifier.fillMaxWidth().aspectRatio(320f / 170f).clip(shape).background(displayBackground)
        .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape), contentAlignment = Alignment.Center) {
        if (state.phase == Phase.LIVE && frame != null) {
            val image = remember(frame) {
                Bitmap.createBitmap(frame.pixels, frame.width, frame.height, Bitmap.Config.ARGB_8888).asImageBitmap()
            }
            Image(image, stringResource(R.string.remote_pixels), Modifier.fillMaxSize(),
                contentScale = ContentScale.Fit, filterQuality = FilterQuality.None)
            if (hint && frame.black) Text(stringResource(R.string.remote_sleep), Modifier.padding(12.dp))
        } else {
            Column(Modifier.verticalScroll(rememberScrollState()).padding(12.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                when (state.phase) {
                    Phase.UNAUTHORIZED -> {
                        Text(stringResource(R.string.remote_unauthorized))
                        Button(forget) { Text(stringResource(R.string.remote_again)) }
                    }
                    Phase.RETRY -> {
                        Text(stringResource(R.string.remote_retry, state.seconds))
                        OutlinedButton(retry) { Text(stringResource(R.string.remote_now)) }
                    }
                    else -> {
                        CircularProgressIndicator(Modifier.size(26.dp), strokeWidth = 3.dp)
                        Text(stringResource(if (state.phase == Phase.NO_SIGNAL) R.string.remote_signal else R.string.remote_connecting))
                    }
                }
            }
        }
    }
}

private enum class RemoteKey(val code: Int, val title: Int, val icon: ImageVector? = null, val repeats: Boolean = false) {
    ESC(1, R.string.remote_esc),
    UP(103, R.string.remote_up, Icons.Outlined.KeyboardArrowUp, true),
    BACK(14, R.string.remote_backspace, Icons.AutoMirrored.Outlined.Backspace, true),
    LEFT(105, R.string.remote_left, Icons.AutoMirrored.Outlined.KeyboardArrowLeft, true),
    ENTER(28, R.string.remote_ok),
    RIGHT(106, R.string.remote_right, Icons.AutoMirrored.Outlined.KeyboardArrowRight, true),
    TAB(15, R.string.remote_tab),
    DOWN(108, R.string.remote_down, Icons.Outlined.KeyboardArrowDown, true),
    SPACE(57, R.string.remote_space, Icons.Outlined.SpaceBar),
}

@Composable
private fun Pad(live: Boolean, down: (Int, Boolean) -> Unit, up: (Int) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
        RemoteKey.entries.chunked(3).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                row.forEach { key -> HoldKey(key, live, down, up, Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun HoldKey(key: RemoteKey, live: Boolean, down: (Int, Boolean) -> Unit, up: (Int) -> Unit, modifier: Modifier) {
    val name = stringResource(key.title)
    var held by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    val prominent = key == RemoteKey.ENTER || held
    val background = when {
        !live -> colors.surface
        prominent -> colors.primary
        key.repeats && key != RemoteKey.BACK -> colors.surfaceVariant
        else -> colors.surfaceContainer
    }
    val foreground = if (!live) colors.outline else if (prominent) colors.onPrimary else colors.onSurface
    fun press() = down(key.code, key.repeats)
    Box(modifier.heightIn(min = 60.dp).clip(RoundedCornerShape(14.dp)).background(background)
        .semantics(mergeDescendants = true) {
            role = Role.Button
            if (!live) disabled() else onClick { press(); up(key.code); true }
        }
        .pointerInput(key, live) {
            if (live) detectTapGestures(onPress = {
                held = true
                press()
                try { tryAwaitRelease() } finally { held = false; up(key.code) }
            })
        }.padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
        if (key.icon != null) Icon(key.icon, name, Modifier.size(28.dp), tint = foreground)
        else Text(name, color = foreground, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun KeyboardDialog(type: (String) -> Boolean, close: () -> Unit) {
    var draft by remember { mutableStateOf("") }
    var error by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = close, title = { Text(stringResource(R.string.remote_keyboard)) },
        text = {
            OutlinedTextField(draft, { if (it.length <= 256) draft = it; error = false },
                label = { Text(stringResource(R.string.remote_text)) }, maxLines = 4, isError = error,
                supportingText = { Text(stringResource(R.string.remote_ascii)) },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false))
        },
        dismissButton = { TextButton(close) { Text(stringResource(R.string.setup_cancel)) } },
        confirmButton = { Button({ if (type(draft)) close() else error = true }, enabled = draft.isNotEmpty()) {
            Text(stringResource(R.string.remote_send))
        } })
}
