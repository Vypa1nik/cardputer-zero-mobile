package org.cardputer.zero

import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.lang.ref.WeakReference

// ZeroDesk stops installation when its HTTP stream closes. Keep just this operation in the
// activity scope across navigation and rotation. Do not retain the session after completion.
internal class FeatureInstaller : ViewModel() {
    private var owner = WeakReference<ZeroClient>(null)
    var active by mutableStateOf(false)
        private set
    var progress by mutableStateOf(InstallProgress())
        private set
    var title by mutableStateOf("")
        private set
    var outcome by mutableStateOf<FeatureFailure?>(null)
        private set
    fun belongsTo(client: ZeroClient) = owner.get() === client
    fun start(client: ZeroClient, app: CatalogApp, password: String) {
        if (active || !app.canInstall || password.isEmpty()) return
        owner = WeakReference(client)
        active = true
        title = app.title
        outcome = null
        progress = InstallProgress()
        viewModelScope.launch {
            try {
                client.features.installFeatureApp(app, password) { progress = it }
                outcome = FeatureFailure(R.string.feature_installed_ok)
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { outcome = e.featureFailure() }
            finally { active = false }
        }
    }
}

@Composable
internal fun StoreFeature(client: ZeroClient) {
    val installer: FeatureInstaller = viewModel()
    val catalog = featureLoad(client) { force -> client.features.featureCatalog(force) }
    var selected by remember { mutableStateOf<String?>(null) }
    var query by remember { mutableStateOf("") }
    var filter by remember { mutableIntStateOf(R.string.feature_all) }
    var category by remember { mutableStateOf<String?>(null) }
    val apps = catalog.data.orEmpty()
    val app = apps.find { it.id == selected }
    val outcome = installer.outcome?.takeIf { installer.belongsTo(client) }
    LaunchedEffect(outcome) { if (outcome != null && catalog.data != null) catalog.refresh() }
    BackHandler(enabled = selected != null) { selected = null }
    if (installer.active) {
        if (installer.belongsTo(client)) {
            val progress = installer.progress
            Text(installer.title, style = MaterialTheme.typography.titleMedium)
            Text(stringResource(progress.step))
            if (progress.fraction > 0) LinearProgressIndicator(progress = { progress.fraction }, modifier = Modifier.fillMaxWidth())
            else LinearProgressIndicator(Modifier.fillMaxWidth())
        } else FeatureNotice(R.string.feature_busy)
    } else if (outcome != null) {
        FeatureNotice(outcome.label, outcome.detail, error = outcome.label != R.string.feature_installed_ok)
    }
    FeatureLoading(catalog)
    if (app != null) {
        StoreDetail(client, app, installer.active || catalog.loading, { selected = null }) { installer.start(client, app, it) }
        return
    }
    FeatureSearch(query, { query = it }, catalog.loading, catalog::refresh)
    val categories = remember(apps) { apps.flatMap { it.categories }.distinct().sorted() }
    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(listOf(R.string.feature_all, R.string.feature_installed, R.string.feature_updates)) { label ->
            FilterChip(selected = category == null && filter == label, onClick = { filter = label; category = null },
                label = { Text(stringResource(label)) })
        }
        items(categories) { name ->
            FilterChip(selected = name == category, onClick = { category = name }, label = { Text(name) })
        }
    }
    val shown = remember(apps, filter, category, query) {
        apps.filter { entry ->
            entry.matches(query.trim()) && when {
                category != null -> category in entry.categories
                filter == R.string.feature_updates -> entry.update
                filter == R.string.feature_installed -> entry.installed.isNotBlank()
                else -> true
            }
        }
    }
    if (shown.isEmpty() && catalog.data != null) Text(stringResource(R.string.feature_no_apps))
    LazyColumn(Modifier.fillMaxSize()) {
        items(shown, key = { it.id }) { entry ->
            ListItem(modifier = Modifier.clickable { selected = entry.id },
                leadingContent = { FeatureArtwork(client, entry.icon, entry.title) },
                headlineContent = { Text(entry.title) },
                supportingContent = { Text(entry.summary.ifBlank { entry.author }, maxLines = 2, overflow = TextOverflow.Ellipsis) },
                trailingContent = {
                    if (entry.update || entry.installed.isNotBlank()) Text(stringResource(
                        if (entry.update) R.string.feature_update else R.string.feature_installed))
                })
        }
    }
}

@Composable
private fun StoreDetail(client: ZeroClient, app: CatalogApp, busy: Boolean, close: () -> Unit, install: (String) -> Unit) {
    var confirm by remember(app) { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            FeatureArtwork(client, app.icon, app.title)
            Text(app.title, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
            TextButton(onClick = close) { Text(stringResource(R.string.feature_close)) }
        }
        if (app.author.isNotBlank()) Text(app.author)
        if (app.version.isNotBlank()) Text(stringResource(R.string.feature_version, app.version))
        if (app.installed.isNotBlank()) Text(stringResource(R.string.feature_current, app.installed))
        if (app.size > 0) Text(Formatter.formatShortFileSize(LocalContext.current, app.size))
        if (app.permissions.isNotEmpty()) Text(stringResource(R.string.feature_permissions, app.permissions.joinToString()))
        when {
            app.selfUpdate -> Text(stringResource(R.string.feature_no_install))
            app.packageName.isBlank() -> Text(stringResource(R.string.feature_missing_package))
            app.canInstall -> Button({ confirm = true }, enabled = !busy) {
                Text(stringResource(if (app.update) R.string.feature_update else R.string.feature_install))
            }
        }
        if (app.description.isNotBlank() || app.summary.isNotBlank()) Text(app.description.ifBlank { app.summary })
        if (app.screenshots.isNotEmpty()) LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(app.screenshots) { FeatureArtwork(client, it, app.title, screenshot = true) }
        }
        listOf(app.packageName, app.categories.joinToString(), app.updated.take(10), app.license, app.source)
            .filter { it.isNotBlank() }.forEach { Text(it, style = MaterialTheme.typography.bodySmall) }
    }
    if (confirm) {
        var password by remember { mutableStateOf("") }
        androidx.lifecycle.compose.LifecycleStartEffect(client) {
            onStopOrDispose { password = "" }
        }
        AlertDialog(onDismissRequest = { confirm = false }, title = { Text(app.title) }, text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.feature_confirm_install, app.title))
                FeaturePassword(password, R.string.feature_password) { password = it }
            }
        }, confirmButton = {
            Button(onClick = { install(password); password = ""; confirm = false }, enabled = !busy && password.isNotEmpty()) {
                Text(stringResource(if (app.update) R.string.feature_update else R.string.feature_install))
            }
        }, dismissButton = { TextButton({ confirm = false }) { Text(stringResource(R.string.feature_cancel)) } })
    }
}
