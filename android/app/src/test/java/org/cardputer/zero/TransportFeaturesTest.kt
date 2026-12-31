package org.cardputer.zero

import kotlinx.coroutines.runBlocking
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.IOException

// No network: the final application interceptor supplies endpoints absent from the PTY fixture.
class TransportFeaturesTest {
    private fun transport(reply: (Request) -> String): FeatureTransport {
        val address = requireNotNull(ZeroAddress.parse("100.64.0.1"))
        val client = ZeroClient(address, Session(address, "zd_session", "dummy"))
        return FeatureTransport(client, client.http.newBuilder().addInterceptor { chain ->
            val req = chain.request()
            check(req.header("Cookie") != null && req.header("Origin") == "http://${address.text}")
            val body = reply(req).toResponseBody("application/json".toMediaType())
            Response.Builder().request(req).code(200).protocol(Protocol.HTTP_1_1).message("OK")
                .header("Content-Type", "application/json; charset=utf-8").body(body).build()
        }.build())
    }

    @Test fun appOpenWaitsForConsentAndNeverPostsTerminalApps() = runBlocking {
        val requests = mutableListOf<String>()
        var launcher = false
        val api = transport { req ->
            requests.add(req.method + " " + req.url.encodedPath)
            when (req.url.encodedPath) {
                "/api/apps" -> """[{"name":"Demo","id":"demo","terminal":false},{"name":"Term","id":"shell","terminal":true}]"""
                "/api/apps/foreground" -> """{"launcher":$launcher,"pid":42}"""
                "/api/apps/open" -> {
                    val body = Buffer().also { req.body!!.writeTo(it) }.readUtf8()
                    check(JSONObject(body).getString("id") == "demo")
                    "{}"
                }
                else -> throw IOException()
            }
        }
        val apps = api.featureApps()
        assertFalse(api.launchFeatureApp(apps.first()))
        assertTrue(runCatching { api.launchFeatureApp(apps.last(), true) }.isFailure)
        assertEquals(listOf("GET /api/apps", "GET /api/apps/foreground"), requests)
        assertTrue(api.launchFeatureApp(apps.first(), true))
        launcher = true
        assertTrue(api.launchFeatureApp(apps.first()))
        assertEquals(listOf("POST /api/apps/open", "GET /api/apps/foreground", "POST /api/apps/open"), requests.drop(2))
    }

    @Test fun wifiReadsRemoteScanWithoutConnecting() = runBlocking {
        val api = transport { req ->
            check(req.url.encodedPath == "/api/wifi/networks" && req.method == "GET")
            """[{"ssid":"Zero","in_use":true,"known":true,"security":"WPA2","signal":90},{"ssid":""}]"""
        }
        assertEquals(NearbyNetwork("Zero", 90, "WPA2", true, true), api.featureNetworks().single())
    }

    @Test fun noDownloadWithoutDispositionAndNoOversizedOrExternalArtwork() = runBlocking<Unit> {
        var requests = 0
        val api = transport { requests++; "{}" }
        val entry = RemoteFile("a.txt", "/a.txt", false, 2, false, null)
        var opened = false
        val error = runCatching { api.downloadFeatureFile(entry, { opened = true; ByteArrayOutputStream() }) {} }.exceptionOrNull()
        assertTrue(error is FeatureFailure)
        assertFalse(opened)
        assertTrue(runCatching { api.featureImage("//example.com/icon.png") }.isFailure)
        assertEquals(1, requests)
        assertThrows(FeatureFailure::class.java) { "oversize".toResponseBody().boundedBytes(3) }
    }

    @Test fun revokedPickerGrantIsAnIoFailureNotAnOkHttpWorkerCrash() {
        val body = fileUploadBody("picked.txt", 1, { throw SecurityException("grant revoked") }) {}
        assertThrows(IOException::class.java) { body.writeTo(Buffer()) }
    }

    @Test fun malformedScanCannotOfferKnownNetworksAsNew() = runBlocking {
        val api = transport { """[{"ssid":"Zero","in_use":false,"known":null,"signal":34,"security":"WPA2"}]""" }
        assertTrue(runCatching { api.featureNetworks() }.isFailure)
    }
}
