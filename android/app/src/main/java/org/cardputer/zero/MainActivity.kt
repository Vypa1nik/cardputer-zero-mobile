package org.cardputer.zero

import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle

class MainActivity : ComponentActivity() {
    private val model by viewModels<ZeroModel>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        enableEdgeToEdge()
        setContent {
            ZeroTheme {
                val device = model.device
                if (device == null) {
                    BackHandler(model.setup.step in listOf(Step.PROBE, Step.PAIR)) { model.cancel() }
                    Onboarding(model.setup, model::edit, model::connect, model::cancel)
                } else {
                    var tab by rememberSaveable { mutableStateOf(Tab.SCREEN) }
                    BackHandler(tab != Tab.SCREEN) { tab = Tab.SCREEN }
                    TabShell(tab, { tab = it }) {
                        when (tab) {
                            Tab.SCREEN -> LivePane(device.link, model::forget)
                            Tab.APPS -> AppsPane(device.client) { tab = Tab.SCREEN }
                            Tab.FILES -> FilesPane(device.client)
                            Tab.TERMINAL -> TerminalPane(device.client)
                            Tab.ZERO -> ZeroPane(device.client, model::forget)
                        }
                    }
                }
            }
        }
    }
}

internal enum class Tab(val title: Int, val icon: ImageVector) {
    SCREEN(R.string.tab_screen, Icons.Outlined.Monitor),
    APPS(R.string.tab_apps, Icons.Outlined.GridView),
    FILES(R.string.tab_files, Icons.Outlined.Folder),
    TERMINAL(R.string.tab_terminal, Icons.Outlined.Terminal),
    ZERO(R.string.tab_zero, Icons.Outlined.Memory);

    companion object {
        // Replace entries with a list of tabs to show. Keep SCREEN and ZERO.
        val enabled: List<Tab> = entries
    }
}

@Composable
internal fun TabShell(tab: Tab, select: (Tab) -> Unit, content: @Composable () -> Unit) {
    Scaffold(contentWindowInsets = WindowInsets.safeDrawing, bottomBar = {
        NavigationBar(containerColor = MaterialTheme.colorScheme.surface) {
            Tab.enabled.forEach { item ->
                NavigationBarItem(selected = tab == item, onClick = { select(item) },
                    icon = { Icon(item.icon, null) }, label = { Text(stringResource(item.title)) },
                    colors = NavigationBarItemDefaults.colors(selectedTextColor = MaterialTheme.colorScheme.primary))
            }
        }
    }) { padding ->
        Box(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding)) { content() }
    }
}

@Composable
private fun LivePane(link: ScreenLink, forget: () -> Unit) {
    val owner = LocalLifecycleOwner.current
    var attempt by remember { mutableIntStateOf(0) }
    val state by link.state.collectAsStateWithLifecycle()
    LaunchedEffect(owner, link, attempt) {
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) { link.run() }
    }
    DisposableEffect(link) { onDispose { link.release() } }
    ScreenControls(state, link::down, link::up, link::type, { attempt++ }, forget)
}

@Composable
private fun ZeroPane(client: ZeroClient, forget: () -> Unit) {
    var settings by remember { mutableStateOf(false) }
    var confirming by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(stringResource(R.string.tab_zero), style = MaterialTheme.typography.titleLarge)
                Text(client.address.text, style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace)
            }
            IconButton(onClick = { settings = true }) {
                Icon(Icons.Outlined.Settings, stringResource(R.string.zero_settings))
            }
        }
        Box(Modifier.weight(1f).fillMaxWidth()) { DevicePane(client) }
    }
    if (settings) AlertDialog(onDismissRequest = { settings = false },
        title = { Text(stringResource(R.string.zero_about, stringResource(R.string.app_name))) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.zero_credit))
                Text(stringResource(R.string.zero_unofficial))
                Text(stringResource(R.string.zero_libraries))
                HorizontalDivider()
                Text(client.address.text, fontFamily = FontFamily.Monospace)
                Text(stringResource(R.string.zero_explain))
            }
        },
        dismissButton = { TextButton(onClick = { settings = false; confirming = true }) {
            Text(stringResource(R.string.zero_forget), color = MaterialTheme.colorScheme.error)
        } },
        confirmButton = { TextButton(onClick = { settings = false }) { Text(stringResource(R.string.zero_done)) } })
    if (confirming) AlertDialog(onDismissRequest = { confirming = false },
        title = { Text(stringResource(R.string.zero_forget_title)) },
        text = { Text(stringResource(R.string.zero_explain)) },
        dismissButton = { TextButton(onClick = { confirming = false }) { Text(stringResource(R.string.setup_cancel)) } },
        confirmButton = { TextButton(onClick = forget) { Text(stringResource(R.string.zero_forget)) } })
}
