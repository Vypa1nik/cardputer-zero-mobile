package org.cardputer.zero

import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class FilesFeaturesTest {
    @Test fun freeNamesIncludeHiddenEntriesAndNewUploads() {
        val taken = mutableSetOf("photo.jpg", "photo 2.jpg", ".profile")
        assertEquals("photo 3.jpg", freeFilename("photo.jpg", taken).also { taken.add(it) })
        assertEquals("photo 4.jpg", freeFilename("photo.jpg", taken))
        assertEquals(".profile 2", freeFilename(".profile", taken))
        assertEquals("á_b_", freeFilename("a\u0301/b\n", taken))
        assertTrue(validFilename(freeFilename("á".repeat(120), setOf("á".repeat(120)))))
    }

    @Test fun onlySingleNamesAndDirectChildrenAreAccepted() {
        for (bad in listOf("", ".", "..", "a/b", "a\u0000b", "a\nb", "š".repeat(121))) {
            assertFalse(validFilename(bad))
        }
        assertEquals("/a", childPath("/", "a"))
        val dir = JSONObject("""{"path":"/home/pi","entries":[
            {"name":"a","path":"/home/pi/a","dir":false,"size":5000000000},
            {"name":".cache","path":"/home/pi/.cache","dir":true,"size":0,"hidden":true}] }""")
        val listing = parseFolder(dir, "")
        assertEquals(listOf("a"), listing.visible(false).map { it.name })
        assertEquals(5000000000L, listing.visible(true).last().size)
        dir.getJSONArray("entries").getJSONObject(0).put("path", "/elsewhere/a")
        assertTrue(runCatching { parseFolder(dir, "") }.isFailure)
    }

    @Test fun goQueryKeepsSpecialCharactersAndUtf8() {
        assertEquals("/api/fs/list?path=%2Fa%3Bb%2Bc%26d%3De%23f%20%C4%8D", fileListPath("/a;b+c&d=e#f č"))
    }

    @Test fun multipartStreamsBinaryWithQuotedNameAndKnownLength() {
        val bytes = byteArrayOf(0, 10, -1, 13)
        val body = fileUploadBody("a\"b.txt", bytes.size.toLong(), { bytes.inputStream() }) { }
        val sink = Buffer()
        body.writeTo(sink)
        assertEquals(body.contentLength(), sink.size)
        assertTrue(sink.indexOf(okio.ByteString.of(*bytes)) > 0)
        assertTrue(sink.readUtf8().contains("name=\"file\"; filename=\"a\\\"b.txt\""))
    }
}
