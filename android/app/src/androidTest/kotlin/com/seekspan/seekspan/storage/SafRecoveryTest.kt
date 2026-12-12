package com.seekspan.seekspan.storage

import android.content.Context
import android.content.Intent
import android.provider.DocumentsContract
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import java.util.UUID

class SafRecoveryTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val name = "fixture-" + UUID.randomUUID()
    private val prefs = context.getSharedPreferences(name, Context.MODE_PRIVATE)
    private val uri = DocumentsContract.buildTreeDocumentUri(AUTHORITY, name)
    private val raw = uri.toString()
    private val flags = READ or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
    private val owner = "index-" + "a".repeat(32)
    private val db = "fixture.db"
    private var held = false
    private var drops = 0
    private var failSave = false
    private var failDrop = false
    private var interrupt = false

    private fun manager() = SafPermissionManager(context, { held }, {
        assertTrue(prefs.contains("!index"))
        held = true
    }, {
        if (failDrop) throw SecurityException()
        held = false
        drops++
        if (interrupt) throw IllegalStateException()
    }, name) { editor ->
        // Model commit returning false even though the process cache changed.
        editor.commit() && !failSave
    }

    private fun SafPermissionManager.finish(decision: String = "release") =
        settle(db, pending(db)!!.getValue("token"), decision)

    private fun rejects(code: String, block: () -> Unit) {
        try { block(); fail("Expected rejection") }
        catch (error: SafFailure) { assertEquals(code, error.code) }
    }

    @After fun clean() { context.deleteSharedPreferences(name) }

    @Test fun abandonedClaimAndRepeatedRecovery() {
        manager().acquire(raw, flags, owner, db)
        assertTrue(held)
        assertEquals("released", manager().finish())
        assertFalse(held)
        assertNull(manager().pending(db))
        assertEquals(1, drops)
    }

    @Test fun registeredAndInterruptedRemovalBeforeCommitKeepTheGrant() {
        manager().acquire(raw, flags, owner, db)
        assertEquals("retained", manager().finish("keep"))
        manager().prepareRemoval(db, raw, owner)
        assertEquals("remove", manager().pending(db)!!["kind"])
        manager().finish("keep")
        assertTrue(manager().ownedRead(uri, owner))
        assertEquals(0, drops)
    }

    @Test fun duplicateAndSharedGrantProtectOtherOwner() {
        val m = manager()
        m.acquire(raw, flags, owner, db)
        m.finish("keep")
        m.acquire(raw, READ, "another")
        m.acquire(raw, READ, "another")
        m.prepareRemoval(db, raw, owner)
        assertEquals("retained", manager().finish())
        assertTrue(m.ownedRead(uri, "another"))
        assertFalse(m.ownedRead(uri, owner))
        assertEquals("released", m.release(raw, "another"))
    }

    @Test fun unknownPriorReadAndOwnerlessRegistrationStayProtected() {
        held = true
        manager().acquire(raw, READ, owner, db)
        assertEquals("retained", manager().finish())
        assertTrue(held)
        assertEquals(0, drops)
        prefs.edit().clear().commit()
        held = false
        manager().acquire(raw, flags, owner, db)
        assertEquals("retained", manager().finish("shared"))
        assertTrue(held)
    }

    @Test fun leaseAndReleaseFailureLeaveReplayableIntent() {
        val m = manager()
        m.acquire(raw, flags, owner, db)
        m.lease(uri)
        try { rejects("busy") { manager().finish() } } finally { m.endLease(uri) }
        failDrop = true
        try { manager().finish(); fail() } catch (_: SecurityException) {}
        assertTrue(m.ownedRead(uri, owner))
        failDrop = false
        assertEquals("released", manager().finish())
        assertEquals(1, drops)
    }

    @Test fun interruptAfterOsReleaseBeforeLedgerCommit() {
        manager().acquire(raw, flags, owner, db)
        manager().finish("keep")
        manager().prepareRemoval(db, raw, owner)
        interrupt = true
        try { manager().finish(); fail() } catch (_: IllegalStateException) {}
        assertFalse(held)
        assertNotNull(manager().pending(db))
        assertEquals("absent", manager().finish())
        assertNull(manager().pending(db))
        assertEquals(1, drops)
    }

    @Test fun failedPersistenceStopsAcquisitionAndBlocksOtherEnginesUntilSynced() {
        failSave = true
        rejects("persistenceFailed") { manager().acquire(raw, flags, owner, db) }
        assertFalse(held)
        rejects("persistenceFailed") { manager().pending(db) }
        failSave = false
        assertEquals("absent", manager().finish())
        assertEquals(0, drops)
    }

    @Test fun lossOfPreexistingMarkerCannotTurnUnknownReadIntoManagedRead() {
        held = true
        manager().acquire(raw, flags, owner, db)
        val key = prefs.all.keys.single { it.length == 64 }
        prefs.edit().putStringSet(key, setOf(owner)).commit()
        rejects("invalidRegistry") { manager().finish() }
        assertTrue(held)
        assertEquals(0, drops)
    }

    @Test fun malformedOrStaleRecordsCannotRelease() {
        val m = manager()
        m.acquire(raw, flags, owner, db)
        rejects("cleanupPending") { manager().acquire(raw, flags, owner, db) }
        rejects("invalidRegistry") { manager().pending("other.db") }
        rejects("invalidRegistry") { m.settle(db, "stale", "release") }
        val key = prefs.all.keys.single { it.length == 64 }
        prefs.edit().putStringSet(key, setOf("other")).commit()
        rejects("invalidRegistry") { manager().pending(db) }
        prefs.edit().putStringSet(key, setOf(owner, "bad owner")).commit()
        rejects("invalidRegistry") { manager().pending(db) }
        prefs.edit().putString("!index", "broken").commit()
        rejects("invalidRegistry") { manager().pending(db) }
        assertTrue(held)
        assertEquals(0, drops)
    }
}
