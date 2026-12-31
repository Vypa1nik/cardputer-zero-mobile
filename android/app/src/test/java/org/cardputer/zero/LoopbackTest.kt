package org.cardputer.zero

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test

// This interceptor exists only in src/test. The real origin guard still sees the canonical
// address. The terminal intercept rewrites the socket destination *before* any I/O.
internal fun ZeroClient.fixture(): OkHttpClient = http.newBuilder().addInterceptor { chain ->
    val request = chain.request()
    check(request.url.host == address.host && request.url.port == address.port)
    val loop = request.url.newBuilder().host("127.0.0.1").build()
    chain.proceed(request.newBuilder().url(loop).build()).newBuilder().request(request).build()
}.build()

internal fun fixtureAddress(variable: String): ZeroAddress {
    val value = System.getenv(variable)
    assumeTrue(!value.isNullOrEmpty())
    return requireNotNull(ZeroAddress.parse("100.64.0.0:$value"))
}

class LoopbackTest {
    @Test fun legacy() = exercise("ZERO_MOCK_PORT", Confirm.COMPARE, false)
    @Test fun beta() = exercise("ZERO_MOCK_BETA_PORT", Confirm.ENTER, true)
    @Test fun betaOk() = exercise("ZERO_MOCK_OK_PORT", Confirm.COMPARE, true)

    private fun exercise(variable: String, confirm: Confirm, owner: Boolean) = runBlocking {
        val address = fixtureAddress(variable)
        val client = ZeroClient(address)
        val pairing = Pairing(client, client.fixture())
        pairing.probe()
        val pending = pairing.start()
        assertEquals(confirm, pending.confirm)
        assertEquals(owner, pending.owner != null)
        assertNull(pairing.poll(pending))
        assertNull(pairing.poll(pending))
        val session = requireNotNull(pairing.poll(pending))
        val signed = ZeroClient(address, session)
        Pairing(signed, signed.fixture()).verify()
        val redirect = signed.request("/fixture/redirect").build()
        signed.fixture().newCall(redirect).execute().use { assertEquals(302, it.code) }
        val canceled = pairing.start()
        pairing.cancel(canceled)
        val result = runCatching { pairing.poll(canceled) }.exceptionOrNull() as? PairFailure
        assertEquals(PairError.EXPIRED, result?.reason)
        pairing.probe()
    }
}
