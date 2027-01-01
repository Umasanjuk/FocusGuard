package com.focusguard.app.data

import java.sql.DriverManager
import java.sql.SQLException
import javax.crypto.KeyGenerator
import org.junit.Assert.*
import org.junit.Test

// Host-only JVM test with SQLite JDBC. The production profile table separately
// enforces one profile per installation, so isolate its email column constraint.
class ContactVaultSqliteTest {
    @Test fun distinctEncryptedMissingEmailsRespectUniqueIndex() {
        val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
        val fields = listOf("Test", "", "")
        DriverManager.getConnection("jdbc:sqlite::memory:").use { db ->
            db.createStatement().use { it.execute("CREATE TABLE contacts(email TEXT NOT NULL UNIQUE)") }
            db.prepareStatement("INSERT INTO contacts VALUES(?)").use { insert ->
                repeat(2) {
                    val encrypted = ContactVault.cryptFields(fields, true, key)
                    assertEquals(fields, ContactVault.cryptFields(encrypted, false, key))
                    insert.setString(1, encrypted[1])
                    assertEquals(1, insert.executeUpdate())
                }
                assertThrows(SQLException::class.java) { insert.executeUpdate() }
            }
        }
    }
}
