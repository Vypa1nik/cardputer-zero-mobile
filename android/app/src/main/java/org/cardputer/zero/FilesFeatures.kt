package org.cardputer.zero

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

private data class EditFile(val action: FileChange, val file: RemoteFile? = null)
private data class PickedDocument(val name: String, val size: Long)
private suspend fun ContentResolver.document(uri: Uri) = withContext(Dispatchers.IO) {
    require(uri.scheme == ContentResolver.SCHEME_CONTENT)
    query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
        if (!cursor.moveToFirst()) throw IOException()
        val name = cursor.getString(cursor.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME)) ?: "file"
        val size = cursor.getColumnIndex(OpenableColumns.SIZE)
        PickedDocument(name, if (size < 0 || cursor.isNull(size)) -1 else cursor.getLong(size))
    } ?: throw IOException()
}

@Composable
fun FilesPane(client: ZeroClient) = key(client) {
    val context = LocalContext.current
    val resolver = context.contentResolver
    val scope = rememberCoroutineScope()
    val history = remember { mutableStateListOf("") }
    val path = history.last()
    val listing = featureLoad(path) { client.features.featureFolder(path) }
    val folder = listing.data
    var hidden by remember { mutableStateOf(false) }
    var edit by remember { mutableStateOf<EditFile?>(null) }
    var saving by remember { mutableStateOf<RemoteFile?>(null) }
    var uploadFolder by remember { mutableStateOf<String?>(null) }
    var job by remember { mutableStateOf<Job?>(null) }
    var transferring by remember { mutableStateOf("") }
    var progress by remember { mutableFloatStateOf(0f) }
    var error by remember(path) { mutableStateOf<FeatureFailure?>(null) }
    var notice by remember(path) { mutableStateOf("") }
    val idle = job == null
    fun back() { if (idle && history.size > 1) history.removeAt(history.lastIndex) }
    BackHandler(enabled = history.size > 1 || !idle) { back() }

    fun perform(refresh: Boolean = true, transfer: Boolean = false, work: suspend () -> Unit) {
        if (job != null) return
        error = null
        notice = ""
        progress = 0f
        job = scope.launch {
            try { work() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                error = if (transfer && e !is FeatureFailure) FeatureFailure(R.string.feature_transfer_error) else e.featureFailure()
            } finally {
                job = null
                transferring = ""
                if (refresh) listing.refresh()
            }
        }
    }
    val download = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        val file = saving
        saving = null
        if (uri != null && file != null && uri.scheme == ContentResolver.SCHEME_CONTENT) {
            perform(refresh = false, transfer = true) {
                transferring = file.name
                client.features.downloadFeatureFile(file, { resolver.openOutputStream(uri, "w") ?: throw IOException() }) { progress = it }
                notice = context.getString(R.string.feature_saved_file, file.name)
            }
        }
    }
    val upload = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        val target = uploadFolder
        uploadFolder = null
        if (uris.isNotEmpty() && target != null && target == folder?.path) {
            perform(transfer = true) {
                val names = mutableListOf<String>()
                for (uri in uris) {
                    val picked = resolver.document(uri)
                    transferring = picked.name
                    progress = 0f
                    names += client.features.uploadFeatureFile(target, picked.name, picked.size,
                        { resolver.openInputStream(uri) ?: throw IOException() }) { progress = it }
                }
                notice = context.getString(R.string.feature_uploaded, names.joinToString(limit = 4))
            }
        }
    }
    fun saveToPhone(file: RemoteFile) {
        saving = file
        download.launch(file.name)
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (history.size > 1) TextButton(onClick = ::back, enabled = idle) { Text(stringResource(R.string.feature_back)) }
            Text(folder?.path ?: path.ifEmpty { stringResource(R.string.feature_home) }, Modifier.weight(1f),
                style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            TextButton(listing::refresh, enabled = idle && !listing.loading) { Text(stringResource(R.string.feature_refresh)) }
        }
        FeatureLoading(listing)
        error?.let { FeatureNotice(it.label) }
        if (notice.isNotBlank()) Text(notice, maxLines = 2, overflow = TextOverflow.Ellipsis)
        if (!idle) {
            if (progress == 0f) LinearProgressIndicator(Modifier.fillMaxWidth())
            else LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
            if (transferring.isNotEmpty()) Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.feature_transfer, transferring), Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                TextButton({ job?.cancel() }) { Text(stringResource(R.string.feature_cancel)) }
            }
        }
        if (folder != null) {
            Row(Modifier.horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically) {
                TextButton({ uploadFolder = folder.path; upload.launch(arrayOf("*/*")) }, enabled = idle) {
                    Text(stringResource(R.string.feature_upload))
                }
                TextButton({ edit = EditFile(FileChange.Folder) }, enabled = idle) { Text(stringResource(R.string.feature_new_folder)) }
                FilterChip(hidden, { hidden = !hidden }, label = { Text(stringResource(R.string.feature_hidden)) })
                if (path.isEmpty() && folder.path != "/") TextButton({ history.add("/") }, enabled = idle) {
                    Text(stringResource(R.string.feature_disk))
                }
            }
            val entries = remember(folder, hidden) { folder.visible(hidden) }
            if (entries.isEmpty()) Text(stringResource(R.string.feature_empty_folder))
            key(folder.path) {
                LazyColumn(Modifier.weight(1f)) {
                    items(entries, key = { it.path }) { file ->
                        FileRow(file, idle, open = {
                            if (file.directory) history.add(file.path) else saveToPhone(file)
                        }, edit = { edit = EditFile(it, file) })
                    }
                }
            }
            edit?.let { operation ->
                FileChangeDialog(operation, { edit = null }) { name ->
                    edit = null
                    perform { client.features.changeFile(folder, operation.action, operation.file, name) }
                }
            }
        }
    }
}

