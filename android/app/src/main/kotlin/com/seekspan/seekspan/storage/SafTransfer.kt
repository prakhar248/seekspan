package com.seekspan.seekspan.storage

import android.content.ContentResolver
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract as DC
import android.provider.DocumentsContract.Document as Doc
import android.system.Os
import android.system.OsConstants
import android.system.StructStat
import java.io.File
import java.io.RandomAccessFile
import java.security.MessageDigest

internal const val CHUNK = 65536
internal const val MAX_BYTES = 8L * 1024 * 1024 * 1024

internal fun checkedDocument(tree: Uri, raw: String): Uri {
    val uri = Uri.parse(raw)
    val id = DC.getDocumentId(uri)
    require(id.length in 1..4096 && id != DC.getTreeDocumentId(tree))
    require(uri == DC.buildDocumentUriUsingTree(tree, id))
    return uri
}

internal fun verifyDocument(row: Cursor, id: String, expected: Map<*, *>) {
    fun text(i: Int): String {
        check(row.getType(i) == Cursor.FIELD_TYPE_STRING)
        return row.getString(i)
    }
    fun number(i: Int): Long {
        check(row.getType(i) == Cursor.FIELD_TYPE_INTEGER)
        return row.getLong(i)
    }
    check(row.moveToFirst() && text(0) == id && text(1) == expected["name"])
    check(text(2) == expected["mime_type"] && text(2) != Doc.MIME_TYPE_DIR && '/' in text(2))
    check(number(3) == (expected["size_bytes"] as Number).toLong())
    check(number(4) == (expected["modified_at"] as Number).toLong() && number(4) > 0)
    check(number(5) and (Doc.FLAG_VIRTUAL_DOCUMENT or Doc.FLAG_PARTIAL).toLong() == 0L)
    check(!row.moveToNext() && !row.extras.getBoolean(DC.EXTRA_LOADING) && !row.extras.containsKey(DC.EXTRA_ERROR))
}

private fun regular(pfd: ParcelFileDescriptor, size: Long): StructStat =
    Os.fstat(pfd.fileDescriptor).also {
        check(OsConstants.S_ISREG(it.st_mode) && it.st_size == size && it.st_nlink == 1L)
    }

internal class SafSource(
    private val resolver: ContentResolver,
    private val permissions: SafPermissionManager,
    private val row: Map<*, *>,
    private val signal: CancellationSignal,
) : AutoCloseable {
    private val tree = permissions.tree(row["tree"] as String)
    private val owner = row["saf_owner"] as String
    private val uri = checkedDocument(tree, row["locator"] as String)
    private val size = (row["size_bytes"] as Number).toLong()
    private val hash = MessageDigest.getInstance("SHA-256")
    private var leased = false
    private var descriptor: ParcelFileDescriptor? = null
    private lateinit var initial: StructStat
    private var offset = 0L

    fun checkRead() {
        signal.throwIfCanceled()
        check(leased && permissions.ownedRead(tree, owner))
    }

    private fun checkDocument() {
        checkRead()
        val parent = DC.buildDocumentUriUsingTree(tree, DC.getTreeDocumentId(tree))
        check(DC.isChildDocument(resolver, parent, uri))
        checkNotNull(resolver.query(uri, columns, null, null, null, signal)).use {
            verifyDocument(it, DC.getDocumentId(uri), row)
        }
    }

    fun open() {
        check(size in 0..MAX_BYTES && !leased)
        permissions.leaseOwned(tree, owner)
        leased = true
        checkDocument()
        val pfd = checkNotNull(resolver.openFileDescriptor(uri, "r", signal))
        descriptor = pfd
        val opened = regular(pfd, size)
        check(opened.st_mtime == (row["modified_at"] as Number).toLong() / 1000)
        // ExternalStorageProvider can advance ctime on the very first read.
        // Probe before admission without advancing the stream or using these
        // bytes. Pin the full ctime for every actual read, including EOF.
        check(Os.pread(pfd.fileDescriptor, ByteArray(1), 0, 1, 0L) == if (size == 0L) 0 else 1)
        initial = regular(pfd, size)
        check(opened.st_dev == initial.st_dev && opened.st_ino == initial.st_ino &&
            opened.st_mtim == initial.st_mtim)
        checkDocument()
    }

    private fun unchanged(pfd: ParcelFileDescriptor) {
        val now = regular(pfd, size)
        check(initial.st_dev == now.st_dev && initial.st_ino == now.st_ino &&
            initial.st_mtim == now.st_mtim && initial.st_ctim == now.st_ctim)
    }

    fun read(n: Int): ByteArray {
        check(n in 1..CHUNK && offset + n <= size)
        val bytes = ByteArray(n)
        val file = checkNotNull(descriptor)
        var i = 0
        while (i < n) {
            signal.throwIfCanceled()
            val count = Os.read(file.fileDescriptor, bytes, i, n - i)
            check(count > 0)
            i += count
        }
        unchanged(file)
        hash.update(bytes)
        offset += n
        return bytes
    }

    fun finish(): ByteArray {
        val file = checkNotNull(descriptor)
        check(offset == size && Os.read(file.fileDescriptor, ByteArray(1), 0, 1) == 0)
        file.checkError()
        checkDocument()
        // Compare the current provider mapping with the still-open descriptor.
        checkNotNull(resolver.openFileDescriptor(uri, "r", signal)).use { unchanged(it) }
        unchanged(file)
        return hash.digest()
    }

    override fun close() {
        try { descriptor?.close() } finally {
            descriptor = null
            if (leased) permissions.endLease(tree)
            leased = false
        }
    }
}

