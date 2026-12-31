package org.cardputer.zero

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody
import okio.BufferedSink
import org.json.JSONObject
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.URLEncoder
import java.text.Normalizer
import java.time.Instant
import java.util.UUID

internal data class RemoteFile(val name: String, val path: String, val directory: Boolean, val size: Long,
                               val hidden: Boolean, val modified: Instant?)
internal data class RemoteFolder(val path: String, val entries: List<RemoteFile>) {
    fun visible(hidden: Boolean) = entries.filter { hidden || !it.hidden }.sortedWith(
        compareByDescending<RemoteFile> { it.directory }.thenBy { it.name.lowercase() }
    )
}

private fun singleName(s: String) = s.isNotEmpty() && s != "." && s != ".." && s.none { it == '/' || it.isISOControl() }
internal fun validFilename(s: String) = singleName(s) && s.toByteArray().size <= 240
private fun validFolder(s: String) = s == "/" || (s.startsWith('/') && s.drop(1).split('/').all(::singleName))
internal fun childPath(folder: String, name: String): String {
    require(validFolder(folder) && singleName(name))
    return folder.removeSuffix("/") + "/" + name
}

internal fun freeFilename(raw: String, taken: Set<String>): String {
    val clean = Normalizer.normalize(raw, Normalizer.Form.NFC).map {
        if (it == '/' || it.isISOControl()) '_' else it
    }.joinToString("").takeIf(::singleName) ?: "file"
    val dot = clean.lastIndexOf('.').takeIf { it > 0 && clean.substring(it).toByteArray().size < 100 } ?: clean.length
    val ext = clean.substring(dot)
    var stem = clean.take(minOf(dot, 240)).removeSuffixHighSurrogate()
    var counter = 1
    while (true) {
        val suffix = if (counter == 1) ext else " $counter$ext"
        while ((stem + suffix).toByteArray().size > 240) stem = stem.dropLast(1).removeSuffixHighSurrogate()
        val candidate = stem + suffix
        if (candidate !in taken) return candidate
        counter++
    }
}

private fun String.removeSuffixHighSurrogate() = if (lastOrNull()?.isHighSurrogate() == true) dropLast(1) else this

internal fun parseFolder(data: JSONObject, requested: String): RemoteFolder {
    val folder = data.required("path")
    require(validFolder(folder) && (requested.isEmpty() || requested == folder))
    val entries = data.getJSONArray("entries")
    val names = mutableSetOf<String>()
    return RemoteFolder(folder, List(entries.length()) { i ->
        val row = entries.getJSONObject(i)
        val name = row.get("name") as String
        val path = row.required("path")
        require(path == childPath(folder, name) && names.add(name))
        RemoteFile(name, path, row.get("dir") as Boolean, row.getLong("size"),
            name.startsWith('.') || row.optBoolean("hidden"),
            runCatching { Instant.parse(row.field("modified")) }.getOrNull())
    })
}

private fun query(text: String) = URLEncoder.encode(text, "UTF-8").replace("+", "%20")
internal fun fileListPath(path: String) = "/api/fs/list?path=${query(path)}"
internal suspend fun FeatureTransport.featureFolder(path: String): RemoteFolder {
    require(path.isEmpty() || validFolder(path))
    return parseFolder(featureJson(fileListPath(path)) as JSONObject, path)
}

internal enum class FileChange(val wire: String) { Folder("mkdir"), Rename("rename"), Trash("trash") }

internal suspend fun FeatureTransport.changeFile(folder: RemoteFolder, action: FileChange, file: RemoteFile?, name: String) {
    if (action != FileChange.Trash) require(validFilename(name))
    if (action != FileChange.Folder) require(file != null && file in folder.entries)
    val body = JSONObject().put("op", action.wire)
    when (action) {
        FileChange.Folder -> body.put("path", childPath(folder.path, name))
        FileChange.Rename -> body.put("path", file!!.path).put("to", childPath(folder.path, name))
        FileChange.Trash -> body.put("path", file!!.path)
    }
    try {
        val result = featureJson("/api/fs/op", body.jsonBody(), 30) as JSONObject
        require(!result.has("error") && (!result.has("ok") || result.getBoolean("ok")))
    } catch (e: FeatureFailure) {
        if (action == FileChange.Trash && e.label == R.string.feature_conflict) throw FeatureFailure(R.string.feature_cannot_trash)
        throw e
    }
}

