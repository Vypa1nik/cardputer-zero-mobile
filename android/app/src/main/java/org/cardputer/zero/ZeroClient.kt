package org.cardputer.zero

import java.io.IOException
import java.net.Proxy
import java.util.concurrent.TimeUnit
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request

// Deliberately not a data class: credentials must not appear in debug strings or saved state.
internal class Session(val address: ZeroAddress, val name: String, val value: String) {
    init {
        require(name != OWNER && name.matches(Regex("[A-Za-z0-9._-]{1,128}")))
        require(value.length in 1..4096 && value.all { it in '!'..'~' && it !in "\";,\\" })
    }

    companion object { const val OWNER = "zd_pairer" }
}

class ZeroClient internal constructor(val address: ZeroAddress, session: Session? = null) {
    private val origin = "http://${address.text}"
    private val cookie = session?.let {
        require(it.address.text == address.text)
        "${it.name}=${it.value}"
    }

    private fun accepts(url: HttpUrl) = url.scheme == "http" && url.host == address.host &&
        url.port == address.port && url.username.isEmpty() && url.password.isEmpty() && url.fragment == null

    // Application interceptors run on WebSocket upgrades too. Do not rely on a network
    // interceptor alone: OkHttp skips those on upgrades. Redirects are never followed.
    val http: OkHttpClient = OkHttpClient.Builder()
        .proxy(Proxy.NO_PROXY)
        .cookieJar(CookieJar.NO_COOKIES)
        .followRedirects(false).followSslRedirects(false)
        .retryOnConnectionFailure(false)
        .connectTimeout(8, TimeUnit.SECONDS)
        .addInterceptor { chain ->
            val req = chain.request()
            if (!accepts(req.url) || req.headers("Origin") != listOf(origin) || req.header("Host") != null ||
                req.header("Proxy-Authorization") != null || req.headers("Cookie").size > 1 ||
                (cookie != null && req.header("Cookie") != cookie)) throw IOException()
            chain.proceed(req)
        }
        .build()

    /** Takes a path with an already encoded query, never a URL. Never log built requests. */
    fun request(path: String): Request.Builder {
        require(path.startsWith('/') && !path.startsWith("//") &&
            path.none { it <= ' ' || it == '\\' || it == '#' || it == '\u007f' })
        val url = HttpUrl.Builder().scheme("http").host(address.host).port(address.port)
            .encodedPath(path.substringBefore('?'))
            .apply { if ('?' in path) encodedQuery(path.substringAfter('?')) }
            .build()
        require(accepts(url))
        return Request.Builder().url(url).header("Origin", origin).apply {
            cookie?.let { header("Cookie", it) }
        }
    }
}
