package com.seekspan.seekspan.storage

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.provider.DocumentsContract
import java.security.MessageDigest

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
) {
    private val owners = context.getSharedPreferences("saf_owners", Context.MODE_PRIVATE)

    companion object {
        // Android grants belong to the application UID, including other Flutter engines.
        private val leases = mutableMapOf<Uri, Int>()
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

    fun ownedRead(tree: Uri, owner: String) = synchronized(leases) {
        persisted(tree) && owners.getStringSet(key(tree), null)?.contains(owner) == true
    }

    private fun key(uri: Uri) = MessageDigest.getInstance("SHA-256")
        .digest(uri.toString().toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

    fun acquire(raw: String, flags: Int, owner: String): String = synchronized(leases) {
        val tree = tree(raw)
        if (flags and READ == 0) fail("accessDenied")
        val key = key(tree)
        val held = persisted(tree)
        val known = owners.getStringSet(key, null)?.toMutableSet() ?: mutableSetOf()
        if (held && known.isEmpty()) known.add(UNMANAGED)
        if (!held) {
            if (flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION == 0) fail("temporaryGrant")
            try {
                takeRead(tree)
            } catch (_: SecurityException) {
                fail("persistenceFailed")
            }
            if (!persisted(tree)) fail("persistenceFailed")
        }
        known.add(owner)
        if (!owners.edit().putStringSet(key, known).commit()) fail("persistenceFailed")
        tree.toString()
    }

    fun release(raw: String, owner: String): String = synchronized(leases) {
        val tree = tree(raw)
        val key = key(tree)
        val known = owners.getStringSet(key, null)?.toMutableSet() ?: mutableSetOf()
        if (!known.remove(owner)) return@synchronized if (persisted(tree)) "retained" else "absent"
        if (known.isNotEmpty()) {
            if (!owners.edit().putStringSet(key, known).commit()) fail("persistenceFailed")
            return@synchronized "retained"
        }
        if (leases.containsKey(tree)) fail("busy")
        val held = persisted(tree)
        if (held) {
            dropRead(tree)
            if (persisted(tree)) fail("releaseFailed")
        }
        if (!owners.edit().remove(key).commit()) fail("persistenceFailed")
        if (held) "released" else "absent"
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
