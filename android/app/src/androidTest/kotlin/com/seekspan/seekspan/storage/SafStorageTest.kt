package com.seekspan.seekspan.storage

import android.content.Intent
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.CancellationSignal
import android.os.Bundle
import android.provider.DocumentsContract as DC
import android.provider.DocumentsContract.Document as Doc
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.Executors

class SafStorageTest {
    private val tree = DC.buildTreeDocumentUri(AUTHORITY, "root")
    private fun row(id: Any?, name: String = "file.TXT", mime: String = "text/plain",
                    size: Long? = null, modified: Long? = null, flags: Int? = 0) =
        arrayOf(id, name, mime, size, modified, flags)
    private fun dir(id: String) = row(id, id, Doc.MIME_TYPE_DIR)

    private inner class Fixture {
        val children = mutableMapOf<String, () -> List<Array<Any?>>>()
        var root: List<Array<Any?>> = listOf(dir("root"))
        var grant = true
        var leases = 0
        val cursors = mutableListOf<Cursor>()
        var hook: ((CancellationSignal) -> Unit)? = null
        val scan = SafScanSession(tree.toString(), Uri::parse, {
            if (!grant) throw SecurityException()
            leases++
        }, { leases-- }, { grant }) { uri, signal ->
            val cursor = MatrixCursor(columns)
            val rows = if (uri.lastPathSegment == "children") {
                hook?.invoke(signal)
                children[DC.getDocumentId(uri)]?.invoke() ?: emptyList()
            } else root
            rows.forEach { cursor.addRow(it) }
            cursors.add(cursor)
            cursor
        }

        fun finish(): List<Map<String, Any?>> {
            val pages = mutableListOf<Map<String, Any?>>()
            while (!scan.finished && pages.size < 1000) pages.add(scan.next())
            assertTrue(scan.finished)
            assertEquals(0, leases)
            assertTrue(cursors.all { it.isClosed })
            return pages
        }
    }

    @Test fun sharingProbeChecksOnlyTheDirectoryAndReleasesItsLease() {
        val f = Fixture()
        f.hook = { fail("unexpected child query") }
        f.scan.use { it.validateRoot() }
        assertEquals(0, f.leases)
        assertTrue(f.cursors.single().isClosed)
        for (bad in listOf(Fixture().apply { grant = false }, Fixture().apply { root = emptyList() },
                Fixture().apply { root = listOf(dir("other")) }, Fixture().apply { root = listOf(row("root")) })) {
            assertTrue(runCatching { bad.scan.use { it.validateRoot() } }.isFailure)
            assertEquals(0, bad.leases)
        }
    }

    @Test fun emptyAndDeletedRoots() {
        assertEquals("complete", Fixture().finish().single()["status"])
        val deleted = Fixture().apply { root = emptyList() }.finish().single()
        assertEquals("rootFailed", deleted["status"])
        assertEquals(listOf("validateRoot", "disappeared"), deleted["terminal"])
        assertEquals("rootFailed", Fixture().apply { grant = false }.finish().single()["status"])
    }

    @Test fun nestedMetadataAndBoundedPages() {
        val f = Fixture()
        f.children["root"] = { listOf(dir("nested"), row("same1", "雪.TXT", size = 0, modified = 0),
            row("virtual", flags = Doc.FLAG_VIRTUAL_DOCUMENT), row("partial", flags = Doc.FLAG_PARTIAL)) }
        f.children["nested"] = { listOf(row("same2", "雪.TXT", modified = 987),
            row("slashes", "../unsafe")) + (1..70).map { row("n$it") } }
        val pages = f.finish()
        assertTrue(pages.size > 1)
        assertEquals(1, pages.count { it["status"] != null })
        val files = pages.flatMap { p ->
            val rows = p["files"] as List<*>
            assertTrue(rows.size <= 32)
            rows.map { it as Map<*, *> }
        }
        val names = files.filter { it["name"] == "雪.TXT" }
        assertEquals(setOf("nested/雪.TXT", "雪.TXT"), names.map { it["path"] }.toSet())
        assertEquals(2, names.map { it["uri"] }.distinct().size)
        assertEquals(setOf(null, 0L), names.map { it["size"] }.toSet())
        assertEquals(setOf(987L, null), names.map { it["modified"] }.toSet())
        assertNull(files.single { it["name"] == "../unsafe" }["path"])
        assertEquals(listOf(73, 2, 2, 0, 0), pages.last()["progress"])
    }

    @Test fun badRowsCyclesAndFailedSubtreePreserveSiblings() {
        val f = Fixture()
        f.children["root"] = { listOf(dir("root"), row(null), row("a"), row("a"), dir("bad"), row("b")) }
        f.children["bad"] = { throw IllegalStateException("private provider detail") }
        val page = f.finish().single()
        assertEquals("incomplete", page["status"])
        assertEquals(listOf(2, 2, 0, 1, 4), page["progress"])
        assertFalse(page["issues"].toString().contains("private"))
    }

