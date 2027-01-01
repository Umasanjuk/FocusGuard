package com.focusguard.app.data

import java.util.Base64
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import org.junit.Assert.*
import org.junit.Test

class ContactVaultTest {
    private val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
    private val blank = listOf("Test User", "", "")
    private val full = listOf("Test User", "user@example.org", "+919999999999")
    private fun seal(fields: List<String>) = ContactVault.cryptFields(fields, true, key)
    private fun open(fields: List<String>) = ContactVault.cryptFields(fields, false, key)

    @Test fun independentContactsAndFreshIvs() {
        for (email in listOf("", full[1])) for (phone in listOf("", full[2])) {
            val fields = listOf(full[0], email, phone)
            val first = seal(fields)
            val second = seal(fields)
            assertEquals(fields, open(first))
            assertEquals(fields, open(second))
            for (i in fields.indices) {
                assertNotEquals(first[i].take(16), second[i].take(16))
                assertFalse(first[i].contains(ContactVault.ABSENT))
            }
        }
    }

    @Test fun legacyNoWrapFormatStillOpens() {
        val legacy = full.mapIndexed { index, value ->
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key)
            cipher.updateAAD("contact.v1.$index".toByteArray())
            Base64.getEncoder().encodeToString(cipher.iv + cipher.doFinal(value.toByteArray()))
        }
        assertEquals(full, open(legacy))
        assertEquals(full, open(seal(open(legacy))))
    }

    @Test fun rejectsReservedTextAndEmptyName() {
        for (i in full.indices) {
            assertThrows(IllegalArgumentException::class.java) {
                seal(full.toMutableList().apply { set(i, ContactVault.ABSENT) })
            }
        }
        assertThrows(IllegalArgumentException::class.java) { seal(listOf(" ", "", "")) }
    }

    @Test fun authenticationFailureNeverBecomesMissing() {
        val fields = seal(blank)
        assertThrows(AEADBadTagException::class.java) {
            open(listOf(fields[0], fields[2], fields[1]))
        }
        val bytes = Base64.getDecoder().decode(fields[1])
        bytes[12] = (bytes[12].toInt() xor 1).toByte()
        assertThrows(AEADBadTagException::class.java) {
            open(listOf(fields[0], Base64.getEncoder().encodeToString(bytes), fields[2]))
        }
    }
}
