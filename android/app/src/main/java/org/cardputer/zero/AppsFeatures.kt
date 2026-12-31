package org.cardputer.zero

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
fun AppsPane(client: ZeroClient, showScreen: () -> Unit) = key(client) {
    val apps = featureLoad(client) { client.features.featureApps() }
    val scope = rememberCoroutineScope()
    val navigate by rememberUpdatedState(showScreen)
    var query by remember { mutableStateOf("") }
    var pending by remember { mutableStateOf<LaunchApp?>(null) }
    var busy by remember { mutableStateOf<LaunchApp?>(null) }
    var problem by remember { mutableStateOf<FeatureFailure?>(null) }
    fun launchApp(app: LaunchApp, confirmed: Boolean = false) {
        if (busy != null) return
        problem = null
        if (app.terminal) { pending = app; return }
        busy = app
        scope.launch {
            try {
                if (client.features.launchFeatureApp(app, confirmed)) navigate() else pending = app
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { problem = e.featureFailure() }
            finally { busy = null }
        }
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        FeatureSearch(query, { query = it }, apps.loading || busy != null, apps::refresh)
        FeatureLoading(apps)
        problem?.let { FeatureNotice(it.label) }
        apps.data?.let { all ->
            val shown = all.filter { it.name.contains(query.trim(), true) }
            if (shown.isEmpty()) Text(stringResource(R.string.feature_no_apps))
            LazyVerticalGrid(GridCells.Adaptive(96.dp), Modifier.weight(1f), contentPadding = PaddingValues(vertical = 8.dp)) {
                items(shown, key = { it.id }) { app ->
                    Column(Modifier.clickable(enabled = busy == null) { launchApp(app) }.padding(8.dp),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (busy == app) CircularProgressIndicator(Modifier.size(48.dp))
                        else FeatureArtwork(client, app.icon, app.name)
                        Text(app.name, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }
        }
    }
    pending?.let { app ->
        AlertDialog(onDismissRequest = { pending = null }, title = { Text(stringResource(R.string.feature_open, app.name)) },
            text = { Text(stringResource(if (app.terminal) R.string.feature_terminal_app else R.string.feature_replace)) },
            confirmButton = {
                TextButton(onClick = { pending = null; if (app.terminal) navigate() else launchApp(app, true) }) {
                    Text(if (app.terminal) stringResource(R.string.feature_to_screen) else stringResource(R.string.feature_open, app.name))
                }
            }, dismissButton = { TextButton({ pending = null }) { Text(stringResource(R.string.feature_cancel)) } })
    }
}