private const val TRANSFER_LIMIT = 512L shl 20
private fun copyBytes(input: InputStream, output: OutputStream, expected: Long, progress: (Float) -> Unit) {
    val buffer = ByteArray(64 * 1024)
    var count = 0L
    var percent = -1
    while (true) {
        val n = input.read(buffer)
        if (n < 0) break
        count += n
        if (count > TRANSFER_LIMIT) throw FeatureFailure(R.string.feature_limit)
        if (expected >= 0 && count > expected) throw IOException()
        output.write(buffer, 0, n)
        if (expected > 0 && percent != (count * 100 / expected).toInt()) {
            percent = (count * 100 / expected).toInt()
            progress(count.toFloat() / expected)
        }
    }
    if (expected >= 0 && count != expected) throw IOException()
}

internal fun fileUploadBody(name: String, length: Long, open: () -> InputStream, progress: (Float) -> Unit): RequestBody {
    require(validFilename(name))
    if (length > TRANSFER_LIMIT) throw FeatureFailure(R.string.feature_limit)
    val boundary = "zero-${UUID.randomUUID()}"
    val quoted = name.replace("\\", "\\\\").replace("\"", "\\\"")
    val head = ("--$boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"$quoted\"\r\n" +
        "Content-Type: application/octet-stream\r\n\r\n").toByteArray()
    val tail = "\r\n--$boundary--\r\n".toByteArray()
    return object : RequestBody() {
        override fun contentType() = "multipart/form-data; boundary=$boundary".toMediaType()
        override fun contentLength() = if (length < 0) -1L else head.size + length + tail.size
        override fun isOneShot() = true
        override fun writeTo(sink: BufferedSink) {
            sink.write(head)
            try {
                open().use { copyBytes(it, sink.outputStream(), length, progress) }
            } catch (_: RuntimeException) {
                // A document provider can revoke a grant or disappear after selection. OkHttp
                // propagates only IOExceptions from writeTo through its failure callback.
                throw FeatureFailure(R.string.feature_transfer_error)
            }
            sink.write(tail)
        }
    }
}

// ZeroDesk silently replaces files. Always fetch a fresh listing, including hidden entries.
internal suspend fun FeatureTransport.uploadFeatureFile(folder: String, raw: String, size: Long,
                                                  open: () -> InputStream, progress: (Float) -> Unit): String {
    val taken = featureFolder(folder).entries.mapTo(mutableSetOf()) { it.name }
    val name = freeFilename(raw, taken)
    val result = featureJson("/api/fs/upload?dir=${query(folder)}", fileUploadBody(name, size, open, progress), 600) as JSONObject
    val saved = result.getJSONArray("saved")
    require(saved.length() == 1 && saved.getString(0) in listOf(name, childPath(folder, name)))
    return name
}

internal suspend fun FeatureTransport.downloadFeatureFile(file: RemoteFile, open: () -> OutputStream, progress: (Float) -> Unit) {
    require(!file.directory && validFolder(file.path) && file.path.substringAfterLast('/') == file.name)
    if (file.size > TRANSFER_LIMIT) throw FeatureFailure(R.string.feature_limit)
    featureRequest("/api/fs/get?path=${query(file.path)}&download=1", seconds = 600) { response ->
        val data = response.checkedBody()
        if (response.header("Content-Disposition").isNullOrBlank()) throw FeatureFailure(R.string.feature_bad_reply)
        if (data.contentLength() > TRANSFER_LIMIT) throw FeatureFailure(R.string.feature_limit)
        open().use { copyBytes(data.byteStream(), it, data.contentLength(), progress) }
    }
}
