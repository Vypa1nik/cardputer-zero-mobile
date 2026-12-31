package org.cardputer.zero

import java.util.UUID
import javax.crypto.KeyGenerator
import org.junit.Assert.*
import org.junit.Test

class StorageTest {
    @Test fun encryptedSessionIsBoundToAddressAndKey() {
        val address = ZeroAddress.parse("100.66.0.2")!!
        val session = Session(address, "zd_token", UUID.randomUUID().toString())
        val generator = KeyGenerator.getInstance("AES")
        val key = generator.generateKey()
        val sealed = Envelope.seal(session, key)
        assertTrue(sealed.size > 28)
        assertFalse(sealed.decodeToString().contains(session.value))
        assertTrue(Envelope.open(address, sealed, key).value == session.value)
        assertTrue(runCatching { Envelope.open(address, sealed, generator.generateKey()) }.isFailure)
        assertTrue(runCatching { Envelope.open(ZeroAddress.parse("100.66.0.2:8687")!!, sealed, key) }.isFailure)
        sealed[sealed.lastIndex] = (sealed.last().toInt() xor 1).toByte()
        assertTrue(runCatching { Envelope.open(address, sealed, key) }.isFailure)
    }
}
