package org.cardputer.zero

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Cookie
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONObject

internal enum class Confirm { COMPARE, ENTER }
internal enum class PairError { PROTOCOL, DENIED, EXPIRED, UNAVAILABLE, BUSY, NO_SESSION, UNAUTHORIZED, NETWORK, STORAGE }
internal class PairFailure(val reason: PairError = PairError.PROTOCOL) : IOException()

internal class Pending(
    val id: String, val code: String, val confirm: Confirm, val seconds: Int,
    val owner: Cookie?, val address: ZeroAddress,
) {
    override fun toString() = "Pending(redacted)"
}

internal class Pairing(private val client: ZeroClient, private val http: OkHttpClient = client.http) {
    private val json = "application/json".toMediaType()
    private class Reply(val body: JSONObject, val cookies: List<Cookie>)

    // Consume on OkHttp's worker, bound the decoded bytes (including gzip), never propagate
    // a server error body, raw header or JSON parser exception to the presentation layer.
    private suspend fun call(builder: Request.Builder, expected: Int = 200): Reply =
        suspendCancellableCoroutine { continuation ->
            val call = http.newCall(builder.build())
            // Bound the entire exchange, not just idle time between reads.
            call.timeout().timeout(15, TimeUnit.SECONDS)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    continuation.resumeWithException(PairFailure(PairError.NETWORK))
                }

                override fun onResponse(call: Call, response: Response) {
                    try {
                        val reply = response.use {
                            val body = it.body ?: throw PairFailure()
                            val type = body.contentType()
                            if (type?.type != "application" || type.subtype != "json" ||
                                body.source().request(65537)) throw PairFailure()
                            val obj = JSONObject(body.source().readUtf8())
                            if (it.code != expected) throw PairFailure(when (it.code) {
                                401 -> PairError.UNAUTHORIZED
                                409, 429 -> PairError.BUSY
                                else -> PairError.PROTOCOL
                            })
                            val cookies = Cookie.parseAll(it.request.url, it.headers)
                            Reply(obj, cookies.filter { c ->
                                c.httpOnly && !c.secure && c.domain == client.address.host &&
                                    c.value.isNotEmpty() && c.expiresAt > System.currentTimeMillis()
                            })
                        }
                        continuation.resume(reply)
                    } catch (e: Exception) {
                        continuation.resumeWithException(when (e) {
                            is PairFailure -> e
                            is IOException -> PairFailure(PairError.NETWORK)
                            else -> PairFailure()
                        })
                    }
                }
            })
        }

    suspend fun probe() { call(client.request("/api/sys"), expected = 401) }
    suspend fun verify() { call(client.request("/api/sys")) }

    suspend fun start(): Pending {
        val reply = call(client.request("/api/pair/start").post("""{"lang":"en"}""".toRequestBody(json)))
        val obj = reply.body
        val mode = when (obj.opt("confirm")) {
            null, "ok" -> Confirm.COMPARE // 0.4.x: compare both displays, then press OK
            "code" -> Confirm.ENTER        // 0.5 beta: enter on the hardware only
            else -> throw PairFailure()
        }
        val code = obj.opt("code") as? String ?: throw PairFailure()
        val id = obj.opt("id") as? String ?: throw PairFailure()
        val seconds = obj.opt("expiresIn") as? Int ?: throw PairFailure()
        if (!code.matches(Regex("[0-9]{4}")) || id.isBlank() || id.length > 256 || seconds !in 1..3600) {
            throw PairFailure()
        }
        val url = client.request("/api/pair/status").build().url
        val owner = reply.cookies.singleOrNull { it.path == "/api/pair/" && it.matches(url) }
        return Pending(id, code, mode, seconds, owner, client.address)
    }

    private fun pendingRequest(start: Pending, action: String): Request.Builder {
        if (start.address.text != client.address.text) throw PairFailure()
        val builder = client.request("/api/pair/$action")
        val url = builder.build().url.newBuilder().addQueryParameter("id", start.id).build()
        start.owner?.let { builder.header("Cookie", "${it.name}=${it.value}") }
        return builder.url(url)
    }

    suspend fun cancel(start: Pending) {
        call(pendingRequest(start, "cancel").post("{}".toRequestBody(json)))
    }

    suspend fun poll(start: Pending): Session? {
        val reply = call(pendingRequest(start, "status"))
        when (reply.body.opt("state")) {
            "waiting" -> return null
            "denied" -> throw PairFailure(PairError.DENIED)
            "expired" -> throw PairFailure(PairError.EXPIRED)
            "unavailable" -> throw PairFailure(PairError.UNAVAILABLE)
            "approved" -> Unit
            else -> throw PairFailure()
        }
        val sys = client.request("/api/sys").build().url
        val session = reply.cookies.singleOrNull {
            it.name != Session.OWNER && it.name != start.owner?.name && it.path == "/" && it.matches(sys)
        } ?: throw PairFailure(PairError.NO_SESSION)
        return try {
            Session(client.address, session.name, session.value)
        } catch (_: IllegalArgumentException) {
            throw PairFailure(PairError.NO_SESSION)
        }
    }
}