@Composable
private fun FileRow(file: RemoteFile, enabled: Boolean, open: () -> Unit, edit: (FileChange) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val info = if (file.directory) stringResource(R.string.feature_folder) else Formatter.formatShortFileSize(LocalContext.current, file.size)
    val date = remember(file.modified) {
        file.modified?.let { DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT).withZone(ZoneId.systemDefault()).format(it) }
    }
    ListItem(modifier = Modifier.clickable(enabled = enabled, onClick = open),
        headlineContent = { Text(file.name, maxLines = 2, overflow = TextOverflow.Ellipsis) },
        supportingContent = { Text(listOfNotNull(info, date).joinToString(" · ")) }, trailingContent = {
            Box {
                TextButton(onClick = { menu = true }, enabled = enabled) {
                    Text(stringResource(R.string.feature_actions))
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    if (!file.directory) DropdownMenuItem(text = { Text(stringResource(R.string.feature_download)) },
                        onClick = { menu = false; open() })
                    DropdownMenuItem(text = { Text(stringResource(R.string.feature_rename)) },
                        onClick = { menu = false; edit(FileChange.Rename) })
                    DropdownMenuItem(text = { Text(stringResource(R.string.feature_trash), color = MaterialTheme.colorScheme.error) },
                        onClick = { menu = false; edit(FileChange.Trash) })
                }
            }
        })
}

@Composable
private fun FileChangeDialog(change: EditFile, cancel: () -> Unit, apply: (String) -> Unit) {
    val trash = change.action == FileChange.Trash
    var name by remember(change) { mutableStateOf(change.file?.name.orEmpty()) }
    val label = when (change.action) {
        FileChange.Trash -> R.string.feature_trash
        FileChange.Folder -> R.string.feature_new_folder
        FileChange.Rename -> R.string.feature_rename
    }
    AlertDialog(onDismissRequest = cancel, title = { Text(stringResource(label)) }, text = {
        if (trash) Text(stringResource(R.string.feature_trash_confirm, name))
        else OutlinedTextField(name, { name = it }, singleLine = true, label = { Text(stringResource(R.string.feature_name)) },
            isError = name.isNotEmpty() && !validFilename(name), supportingText = { Text(stringResource(R.string.feature_name_hint)) })
    }, confirmButton = {
        TextButton(onClick = { apply(name) }, enabled = trash || (validFilename(name) && name != change.file?.name)) {
            Text(stringResource(if (trash) label else R.string.feature_save))
        }
    }, dismissButton = { TextButton(cancel) { Text(stringResource(R.string.feature_cancel)) } })
}
