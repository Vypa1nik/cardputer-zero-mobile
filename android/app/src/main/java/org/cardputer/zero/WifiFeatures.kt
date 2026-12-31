package org.cardputer.zero

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

@Composable
internal fun WifiFeature(client: ZeroClient) {
    val networks = featureLoad(client) { client.features.featureNetworks() }
    val scope = rememberCoroutineScope()
    val list = rememberLazyListState()
    var ssid by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var admin by remember { mutableStateOf("") }
    var openNetwork by remember { mutableStateOf(false) }
    var job by remember { mutableStateOf<Job?>(null) }
    var result by remember { mutableStateOf<Int?>(null) }
    val enabled = job == null
    val valid = validWifi(ssid, password) && (openNetwork || password.isNotEmpty())
    val known = networks.data.orEmpty().any { it.ssid == ssid && (it.connected || it.known) }
    LifecycleStartEffect(client) {
        onStopOrDispose { job?.cancel(); password = ""; admin = "" }
    }
    fun save() {
        if (job != null || !valid || admin.isEmpty() || known) return
        val name = ssid
        val key = password
        val credential = admin
        password = ""
        admin = ""
        result = null
        job = scope.launch {
            try {
                val outcome = client.features.saveFeatureWifi(name, key, credential)
                result = outcome
                if (outcome == R.string.feature_wifi_saved || outcome == R.string.feature_wifi_known) {
                    ssid = ""
                    openNetwork = false
                    networks.refresh()
                }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { result = e.featureFailure().label }
            finally { job = null }
        }
    }
    LazyColumn(Modifier.fillMaxSize().imePadding(), state = list, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        item { Text(stringResource(R.string.feature_wifi_info), style = MaterialTheme.typography.bodyMedium) }
        item {
            OutlinedTextField(ssid, { ssid = it; result = null; password = ""; openNetwork = false },
                Modifier.fillMaxWidth(), enabled = enabled, label = { Text(stringResource(R.string.feature_ssid)) },
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false), singleLine = true)
        }
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Checkbox(openNetwork, { openNetwork = it; password = "" }, enabled = enabled && !known)
                Text(stringResource(R.string.feature_open_network))
            }
        }
        if (!openNetwork) item {
            FeaturePassword(password, R.string.feature_wifi_password, enabled && !known) { password = it }
        }
        item {
            if (known) Text(stringResource(R.string.feature_wifi_known))
            else Text(stringResource(R.string.feature_wifi_hint), style = MaterialTheme.typography.bodySmall)
            FeaturePassword(admin, R.string.feature_password, enabled && !known) { admin = it }
            Button(onClick = ::save, enabled = enabled && !known && valid && admin.isNotEmpty()) {
                Text(stringResource(R.string.feature_wifi_save))
            }
            if (!enabled) LinearProgressIndicator(Modifier.fillMaxWidth())
            result?.let { FeatureNotice(it, error = it != R.string.feature_wifi_saved && it != R.string.feature_wifi_known) }
        }
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.feature_wifi_nearby), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                TextButton(networks::refresh, enabled = enabled && !networks.loading) { Text(stringResource(R.string.feature_refresh)) }
            }
            FeatureLoading(networks)
            if (networks.data?.isEmpty() == true) Text(stringResource(R.string.feature_no_networks))
        }
        items(networks.data.orEmpty()) { net ->
            ListItem(modifier = Modifier.clickable(enabled = enabled && !net.connected && !net.known) {
                ssid = net.ssid
                password = ""
                openNetwork = false
                result = null
                scope.launch { list.animateScrollToItem(0) }
            }, headlineContent = { Text(net.ssid) }, supportingContent = { Text(net.security) }, trailingContent = {
                Column(horizontalAlignment = Alignment.End) {
                    Text(stringResource(R.string.feature_percentage, net.signal))
                    if (net.connected || net.known) Text(stringResource(
                        if (net.connected) R.string.feature_wifi_connected else R.string.feature_wifi_known))
                }
            })
        }
    }
}
