package com.seekspan.seekspan.storage

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.provider.DocumentsContract
import java.security.MessageDigest
import java.util.UUID

internal class SafFailure(val code: String) : RuntimeException()
internal fun fail(code: String): Nothing = throw SafFailure(code)

internal const val AUTHORITY = "com.android.externalstorage.documents"
internal const val READ = Intent.FLAG_GRANT_READ_URI_PERMISSION

internal class SafPermissionManager(
    private val context: Context,
    private val hasRead: (Uri) -> Boolean = { tree ->
        context.contentResolver.persistedUriPermissions.any { it.uri == tree && it.isReadPermission }
    },
    private val takeRead: (Uri) -> Unit = { context.contentResolver.takePersistableUriPermission(it, READ) },
    private val dropRead: (Uri) -> Unit = { context.contentResolver.releasePersistableUriPermission(it, READ) },
    private val preferenceName: String = "saf_owners",
    private val commit: (SharedPreferences.Editor) -> Boolean = { it.commit() },
) {
    private val owners by lazy { context.getSharedPreferences(preferenceName, Context.MODE_PRIVATE) }

    companion object {
        // Android grants belong to the application UID, including other Flutter engines.
        private val leases = mutableMapOf<Uri, Int>()
        private val dirty = mutableSetOf<String>()
        private const val INTENT = "!index"
        private val indexOwner = Regex("index-[0-9a-f]{32}")
        private val validOwner = Regex("[a-zA-Z0-9_.-]{1,128}")
        private const val UNMANAGED = "!preexisting"
    }

    fun tree(raw: String): Uri {
        if (raw.length !in 1..16384) fail("invalidRoot")
        val uri = Uri.parse(raw)
        if (uri.scheme != "content" || uri.authority != AUTHORITY) fail("unsupportedProvider")
        val parts = uri.pathSegments
        if (parts.size != 2 || parts[0] != "tree" || parts[1].length !in 1..4096 ||
            DocumentsContract.buildTreeDocumentUri(AUTHORITY, parts[1]) != uri) fail("invalidRoot")
        @Suppress("DEPRECATION")
        val info = context.packageManager.resolveContentProvider(AUTHORITY, 0)
        if (info?.packageName != "com.android.externalstorage" ||
            info.applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM == 0) fail("unsupportedProvider")
        return uri
    }

    fun persisted(tree: Uri) = hasRead(tree)

    // commit() may update the process cache even on failure. Force a new disk
    // write before any engine can rely on that cache again.
    private fun save(editor: SharedPreferences.Editor) {
        dirty.add(preferenceName)
        if (!commit(editor)) fail("persistenceFailed")
        dirty.remove(preferenceName)
    }

    private fun sync() {
        if (preferenceName in dirty) save(owners.edit().putString("!sync", UUID.randomUUID().toString()))
    }

    private fun digest(text: String) = MessageDigest.getInstance("SHA-256")
        .digest(text.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

    private fun claims(tree: Uri): MutableSet<String> {
        sync()
        val key = digest(tree.toString())
        val set = owners.getStringSet(key, null) ?: return mutableSetOf()
        if (set.size !in 1..1024 || set.any { it != UNMANAGED && !validOwner.matches(it) }) fail("invalidRegistry")
        return set.toMutableSet()
    }

    fun ownedRead(tree: Uri, owner: String) = synchronized(leases) {
        persisted(tree) && owner in claims(tree)
    }

    private fun requireIdle() {
        sync()
        if (owners.contains(INTENT)) fail("cleanupPending")
    }

    // Bind the decision to this attempt and the entire set, including the
    // pre-existing marker. No ledger mutations are admitted while it is pending.
    private fun token(body: String, known: Set<String>) =
        digest(body + "|" + known.sorted().joinToString(","))

    private fun record(
        editor: SharedPreferences.Editor, kind: String, database: String,
        owner: String, tree: Uri, known: Set<String>
    ) {
        if (!indexOwner.matches(owner)) fail("invalidRegistry")
        val body = listOf(kind, digest(database), owner, UUID.randomUUID(), tree).joinToString("|")
        editor.putString(INTENT, token(body, known) + "|" + body)
    }

    fun acquire(raw: String, flags: Int, owner: String, database: String? = null): String = synchronized(leases) {
        requireIdle()
        val tree = tree(raw)
        if (flags and READ == 0) fail("accessDenied")
        val held = persisted(tree)
        val known = claims(tree)
        if (held && known.isEmpty()) known.add(UNMANAGED)
        if (!held && flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION == 0) fail("temporaryGrant")
        if (database != null && owner in known) fail("invalidRegistry")
        known.add(owner)
        if (known.size > 1024) fail("invalidRegistry")
        val edit = owners.edit().putStringSet(digest(raw), known)
        // Record prior ownership and the fresh claim BEFORE crossing into Android.
        if (database != null) {
            record(edit, "add", database, owner, tree, known)
            save(edit)
        }
        if (!held) {
            try {
                takeRead(tree)
            } catch (_: SecurityException) {
                fail("persistenceFailed")
            }
            if (!persisted(tree)) fail("persistenceFailed")
        }
        if (database == null) save(edit)
        raw
    }

    fun prepareRemoval(database: String, raw: String, owner: String) = synchronized(leases) {
        requireIdle()
        val tree = tree(raw)
        val edit = owners.edit()
        record(edit, "remove", database, owner, tree, claims(tree))
        save(edit)
    }

    fun pending(database: String): Map<String, String>? = synchronized(leases) {
        sync()
        val value = owners.getString(INTENT, null) ?: return@synchronized null
        if (value.length > 16640) fail("invalidRegistry")
        val parts = value.split('|', limit = 6)
        if (parts.size != 6 || parts[1] !in listOf("add", "remove") ||
            parts[2] != digest(database) || !indexOwner.matches(parts[3])) fail("invalidRegistry")
        val known = claims(tree(parts[5]))
        if (parts[0] != token(value.substringAfter('|'), known) ||
            (parts[1] == "add" && parts[3] !in known)) fail("invalidRegistry")
        mapOf("token" to parts[0], "owner" to parts[3], "tree" to parts[5], "kind" to parts[1])
    }

    fun settle(database: String, token: String, decision: String, sessionTree: String? = null): String =
        synchronized(leases) {
            val op = pending(database) ?: fail("invalidRegistry")
            if (op["token"] != token) fail("invalidRegistry")
            val edit = owners.edit().remove(INTENT)
            val raw = op.getValue("tree")
            val tree = tree(raw)
            when (decision) {
                "keep" -> {
                    save(edit)
                    "retained"
                }
                "shared", "release" -> {
                    if (sessionTree == raw || leases.containsKey(tree)) fail("busy")
                    releaseClaim(tree, op.getValue("owner"), edit, decision == "shared")
                }
                else -> fail("invalidArgument")
            }
        }

    fun release(raw: String, owner: String): String = synchronized(leases) {
        requireIdle()
        releaseClaim(tree(raw), owner, owners.edit(), false)
    }

    private fun releaseClaim(tree: Uri, owner: String, edit: SharedPreferences.Editor, protect: Boolean): String {
        val known = claims(tree)
        val held = persisted(tree)
        if (!known.remove(owner)) {
            // An absent claim is never proof of exclusive ownership.
            save(edit)
            return if (held) "retained" else "absent"
        }
        val key = digest(tree.toString())
        if (protect && known.isEmpty() && held) known.add(UNMANAGED)
        if (known.isNotEmpty()) {
            save(edit.putStringSet(key, known))
            return "retained"
        }
        if (leases.containsKey(tree)) fail("busy")
        if (held) {
            dropRead(tree)
            if (persisted(tree)) fail("releaseFailed")
        }
        // A crash before this commit leaves the exact intent for replay.
        save(edit.remove(key))
        return if (held) "released" else "absent"
    }

    fun leaseOwned(tree: Uri, owner: String) = synchronized(leases) {
        if (!ownedRead(tree, owner)) fail("accessDenied")
        lease(tree)
    }

    fun lease(tree: Uri) = synchronized(leases) {
        if (!persisted(tree)) fail("accessDenied")
        leases[tree] = (leases[tree] ?: 0) + 1
    }

    fun endLease(tree: Uri) = synchronized(leases) {
        val count = leases.getValue(tree)
        if (count == 1) leases.remove(tree) else leases[tree] = count - 1
    }
}
