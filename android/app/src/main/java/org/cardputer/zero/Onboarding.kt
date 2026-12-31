package org.cardputer.zero

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun Onboarding(state: SetupState, change: (String) -> Unit, connect: () -> Unit, cancel: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    val focus = LocalFocusManager.current
    val ready = ZeroAddress.parse(state.address) != null
    var invalid by remember(state.address) { mutableStateOf(false) }
    val submit = { if (!ready) invalid = true else { focus.clearFocus(); connect() } }
    Box(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.Center) {
        if (state.step == Step.SAVE) {
            CircularProgressIndicator()
            return@Box
        }
        Column(Modifier.widthIn(max = 520.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Image(painterResource(R.mipmap.ic_launcher), null, Modifier.size(52.dp).clip(RoundedCornerShape(13.dp)))
                Text(stringResource(R.string.app_name), style = type.titleMedium, color = colors.primary)
            }
            if (state.step == Step.ADDRESS) {
                Text(stringResource(R.string.setup_heading), Modifier.semantics { heading() },
                    style = type.headlineLarge, fontWeight = FontWeight.Bold)
                Instruction(1, R.string.setup_network)
                Instruction(2, R.string.setup_ip)
                OutlinedTextField(state.address, change, Modifier.fillMaxWidth(), singleLine = true,
                    isError = invalid, label = { Text(stringResource(R.string.setup_address)) },
                    textStyle = type.bodyLarge.copy(fontFamily = FontFamily.Monospace),
                    supportingText = { Text(stringResource(if (invalid) R.string.setup_invalid else R.string.setup_port)) },
                    shape = RoundedCornerShape(14.dp),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false,
                        imeAction = ImeAction.Go), keyboardActions = KeyboardActions(onGo = { submit() }))
                state.error?.let {
                    Text(stringResource(it.label()), Modifier.semantics { liveRegion = LiveRegionMode.Polite }, color = colors.error)
                }
                Button(submit, Modifier.fillMaxWidth().heightIn(min = 54.dp), enabled = state.address.isNotEmpty(),
                    shape = RoundedCornerShape(14.dp)) {
                    Text(stringResource(R.string.setup_action), style = type.titleMedium)
                }
                Text(stringResource(R.string.setup_note), style = type.bodySmall, color = colors.onSurfaceVariant)
            } else {
                if (state.step == Step.PAIR) {
                    Text(stringResource(R.string.setup_wait), style = type.headlineLarge, fontWeight = FontWeight.Bold)
                    Text(stringResource(if (state.confirm == Confirm.ENTER) R.string.setup_enter else R.string.setup_compare))
                    Surface(shape = RoundedCornerShape(18.dp), color = colors.surfaceVariant, modifier = Modifier.fillMaxWidth()) {
                        Box(Modifier.padding(16.dp), contentAlignment = Alignment.Center) {
                            Text(state.code, Modifier.clearAndSetSemantics { contentDescription = state.code.toList().joinToString(" ") },
                                fontFamily = FontFamily.Monospace, color = colors.primary,
                                fontSize = 52.sp, letterSpacing = 4.sp)
                        }
                    }
                    Text(stringResource(R.string.setup_remaining, state.remaining))
                } else {
                    Text(stringResource(when (state.step) {
                        Step.CANCEL -> R.string.setup_cancelling
                        Step.VERIFY -> R.string.setup_verifying
                        else -> R.string.setup_check
                    }))
                }
                LinearProgressIndicator(Modifier.fillMaxWidth())
                if (state.step == Step.PROBE || state.step == Step.PAIR) {
                    OutlinedButton(cancel, Modifier.fillMaxWidth()) { Text(stringResource(R.string.setup_cancel)) }
                }
            }
        }
    }
}

@Composable
private fun Instruction(number: Int, text: Int) {
    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(Modifier.size(28.dp).background(MaterialTheme.colorScheme.secondaryContainer, CircleShape),
            contentAlignment = Alignment.Center) {
            Text(number.toString(), color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
        }
        Text(stringResource(text), style = MaterialTheme.typography.bodyLarge)
    }
}

private fun PairError.label() = when (this) {
    PairError.NETWORK -> R.string.setup_network_error
    PairError.PROTOCOL -> R.string.setup_protocol
    PairError.EXPIRED -> R.string.setup_expired
    PairError.UNAVAILABLE -> R.string.setup_unavailable
    PairError.DENIED -> R.string.setup_denied
    PairError.BUSY -> R.string.setup_busy
    PairError.NO_SESSION -> R.string.setup_missing
    PairError.UNAUTHORIZED -> R.string.remote_unauthorized
    PairError.STORAGE -> R.string.setup_storage
}
