package org.cardputer.zero

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object Envelope {
    private const val ALGORITHM = "AES/GCM/NoPadding"

    fun seal(session: Session, key: SecretKey): ByteArray {
        val cipher = Cipher.getInstance(ALGORITHM)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        require(cipher.iv.size == 12)
        cipher.updateAAD(session.address.text.toByteArray())
        return cipher.iv + cipher.doFinal("${session.name}=${session.value}".toByteArray())
    }

    fun open(address: ZeroAddress, data: ByteArray, key: SecretKey): Session {
        require(data.size in 29..8192)
        val cipher = Cipher.getInstance(ALGORITHM)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, 12))
        cipher.updateAAD(address.text.toByteArray())
        val text = cipher.doFinal(data, 12, data.size - 12).decodeToString()
        require('=' in text)
        return Session(address, text.substringBefore('='), text.substringAfter('='))
    }
}

/** A single active device. No preferences, backup, fallback key or exportable secret. */
internal class SessionStore(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "paired-v1"))
    private val store get() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private val ZeroAddress.alias get() = "zero.session.$text"

    fun load(): Session? {
        if (!file.baseFile.exists()) return null
        return file.openRead().use {
            val input = DataInputStream(it)
            val address = requireNotNull(ZeroAddress.parse(input.readUTF()))
            val key = store.getKey(address.alias, null) as SecretKey
            val size = input.readInt()
            require(size in 29..8192)
            val bytes = ByteArray(size)
            input.readFully(bytes)
            Envelope.open(address, bytes, key)
        }
    }

    fun save(session: Session) {
        val alias = session.address.alias
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build()
        val key = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec) }.generateKey()
        val sealed = Envelope.seal(session, key)
        val raw = file.startWrite()
        try {
            DataOutputStream(raw).apply {
                writeUTF(session.address.text)
                writeInt(sealed.size)
                write(sealed)
                flush()
            }
            file.finishWrite(raw)
        } catch (e: Exception) {
            file.failWrite(raw)
            throw e
        }
    }

    fun clear() {
        val keys = store
        keys.aliases().toList().filter { it.startsWith("zero.session.") }.forEach(keys::deleteEntry)
        file.delete()
        check(!file.baseFile.exists())
    }
}
