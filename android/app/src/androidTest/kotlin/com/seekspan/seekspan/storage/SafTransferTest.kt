package com.seekspan.seekspan.storage

import android.content.Intent
import android.database.MatrixCursor
import android.provider.DocumentsContract as DC
import android.provider.DocumentsContract.Document as Doc
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import java.security.MessageDigest
import java.util.UUID

class SafTransferTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val tree = DC.buildTreeDocumentUri(AUTHORITY, "fixture-" + UUID.randomUUID())

    @Test fun rejectsAnotherTreeAndNoncanonicalMapping() {
        val child = DC.buildDocumentUriUsingTree(tree, "opaque / child")
        assertEquals(child, checkedDocument(tree, child.toString()))
        for (bad in listOf(DC.buildDocumentUriUsingTree(tree, DC.getTreeDocumentId(tree)),
            DC.buildDocumentUriUsingTree(DC.buildTreeDocumentUri(AUTHORITY, "other"), "opaque / child"),
            child.buildUpon().appendQueryParameter("x", "y").build())) {
            assertTrue(runCatching { checkedDocument(tree, bad.toString()) }.isFailure)
        }
    }

    @Test fun virtualPartialDeletedAndChangedAreDenied() {
        val expected = mapOf("name" to "星.txt", "mime_type" to "text/plain", "size_bytes" to 3, "modified_at" to 20L)
        fun verify(flags: Int, id: String = "doc", size: Long = 3, mime: String = "text/plain") {
            MatrixCursor(columns).use {
                it.addRow(arrayOf<Any?>(id, "星.txt", mime, size, 20L, flags))
                verifyDocument(it, "doc", expected)
            }
        }
        verify(0)
        for (flag in listOf(Doc.FLAG_VIRTUAL_DOCUMENT, Doc.FLAG_PARTIAL)) {
            assertTrue(runCatching { verify(flag) }.isFailure)
        }
        assertTrue(runCatching { verify(0, id = "other") }.isFailure)
        assertTrue(runCatching { verify(0, size = 2) }.isFailure)
        assertTrue(runCatching { verify(0, mime = Doc.MIME_TYPE_DIR) }.isFailure)
        MatrixCursor(columns).use { assertTrue(runCatching { verifyDocument(it, "doc", expected) }.isFailure) }
    }

    @Test fun lossDuringActiveLeaseDoesNotPreserveReadAuthority() {
        var held = false
        val manager = SafPermissionManager(context, { held }, { held = true }, { held = false },
            preferenceName = "test-" + UUID.randomUUID())
        manager.acquire(tree.toString(), READ or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION, "owner")
        manager.leaseOwned(tree, "owner")
        try {
            assertTrue(manager.ownedRead(tree, "owner"))
            held = false
            assertFalse(manager.ownedRead(tree, "owner"))
            assertTrue(runCatching { manager.leaseOwned(tree, "owner") }.isFailure)
        } finally {
            manager.endLease(tree)
        }
        assertEquals("absent", manager.release(tree.toString(), "owner"))
    }

    @Test fun leasedReadNeedsBothPersistedPermissionAndOwner() {
        var held = false
        val manager = SafPermissionManager(context, { held }, { held = true }, { held = false },
            preferenceName = "test-" + UUID.randomUUID())
        manager.acquire(tree.toString(), READ or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION, "owner")
        assertTrue(runCatching { manager.leaseOwned(tree, "other") }.isFailure)
        manager.leaseOwned(tree, "owner")
        assertTrue(runCatching { manager.release(tree.toString(), "owner") }.isFailure)
        manager.endLease(tree)
        held = false
        assertTrue(runCatching { manager.leaseOwned(tree, "owner") }.isFailure)
    }

    @Test fun privateStagingRejectsOverrunShortWriteAndMissingProvider() {
        SafDestination(context, "sample.dat", 1).use {
            assertTrue(runCatching { it.write(ByteArray(2)) }.isFailure)
            assertTrue(runCatching { it.finish() }.isFailure)
            it.write(byteArrayOf(42))
            assertArrayEquals(MessageDigest.getInstance("SHA-256").digest(byteArrayOf(42)), it.finish())
            assertTrue(runCatching { it.publish() }.isFailure)
            // Real resolver, nonexistent provider. No permission or public file.
            it.tree = DC.buildTreeDocumentUri("com.seekspan.invalid.fixture", "fake")
            assertTrue(runCatching { it.publish() }.isFailure)
        }
        SafDestination(context, "empty", 0).use {
            assertArrayEquals(MessageDigest.getInstance("SHA-256").digest(), it.finish())
        }
    }
}
