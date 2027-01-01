package com.focusguard.app.data

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Separate authenticated fields so profile details never enter SQLite in clear text. */
object ContactVault {
    private const val ALIAS = "focusguard.contacts.v1"
    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private const val SESSION = "focusguard.cloud.v1"
    private const val DIAL = "focusguard.dial.v1"
    fun dial(value: String, seal: Boolean) = crypt(listOf(value), seal, DIAL).single()
    private const val PROFILE = "focusguard.display.v1"
    fun display(value:String, seal:Boolean) = crypt(listOf(value), seal, PROFILE).single()
    fun clear() { store().apply { deleteEntry(ALIAS); deleteEntry(SESSION); deleteEntry(DIAL); deleteEntry(PROFILE) } }

    fun session(value: String, seal: Boolean) = crypt(listOf(value), seal, SESSION).single()

    fun transform(values: List<String>, seal: Boolean): List<String> {
        require(values.size == 3)
        return crypt(values, seal, ALIAS)
    }

    private fun crypt(values: List<String>, seal: Boolean, alias: String): List<String> {
        val key = store().getKey(alias, null) as? SecretKey ?: run {
            check(seal) { "Profile key unavailable" }
            KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
                init(KeyGenParameterSpec.Builder(alias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256).build())
                generateKey()
            }
        }
        return cryptFields(values, seal, key, alias)
    }

    // Bytes outside valid UTF-8 distinguish absence from every legacy string.
    internal const val ABSENT = "focusguard:contact:absent:v1"
    private val missing = byteArrayOf(0xff.toByte()) + ABSENT.toByteArray()

    internal fun cryptFields(
        values: List<String>, seal: Boolean, key: SecretKey, alias: String = ALIAS
    ): List<String> {
        if (alias == ALIAS) require(values.size == 3)
        return values.mapIndexed { index, value ->
            val optional = alias == ALIAS && index in 1..2
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val field = (if (alias == ALIAS) "contact.v1.$index" else alias).toByteArray()
            if (seal) {
                if (alias == ALIAS) require(value.trim() != ABSENT)
                val payload = if (optional && value.isBlank()) missing else {
                    require(value.isNotBlank())
                    value.toByteArray()
                }
                cipher.init(Cipher.ENCRYPT_MODE, key)
                cipher.updateAAD(field)
                check(cipher.iv.size == 12)
                Base64.getEncoder().encodeToString(cipher.iv + cipher.doFinal(payload))
            } else {
                val bytes = Base64.getDecoder().decode(value)
                cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
                cipher.updateAAD(field)
                val payload = cipher.doFinal(bytes, 12, bytes.size - 12)
                if (optional && payload.contentEquals(missing)) "" else
                    payload.decodeToString(throwOnInvalidSequence = true).also { require(it.isNotBlank()) }
            }
        }
    }
}
