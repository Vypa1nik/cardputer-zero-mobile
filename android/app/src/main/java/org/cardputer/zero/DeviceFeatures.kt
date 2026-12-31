package org.cardputer.zero

import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp

@Composable
fun DevicePane(client: ZeroClient) = key(client) {
    var page by remember { mutableIntStateOf(0) }
    BackHandler(enabled = page != 0) { page = 0 }
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        if (page != 0) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = { page = 0 }) { Text(stringResource(R.string.feature_back)) }
                Text(stringResource(page), style = MaterialTheme.typography.titleLarge)
            }
        }
        when (page) {
            R.string.feature_store -> StoreFeature(client)
            R.string.feature_wifi -> WifiFeature(client)
            else -> DeviceOverview(client) { page = it }
        }
    }
}

@Composable
private fun DeviceOverview(client: ZeroClient, navigate: (Int) -> Unit) {
    val status = featureLoad(client, poll = 10_000) { client.features.deviceStatus() }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            listOf(R.string.feature_store, R.string.feature_wifi).forEach { label ->
                FilledTonalButton({ navigate(label) }, Modifier.weight(1f)) { Text(stringResource(label)) }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.feature_status), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
            TextButton(onClick = status::refresh, enabled = !status.loading) { Text(stringResource(R.string.feature_refresh)) }
        }
        FeatureLoading(status)
        status.data?.let { info ->
            val context = LocalContext.current
            if (info.hostname.isNotBlank()) Text(info.hostname, style = MaterialTheme.typography.titleMedium)
            info.battery?.let { battery ->
                val amount = when {
                    battery.charging -> stringResource(R.string.feature_charging, battery.percent)
                    battery.remaining != null -> stringResource(R.string.feature_remaining, battery.percent, durationText(battery.remaining))
                    else -> stringResource(R.string.feature_percentage, battery.percent)
                }
                StatusRow(R.string.feature_battery, amount)
            }
            StatusRow(R.string.feature_temperature, stringResource(R.string.feature_degrees, info.tempC))
            StatusRow(R.string.feature_free_memory, stringResource(R.string.feature_memory, info.freeMemory, info.totalMemory))
            StatusRow(R.string.feature_free_disk, stringResource(R.string.feature_storage,
                Formatter.formatShortFileSize(context, info.freeDisk), Formatter.formatShortFileSize(context, info.totalDisk)))
            StatusRow(R.string.feature_uptime, durationText(info.uptime))
        }
    }
}

@Composable
private fun durationText(seconds: Long) = stringResource(R.string.feature_duration, seconds / 3600, seconds / 60 % 60)

@Composable
private fun StatusRow(name: Int, value: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(name), Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, Modifier.weight(1.3f))
    }
    HorizontalDivider()
}
