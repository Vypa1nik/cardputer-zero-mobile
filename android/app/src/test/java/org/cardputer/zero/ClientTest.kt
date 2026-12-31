package org.cardputer.zero

import java.io.IOException
import java.net.Proxy
import java.util.UUID
import okhttp3.CookieJar
import org.junit.Assert.*
import org.junit.Test

class ClientTest {
    private val address = ZeroAddress.parse("100.64.0.1:8800")!!
    private val secret = UUID.randomUUID().toString()
    private val session = Session(address, "zd_session", secret)
    private val client = ZeroClient(address, session)

    @Test fun originAndCookieStayWithOneAuthority() {
        val req = client.request("/api/fs/get?path=a%2Bb%3Bc").build()
        assertEquals("http://${address.text}", req.header("Origin"))
        assertEquals("path=a%2Bb%3Bc", req.url.encodedQuery)
        assertTrue(req.header("Cookie") == "zd_session=$secret")
        assertFalse(listOf(client, session).any { it.toString().contains(secret) })
        assertThrows(IllegalArgumentException::class.java) {
            ZeroClient(ZeroAddress.parse("100.64.0.1")!!, session)
        }
        assertNull(ZeroClient(address).request("/api/sys").build().header("Cookie"))
        assertFalse(client.http.followRedirects)
        assertFalse(client.http.followSslRedirects)
        assertSame(Proxy.NO_PROXY, client.http.proxy)
        assertSame(CookieJar.NO_COOKIES, client.http.cookieJar)
    }

    @Test fun rejectUrlInjectionAndRecheckMutatedRequests() {
        for (path in listOf("//other/x", "https://other", "/\\other", "/api\r\n", "/#x", "x")) {
            assertThrows(IllegalArgumentException::class.java) { client.request(path) }
        }
        val guarded = client.http.newBuilder().addInterceptor { throw AssertionError("Origin guard missing") }.build()
        for (origin in listOf("http://127.0.0.1", "http://100.64.0.1", "http://100.64.0.2:8800", "https://${address.text}")) {
            val req = client.request("/api/sys").url("$origin/api/sys").build()
            assertThrows(IOException::class.java) { guarded.newCall(req).execute().close() }
        }
    }
}