/// Private staging is unlinked as soon as it is open. Process death closes
/// the last descriptor. Never enumerate public destinations for cleanup.
internal class SafDestination(context: Context, val name: String, private val size: Long) : AutoCloseable {
    private val resolver = context.contentResolver
    private val hash = MessageDigest.getInstance("SHA-256")
    private val stage: RandomAccessFile
    var tree: Uri? = null
    private var expected: ByteArray? = null

    init {
        require(size in 0..MAX_BYTES && name.toByteArray().size in 1..255 &&
            name != "." && name != ".." && name.none { it == '/' || it == '\\' || it.isISOControl() })
        require(context.noBackupFilesDir.usableSpace >= size)
        val temp = File.createTempFile("seekspan-", ".part", context.noBackupFilesDir)
        val opened = try { RandomAccessFile(temp, "rw") } catch (e: Exception) {
            temp.delete()
            throw e
        }
        if (!temp.delete()) {
            opened.close()
            fail("storage")
        }
        stage = opened
    }

    fun write(bytes: ByteArray) {
        check(expected == null && bytes.size in 1..CHUNK && stage.filePointer + bytes.size <= size)
        stage.write(bytes)
        hash.update(bytes)
    }

    fun finish(): ByteArray {
        check(expected == null && stage.length() == size)
        stage.fd.sync()
        return hash.digest().also { expected = it }
    }

    fun publish() {
        val digest = checkNotNull(expected)
        val folder = checkNotNull(tree)
        val parent = DC.buildDocumentUriUsingTree(folder, DC.getTreeDocumentId(folder))
        val created = checkNotNull(DC.createDocument(resolver, parent, "application/octet-stream", name))
        checkedDocument(folder, created.toString())
        check(DC.isChildDocument(resolver, parent, created))
        // No truncating mode, replacement or delete by a possibly rebound URI.
        val buffer = ByteArray(CHUNK)
        val identity = checkNotNull(resolver.openFileDescriptor(created, "rw")).use { pfd ->
            val before = regular(pfd, 0)
            stage.seek(0)
            var remaining = size
            while (remaining > 0) {
                val n = minOf(remaining, CHUNK.toLong()).toInt()
                stage.readFully(buffer, 0, n)
                var i = 0
                while (i < n) {
                    val wrote = Os.write(pfd.fileDescriptor, buffer, i, n - i)
                    check(wrote > 0)
                    i += wrote
                }
                remaining -= n
            }
            Os.fsync(pfd.fileDescriptor)
            regular(pfd, size)
            pfd.checkError()
            before
        }
        checkNotNull(resolver.openFileDescriptor(created, "r")).use { pfd ->
            val after = regular(pfd, size)
            check(after.st_dev == identity.st_dev && after.st_ino == identity.st_ino)
            var remaining = size
            while (remaining > 0) {
                val n = Os.read(pfd.fileDescriptor, buffer, 0, minOf(remaining, CHUNK.toLong()).toInt())
                check(n > 0)
                hash.update(buffer, 0, n)
                remaining -= n
            }
            check(Os.read(pfd.fileDescriptor, buffer, 0, 1) == 0)
            pfd.checkError()
            check(MessageDigest.isEqual(hash.digest(), digest))
        }
    }

    override fun close() = stage.close()
}
