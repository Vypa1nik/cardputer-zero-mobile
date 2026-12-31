package org.cardputer.zero

import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.ResponseBody
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException

internal class FeatureTransport(private val client: ZeroClient, val http: OkHttpClient = client.http) {
    fun request(path: String) = client.request(path)
}

internal val ZeroClient.features get() = FeatureTransport(this)

internal class FeatureFailure(val label: Int, val detail: String = "") : IOException()

internal fun Exception.featureFailure() = when (this) {
    is FeatureFailure -> this
    is IOException -> FeatureFailure(R.string.feature_problem)
    else -> FeatureFailure(R.string.feature_bad_reply)
}

internal fun JSONObject.field(key: String) = opt(key) as? String ?: ""
internal fun JSONObject.required(key: String) = field(key).also { require(it.isNotBlank()) }
internal fun JSONObject.jsonBody() = toString().toRequestBody("application/json; charset=utf-8".toMediaType())

// Treat paths from app metadata as opaque, pre-encoded references, never as absolute URLs.
internal fun deviceAsset(path: String): Boolean {
    if (!path.startsWith('/') || path.startsWith("//") || path.length !in 2..8192 ||
        path.any { it <= ' ' || it == '\\' || it == '#' || it.isISOControl() }) return false
    val route = path.substringBefore('?')
    return route.split('/').none { it == "." || it == ".." } &&
        !Regex("%(2e|2f|5c)", RegexOption.IGNORE_CASE).containsMatchIn(route)
}

internal fun ResponseBody.boundedBytes(maximum: Long): ByteArray {
    val source = source()
    if (contentLength() > maximum || source.request(maximum + 1)) throw FeatureFailure(R.string.feature_limit)
    return source.readByteArray()
}

// Consume and close the response on OkHttp's worker, including when a screen is disposed mid-stream.
internal suspend fun <T> FeatureTransport.featureRequest(
    path: String, post: RequestBody? = null, seconds: Long = 15, consume: (Response) -> T
): T = suspendCancellableCoroutine { continuation ->
    val builder = request(path)
    if (post != null) builder.post(post)
    // The installer can close its chunked stream immediately after the exit marker. Don't
    // return this socket to the shared pool or retry a subsequent non-idempotent request.
    if (path == "/api/store/install") builder.header("Connection", "close")
    val transport = http.newBuilder().retryOnConnectionFailure(false)
        .readTimeout(seconds, TimeUnit.SECONDS).writeTimeout(seconds, TimeUnit.SECONDS)
        .callTimeout(seconds, TimeUnit.SECONDS).build()
    val call = transport.newCall(builder.build())
    continuation.invokeOnCancellation { call.cancel() }
    call.enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)
        override fun onResponse(call: Call, response: Response) {
            val result = runCatching {
                response.use {
                    if (call.isCanceled()) throw IOException()
                    if (it.code == 401) throw FeatureFailure(R.string.feature_pair)
                    consume(it)
                }
            }
            continuation.resumeWith(result)
        }
    })
}

internal fun Response.checkedBody(type: String? = null): ResponseBody {
    if (code != 200) throw FeatureFailure(when (code) {
        403 -> R.string.feature_forbidden
        404 -> R.string.feature_missing
        409 -> R.string.feature_conflict
        else -> R.string.feature_bad_reply
    })
    val data = body ?: throw FeatureFailure(R.string.feature_bad_reply)
    if (type != null && !header("Content-Type").orEmpty().substringBefore(';').trim().equals(type, true)) {
        throw FeatureFailure(R.string.feature_bad_reply)
    }
    return data
}

internal suspend fun FeatureTransport.featureJson(
    path: String, post: RequestBody? = null, seconds: Long = 15
): Any = featureRequest(path, post, seconds) { response ->
    val data = response.checkedBody("application/json").boundedBytes(8L shl 20)
    val parser = JSONTokener(data.decodeToString(throwOnInvalidSequence = true))
    val value = parser.nextValue()
    require(parser.nextClean() == '\u0000' && (value is JSONObject || value is JSONArray))
    value
}

internal suspend fun FeatureTransport.featureImage(path: String): ByteArray {
    require(deviceAsset(path))
    return featureRequest(path, seconds = 35) { response ->
        val data = response.checkedBody()
        require(data.contentType()?.type == "image")
        data.boundedBytes(4L shl 20)
    }
}
