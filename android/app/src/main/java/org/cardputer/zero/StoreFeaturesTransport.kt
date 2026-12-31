package org.cardputer.zero

import okio.BufferedSource
import org.json.JSONObject
import java.io.IOException

internal data class CatalogApp(
    val id: String, val packageName: String, val title: String, val summary: String, val description: String,
    val author: String, val version: String, val installed: String, val update: Boolean, val updated: String,
    val categories: List<String>, val permissions: List<String>, val icon: String, val screenshots: List<String>,
    val size: Long, val license: String, val source: String
) {
    val selfUpdate get() = packageName.trim().startsWith("zerodesk", true) || id.trim().startsWith("zerodesk", true)
    val canInstall get() = packageName.isNotBlank() && !selfUpdate && (installed.isEmpty() || update)
    fun matches(query: String) = listOf(title, summary, author, packageName).any { it.contains(query, true) }
}

private fun JSONObject.strings(key: String): List<String> {
    val array = optJSONArray(key) ?: return emptyList()
    return (0 until array.length()).mapNotNull { array.opt(it) as? String }.filter(String::isNotBlank)
}

internal fun parseCatalog(data: JSONObject): List<CatalogApp> {
    val apps = data.optJSONArray("apps") ?: return emptyList()
    return (0 until apps.length()).mapNotNull { index ->
        val row = apps.optJSONObject(index) ?: return@mapNotNull null
        val id = row.field("id").takeIf { it.isNotBlank() } ?: return@mapNotNull null
        val pkg = row.field("package")
        val permissions = row.optJSONObject("permissions")
        CatalogApp(id, pkg, row.field("title").ifBlank { pkg.ifBlank { id } }, row.field("summary"),
            row.field("description"), row.field("author"), row.field("version"), row.field("installed"),
            row.opt("update") == true, row.field("updated_at"), row.strings("categories"),
            permissions?.keys()?.asSequence()?.filter { permissions.opt(it) == true }?.sorted()?.toList().orEmpty(),
            row.field("icon"), row.strings("screenshots").filter(::deviceAsset), row.optLong("size"),
            row.field("license"), row.field("source_repo"))
    }.distinctBy { it.id }.sortedWith(compareByDescending<CatalogApp> { it.update }.thenByDescending { it.updated })
}

internal suspend fun FeatureTransport.featureCatalog(refresh: Boolean): List<CatalogApp> {
    val path = "/api/store/catalog" + if (refresh) "?refresh=1" else ""
    return parseCatalog(featureJson(path, seconds = 95) as JSONObject)
}

internal data class InstallProgress(val step: Int = R.string.feature_preparing, val fraction: Float = 0f)

internal fun readInstallation(source: BufferedSource, password: String, progress: (InstallProgress) -> Unit) {
    val problems = ArrayDeque<String>()
    var current = InstallProgress()
    progress(current)
    fun reach(value: Float, step: Int = current.step) {
        val next = InstallProgress(step, value.coerceIn(current.fraction, 1f))
        if (next != current) { current = next; progress(next) }
    }
    fun percent(value: String) = (value.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f).coerceIn(0f, 100f) / 100f
    fun redact(text: String) = text.filterNot { it.isISOControl() }.replace(password, "•••").take(240)
    while (true) {
        val line = try { source.readUtf8LineStrict(65536) } catch (_: IOException) {
            throw FeatureFailure(R.string.feature_interrupted)
        }
        when {
            line == "[exit] 0" -> return
            line.startsWith("[exit] ") -> throw FeatureFailure(R.string.feature_install_error,
                problems.joinToString("\n").ifEmpty { redact(line.drop(7)) })
            line.startsWith("[download] ") -> reach(percent(line.drop(11)) * .4f, R.string.feature_downloading)
            line.startsWith("dlstatus:") || line.startsWith("pmstatus:") -> {
                val fields = line.split(':', limit = 4)
                if (fields.size != 4) continue
                if (fields[0] == "dlstatus") reach(.52f + percent(fields[2]) * .03f, R.string.feature_packages)
                else reach(.55f + percent(fields[2]) * .45f, R.string.feature_installing)
            }
            line.startsWith("Reading package lists") -> reach(.43f, R.string.feature_dependencies)
            line.startsWith("Building dependency tree") -> reach(.48f)
            line.startsWith("Reading state information") -> reach(.52f)
            line.startsWith("processing: ") -> reach(if (line.startsWith("processing: configure:")) .88f else .6f, R.string.feature_installing)
            line.startsWith("status: ") && line.endsWith(": installed") -> reach(1f)
            line.startsWith("status: ") && line.endsWith(": unpacked") -> reach(.78f)
            line.startsWith("E: ") || line.startsWith("dpkg: error") -> {
                if (problems.size == 3) problems.removeFirst()
                problems.addLast(redact(line))
            }
        }
    }
}

internal suspend fun FeatureTransport.installFeatureApp(app: CatalogApp, password: String, progress: (InstallProgress) -> Unit) {
    require(app.canInstall && password.isNotEmpty())
    val data = JSONObject().put("id", app.id).put("password", password).jsonBody()
    featureRequest("/api/store/install", data, 1200) { response ->
        when (response.code) {
            403 -> throw FeatureFailure(R.string.feature_denied)
            409 -> throw FeatureFailure(R.string.feature_busy)
        }
        readInstallation(response.checkedBody("text/plain").source(), password, progress)
    }
}