    @Test fun queryFailureAndRevocationCannotComplete() {
        val f = Fixture()
        f.children["root"] = { throw IllegalStateException() }
        assertEquals("rootFailed", f.finish().single()["status"])
        val revoked = Fixture()
        revoked.children["root"] = { (1..80).map { row("id$it") } }
        assertNull(revoked.scan.next()["status"])
        revoked.grant = false
        val last = revoked.finish().single()
        assertEquals("incomplete", last["status"])
        assertEquals(listOf("enumerateDirectory", "accessDenied"), last["terminal"])
    }

    @Test fun cancellationInterruptsQueryAndClosesAncestors() {
        val f = Fixture()
        val entered = CountDownLatch(1)
        val interrupted = CountDownLatch(1)
        f.hook = { signal ->
            signal.setOnCancelListener { interrupted.countDown() }
            entered.countDown()
            check(interrupted.await(5, TimeUnit.SECONDS))
            signal.throwIfCanceled()
        }
        val worker = Executors.newSingleThreadExecutor()
        try {
            val future = worker.submit<Map<String, Any?>> { f.scan.next() }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            f.scan.signal.cancel()
            assertEquals("cancelled", future.get(5, TimeUnit.SECONDS)["status"])
            f.scan.close()
            assertEquals(0, f.leases)
            assertTrue(f.cursors.all { it.isClosed })
        } finally { worker.shutdownNow() }
    }

    @Test fun nullLoadingAndErrorCursorsCannotProveAnEmptyDirectory() {
        for (mode in listOf("null", "loading", "error")) {
            val opened = mutableListOf<Cursor>()
            val scan = SafScanSession(tree.toString(), Uri::parse, {}, {}, { true }) { uri, _ ->
                if (uri.lastPathSegment != "children") {
                    MatrixCursor(columns).apply { addRow(dir("root")); opened.add(this) }
                } else if (mode == "null") null else {
                    MatrixCursor(columns).apply {
                        extras = Bundle().apply {
                            if (mode == "loading") putBoolean(DC.EXTRA_LOADING, true)
                            else putString(DC.EXTRA_ERROR, "private detail")
                        }
                        opened.add(this)
                    }
                }
            }
            val page = scan.next()
            assertEquals("rootFailed", page["status"])
            assertEquals(listOf("enumerateDirectory", "ioFailure"), page["terminal"])
            assertTrue(opened.all { it.isClosed })
        }
    }

    @Test fun excessiveDepthAndUnusableMetadataAreReported() {
        val deep = Fixture()
        var parent = "root"
        for (level in 1..40) {
            val child = "dir$level"
            deep.children[parent] = { listOf(dir(child)) }
            parent = child
        }
        assertEquals("incomplete", deep.finish().last()["status"])
        val malformed = Fixture()
        malformed.children["root"] = { listOf(row("missingFlags", flags = null), row("negative", size = -1)) }
        val last = malformed.finish().last()
        assertEquals("incomplete", last["status"])
        assertEquals(listOf(0, 1, 0, 0, 2), last["progress"])
    }

    @Test fun permissionFlagsOwnershipAndRelease() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val uri = DC.buildTreeDocumentUri(AUTHORITY, "synthetic-" + UUID.randomUUID())
        var held = false
        var canTake = false
        val manager = SafPermissionManager(context, { held }, {
            if (!canTake) throw SecurityException()
            held = true
        }, { held = false })
        val raw = uri.toString()
        fun fails(code: String, block: () -> Unit) {
            try { block(); fail("Expected rejection") } catch (e: SafFailure) { assertEquals(code, e.code) }
        }
        val both = READ or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
        fails("unsupportedProvider") { manager.tree("content://other/tree/root") }
        fails("invalidRoot") { manager.tree("content://$AUTHORITY/document/x") }
        fails("accessDenied") { manager.acquire(raw, 0, "a") }
        fails("temporaryGrant") { manager.acquire(raw, READ, "a") }
        fails("persistenceFailed") { manager.acquire(raw, both, "a") }
        canTake = true
        assertEquals(raw, manager.acquire(raw, both, "a"))
        manager.acquire(raw, READ, "b")
        assertTrue(manager.ownedRead(uri, "a"))
        assertFalse(manager.ownedRead(uri, "stranger"))
        assertEquals("retained", manager.release(raw, "a"))
        assertFalse(manager.ownedRead(uri, "a"))
        assertTrue(manager.ownedRead(uri, "b"))
        manager.lease(uri)
        fails("busy") { manager.release(raw, "b") }
        manager.endLease(uri)
        assertEquals("released", manager.release(raw, "b"))
        assertFalse(held)
        held = true // A grant created by another owner predates our ledger.
        manager.acquire(raw, both, "c")
        assertEquals("retained", manager.release(raw, "c"))
        assertTrue(held)
    }
}
