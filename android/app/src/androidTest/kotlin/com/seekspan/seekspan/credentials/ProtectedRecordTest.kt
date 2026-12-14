package com.seekspan.seekspan.credentials

import android.util.Base64
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.security.KeyFactory
import java.security.KeyStore
import java.security.MessageDigest
import java.security.spec.X509EncodedKeySpec
import java.util.UUID

class ProtectedRecordTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val scope = UUID.randomUUID().toString()
    private val alias = "seekspan.identity.v1.$scope"
    private val data = ByteArray(65) { it.toByte() }
    private val keys get() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private fun file(suffix: String = "") = File(context.noBackupFilesDir, alias + suffix)
    private fun store() = ProtectedRecord(context, scope)

    @After fun cleanup() {
        keys.deleteEntry(alias)
        for (suffix in listOf("", ".pending", ".created", ".creating")) file(suffix).delete()
    }

    @Test fun firstWriterAndNoBackup() {
        assertNull(store().access(null))
        assertArrayEquals(data, store().access(data))
        assertArrayEquals(data, store().access(ByteArray(65)))
        assertFalse(file().readBytes().contentEquals(data))
        assertNull(keys.getKey(alias, null).encoded)
    }

    @Test fun tornWriteDoesNotReplaceIdentity() {
        store().access(data)
        val damaged = file().readBytes().dropLast(1).toByteArray()
        file().writeBytes(damaged)
        assertThrows(IllegalStateException::class.java) { store().access(data) }
        assertArrayEquals(damaged, file().readBytes())
    }

    @Test fun alteredTagRejected() {
        store().access(data)
        val damaged = file().readBytes()
        damaged[damaged.lastIndex] = damaged.last().inc()
        file().writeBytes(damaged)
        assertTrue(runCatching { store().access(data) }.isFailure)
        assertArrayEquals(damaged, file().readBytes())
    }

    @Test fun missingKeyRejected() {
        store().access(data)
        keys.deleteEntry(alias)
        assertThrows(IllegalStateException::class.java) { store().access(data) }
        assertFalse(keys.containsAlias(alias))
    }

    @Test fun missingCommittedRecordRejected() {
        store().access(data)
        assertTrue(file().delete())
        assertThrows(IllegalStateException::class.java) { store().access(data) }
    }

    @Test fun survivingAliasAloneFailsClosed() {
        store().access(data)
        assertTrue(file().delete())
        assertTrue(file(".created").delete())
        assertThrows(IllegalStateException::class.java) { store().access(null) }
        assertThrows(IllegalStateException::class.java) { store().access(data) }
    }

    @Test fun recoverSealedPendingRecord() {
        store().access(data)
        assertTrue(file(".created").delete())
        assertTrue(file().renameTo(file(".pending")))
        assertArrayEquals(data, store().access(null))
        assertTrue(file().exists())
    }

    @Test fun multicastLockReleasedAndReusable() {
        val lock = DiscoveryLock()
        try {
            repeat(2) {
                lock.acquire(context)
                assertTrue(lock.held)
                assertThrows(IllegalStateException::class.java) { lock.acquire(context) }
                lock.release()
                lock.release()
                assertFalse(lock.held)
            }
        } finally {
            lock.release()
        }
    }

    @Test fun windowsSpkiRoundTrip() {
        val bytes = Base64.decode("MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEC8NtV+MCZN2EB1hvEpPxF30dNugvdiWqgUXx2Dc029jG79ccKRhGch1P/xIDfREW19R3+1i/Yk0kPFA8zTN4hg==", Base64.NO_WRAP)
        val key = KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(bytes))
        assertArrayEquals(bytes, key.encoded)
        val digest = MessageDigest.getInstance("SHA-256").digest(key.encoded)
        assertEquals("93b640c00be431108b4c0c2ae5edb3c74450895090925400e02daeee0b1b28bf",
            digest.joinToString("") { "%02x".format(it) })
    }
}
