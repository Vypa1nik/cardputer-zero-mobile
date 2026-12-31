package org.cardputer.zero

import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.*
import org.junit.Test

class PairingTest {
    private val client = ZeroClient(ZeroAddress.parse("100.64.0.2")!!)
    private val owner = UUID.randomUUID().toString()
    private val secret = UUID.randomUUID().toString()
    private val code = (1000..9999).random().toString()
    private var callTimeout = -1L
    private var status = 401
    private var type = "application/json"
    private var state = "waiting"
    private var mode = ""
    private var approval = "future_session=$secret; HttpOnly; Path=/"
    private var additional = "clear=; Max-Age=0; Path=/"
    private var canceled = false
    private val path = "/api/pair/"
    private val pairing = Pairing(client, client.http.newBuilder().addInterceptor { chain ->
        callTimeout = chain.call().timeout().timeoutNanos()
        val req = chain.request()
        fun respond(body: String, vararg cookies: String, result: Int = 200) = Response.Builder()
            .request(req).code(result).protocol(Protocol.HTTP_1_1).message("")
            .apply { cookies.forEach { addHeader("Set-Cookie", it) } }
            .body(body.toResponseBody(type.toMediaType())).build()
        val cookie = req.header("Cookie")
        val route = req.url.encodedPath
        if (route.endsWith("status") || route.endsWith("cancel")) {
            check(cookie == "zd_pairer=$owner" && req.url.queryParameter("id") == "i+;d")
        } else check(cookie == null)
        when (route) {
            "/api/sys" -> respond("{}", result = status)
            path + "start" -> respond("""{"id":"i+;d","code":"$code","expiresIn":60$mode}""",
                "zd_pairer=$owner; HttpOnly; Path=$path", "zd_pairer=$owner; HttpOnly; Path=/qr/")
            path + "cancel" -> { canceled = req.method == "POST"; respond("{}") }
            path + "status" -> respond("""{"state":"$state"}""", additional,
                "zd_pairer=$owner; HttpOnly; Path=/", approval)
            else -> error("Wrong path")
        }
    }.build())

    @Test fun probeAndVerificationLimitTotalCallTime() = runBlocking {
        pairing.probe()
        assertTrue("Probe needs a total timeout", callTimeout in 1L..TimeUnit.SECONDS.toNanos(15))
        status = 200
        callTimeout = -1L
        pairing.verify()
        assertTrue("Verification needs a total timeout", callTimeout in 1L..TimeUnit.SECONDS.toNanos(15))
    }

    @Test fun probeRequiresUnauthorizedJson() = runBlocking {
        pairing.probe()
        for ((s, t) in listOf(401 to "text/html", 200 to "application/json", 200 to "text/html")) {
            status = s
            type = t
            assertTrue(runCatching { pairing.probe() }.exceptionOrNull() is PairFailure)
        }
    }

    @Test fun ownerStaysPendingAndOnlyApprovalReturnsANewSession() = runBlocking {
        val start = pairing.start()
        assertEquals(Confirm.COMPARE, start.confirm)
        assertTrue(start.code == code)
        assertNull(pairing.poll(start))
        state = "approved"
        val session = pairing.poll(start)!!
        assertTrue(session.name == "future_session" && session.value == secret)
        assertEquals("Pending(redacted)", start.toString())
    }

    @Test fun modesAndCancellation() = runBlocking {
        for ((wire, expected) in listOf("code" to Confirm.ENTER, "ok" to Confirm.COMPARE)) {
            mode = ", \"confirm\":\"$wire\""
            val start = pairing.start()
            assertEquals(expected, start.confirm)
            canceled = false
            pairing.cancel(start)
            assertTrue(canceled)
        }
        mode = ", \"confirm\":\"unknown\""
        assertTrue(runCatching { pairing.start() }.exceptionOrNull() is PairFailure)
    }

    @Test fun pairingOwnerCannotBeForwardedToAnotherDevice() = runBlocking {
        val pending = pairing.start()
        val other = ZeroClient(ZeroAddress.parse("100.64.0.3")!!)
        var attempted = false
        val api = Pairing(other, other.http.newBuilder().addInterceptor {
            attempted = true
            throw java.io.IOException()
        }.build())
        runCatching { api.poll(pending) }
        runCatching { api.cancel(pending) }
        assertFalse(attempted)
    }

    @Test fun ambiguousOrUnsafeApprovalNeverBecomesASession() = runBlocking {
        state = "approved"
        val pending = pairing.start()
        for (invalid in listOf("future=$secret; Path=/", "future=$secret; HttpOnly; Path=/api/",
            "future=$secret; Path=/; Secure; HttpOnly", "future=; Path=/; HttpOnly; Max-Age=0")) {
            approval = invalid
            val error = runCatching { pairing.poll(pending) }.exceptionOrNull() as? PairFailure
            assertEquals(PairError.NO_SESSION, error?.reason)
        }
        approval = "zd_token=$secret; Path=/; HttpOnly"
        additional = "another=$secret; Path=/; HttpOnly"
        val error = runCatching { pairing.poll(pending) }.exceptionOrNull() as? PairFailure
        assertEquals(PairError.NO_SESSION, error?.reason)
    }

    @Test fun terminalStatesDoNotIssueCredentials() = runBlocking {
        val start = pairing.start()
        for (result in listOf("denied", "expired", "unavailable", "unknown")) {
            state = result
            assertTrue(runCatching { pairing.poll(start) }.exceptionOrNull() is PairFailure)
        }
    }
}
