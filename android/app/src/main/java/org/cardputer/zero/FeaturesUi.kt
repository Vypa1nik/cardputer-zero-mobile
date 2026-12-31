package org.cardputer.zero

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext

internal class FeatureLoad<T> {
    var data by mutableStateOf<T?>(null)
    var failure by mutableStateOf<FeatureFailure?>(null)
    var loading by mutableStateOf(true)
    var request by mutableIntStateOf(0)
    fun refresh() { request++ }
}

@Composable
internal fun <T> featureLoad(key: Any, poll: Long = 0, load: suspend (Boolean) -> T): FeatureLoad<T> {
    val owner = LocalLifecycleOwner.current
    val state = remember(key) { FeatureLoad<T>() }
    val currentLoad by rememberUpdatedState(load)
    LaunchedEffect(owner, state, state.request) {
        var refresh = state.request > 0
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            do {
                state.loading = true
                try {
                    state.data = currentLoad(refresh)
                    state.failure = null
                } catch (e: CancellationException) { throw e }
                catch (e: Exception) { state.failure = e.featureFailure() }
                finally { state.loading = false }
                refresh = false
                if (poll <= 0) break
                delay(poll)
            } while (isActive)
        }
    }
    return state
}

@Composable
internal fun FeatureNotice(label: Int, detail: String = "", error: Boolean = true, retry: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        val text = stringResource(label) + if (detail.isBlank()) "" else "\n$detail"
        Text(text, Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
            color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)
        if (retry != null) TextButton(onClick = retry) { Text(stringResource(R.string.feature_retry)) }
    }
}

@Composable
internal fun FeatureLoading(state: FeatureLoad<*>) {
    if (state.loading && state.data == null) LinearProgressIndicator(Modifier.fillMaxWidth().padding(vertical = 8.dp))
    state.failure?.let { FeatureNotice(it.label, it.detail, retry = state::refresh) }
}

@Composable
internal fun FeatureSearch(value: String, onChange: (String) -> Unit, loading: Boolean, refresh: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        OutlinedTextField(value, onChange, Modifier.weight(1f), singleLine = true,
            label = { Text(stringResource(R.string.feature_search)) })
        TextButton(refresh, enabled = !loading) { Text(stringResource(R.string.feature_refresh)) }
    }
}

@Composable
internal fun FeaturePassword(password: String, label: Int, enabled: Boolean = true, change: (String) -> Unit) {
    OutlinedTextField(password, { if (it.toByteArray().size <= 256 && it.none(Char::isISOControl)) change(it) },
        Modifier.fillMaxWidth(), enabled = enabled, label = { Text(stringResource(label)) }, singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
        visualTransformation = PasswordVisualTransformation())
}

@Composable
internal fun FeatureArtwork(client: ZeroClient, path: String, title: String, screenshot: Boolean = false) {
    key(client, path) {
        val bitmap by produceState<ImageBitmap?>(null) {
            if (!deviceAsset(path)) return@produceState
            try {
                val bytes = client.features.featureImage(path)
                value = withContext(Dispatchers.Default) {
                    val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
                    if (opts.outWidth !in 1..8192 || opts.outHeight !in 1..8192) return@withContext null
                    opts.inJustDecodeBounds = false
                    opts.inSampleSize = 1
                    val limit = if (screenshot) 1024 else 192
                    while (maxOf(opts.outWidth, opts.outHeight) / opts.inSampleSize > limit) opts.inSampleSize *= 2
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)?.asImageBitmap()
                }
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { /* Artwork is optional. */ }
        }
        val image = bitmap
        val size = if (screenshot) Modifier.width(240.dp).height(144.dp) else Modifier.size(48.dp)
        if (image != null) Image(image, if (screenshot) stringResource(R.string.feature_screenshot, title) else null, size)
        else if (screenshot) Spacer(size)
        else Surface(size, shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.secondaryContainer) {
            Box(contentAlignment = Alignment.Center) { Text(title.take(1).uppercase(), style = MaterialTheme.typography.titleLarge) }
        }
    }
}
