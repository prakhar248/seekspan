package com.seekspan.seekspan.storage

import android.database.Cursor
import android.net.Uri
import android.os.CancellationSignal
import android.os.OperationCanceledException
import android.provider.DocumentsContract as DC
import android.provider.DocumentsContract.Document as Doc
import java.io.FileNotFoundException
import java.util.ArrayDeque

internal val columns = arrayOf(Doc.COLUMN_DOCUMENT_ID, Doc.COLUMN_DISPLAY_NAME,
    Doc.COLUMN_MIME_TYPE, Doc.COLUMN_SIZE, Doc.COLUMN_LAST_MODIFIED, Doc.COLUMN_FLAGS)

private class BadRow : RuntimeException()
private class LimitReached : RuntimeException()
private data class Frame(val id: String, val path: String?, var rows: Cursor? = null)

internal class SafScanSession(
    private val rawTree: String,
    private val validate: (String) -> Uri,
    private val lease: (Uri) -> Unit,
    private val release: (Uri) -> Unit,
    private val persisted: (Uri) -> Boolean,
    private val query: (Uri, CancellationSignal) -> Cursor?,
) : AutoCloseable {
    val signal = CancellationSignal()
    private var tree: Uri? = null
    private val stack = ArrayDeque<Frame>()
    private val seen = HashSet<String>()
    private var idChars = 0
    private var files = 0
    private var dirs = 0
    private var skippedFiles = 0
    private var skippedDirs = 0
    private var errors = 0
    private var readRootRow = false
    var finished = false
        private set

    private fun remember(id: String): Boolean {
        if (id in seen) return false
        if (seen.size >= 100000 || idChars + id.length > 2_000_000) throw LimitReached()
        idChars += id.length
        return seen.add(id)
    }

    private fun Cursor.text(column: String, limit: Int): String {
        val i = getColumnIndex(column)
        if (i < 0 || getType(i) != Cursor.FIELD_TYPE_STRING) throw BadRow()
        return getString(i)?.takeIf { it.length in 1..limit } ?: throw BadRow()
    }

    private fun Cursor.number(column: String): Long? {
        val i = getColumnIndex(column)
        if (i < 0 || isNull(i)) return null
        if (getType(i) != Cursor.FIELD_TYPE_INTEGER) throw BadRow()
        return getLong(i).also { if (it < 0) throw BadRow() }
    }

    private fun Cursor.checkCoverage() {
        if (extras.getBoolean(DC.EXTRA_LOADING) || extras.containsKey(DC.EXTRA_ERROR)) fail("ioFailure")
    }

    private fun open(uri: Uri): Cursor {
        val cursor = query(uri, signal) ?: fail("ioFailure")
        try {
            cursor.checkCoverage()
            return cursor
        } catch (e: Exception) {
            cursor.close()
            throw e
        }
    }

    private fun flags(row: Cursor) = row.number(Doc.COLUMN_FLAGS) ?: throw BadRow()
    private fun excluded(flags: Long) =
        flags and (Doc.FLAG_VIRTUAL_DOCUMENT or Doc.FLAG_PARTIAL).toLong() != 0L

    private fun begin() {
        val uri = validate(rawTree)
        lease(uri)
        tree = uri
        val id = DC.getTreeDocumentId(uri)
        open(DC.buildDocumentUriUsingTree(uri, id)).use { row ->
            if (!row.moveToFirst()) fail("disappeared")
            if (row.text(Doc.COLUMN_DOCUMENT_ID, 4096) != id) throw BadRow()
            if (row.text(Doc.COLUMN_MIME_TYPE, 255) != Doc.MIME_TYPE_DIR) fail("notDirectory")
            if (excluded(flags(row))) fail("unsupportedRoot")
            if (row.moveToNext()) throw BadRow()
            row.checkCoverage()
        }
        remember(id)
        stack.push(Frame(id, ""))
    }

    private fun visit(row: Cursor, parent: Frame, batch: MutableList<Map<String, Any?>>) {
        val id = row.text(Doc.COLUMN_DOCUMENT_ID, 4096)
        val name = row.text(Doc.COLUMN_DISPLAY_NAME, 1024)
        val mime = row.text(Doc.COLUMN_MIME_TYPE, 255)
        val directory = mime == Doc.MIME_TYPE_DIR
        val flags = flags(row)
        if (!remember(id)) throw BadRow()
        if (excluded(flags)) {
            if (directory) skippedDirs++ else skippedFiles++
            return
        }
        val path = parent.path?.takeIf {
            name != "." && name != ".." && name.none { c -> c == '/' || c == '\\' || c.isISOControl() } &&
                it.length + name.length + 1 <= 4096
        }?.let { if (it.isEmpty()) name else "$it/$name" }
        if (directory) {
            if (stack.size >= 32) throw LimitReached()
            stack.push(Frame(id, path))
        } else {
            if (!mime.contains('/') || mime.any { it.isWhitespace() || it.isISOControl() }) throw BadRow()
            batch.add(mapOf("name" to name, "mime" to mime, "path" to path,
                "uri" to DC.buildDocumentUriUsingTree(tree!!, id).toString(),
                "size" to row.number(Doc.COLUMN_SIZE),
                "modified" to row.number(Doc.COLUMN_LAST_MODIFIED)?.takeIf { it > 0 }))
            files++
        }
    }

    // A disposable session opens just the registered directory document.
    // No children are queried. The caller closes this lease even on failure.
    fun validateRoot() {
        check(!finished && tree == null)
        begin()
        if (!persisted(tree!!)) fail("accessDenied")
    }

    fun next(): Map<String, Any?> {
        check(!finished)
        val batch = mutableListOf<Map<String, Any?>>()
        val issues = mutableListOf<List<String>>()
        var status: String? = null
        var terminal: List<String>? = null
        var validating = tree == null
        try {
            signal.throwIfCanceled()
            if (validating) begin()
            validating = false
            if (!persisted(tree!!)) fail("accessDenied")
            for (step in 1..32) {
                signal.throwIfCanceled()
                val frame = stack.peek() ?: break
                try {
                    var row = frame.rows
                    if (row == null) {
                        dirs++
                        row = open(DC.buildChildDocumentsUriUsingTree(tree!!, frame.id))
                        frame.rows = row
                    }
                    if (row.moveToNext()) {
                        if (stack.size == 1) readRootRow = true
                        try {
                            visit(row, frame, batch)
                        } catch (_: BadRow) {
                            errors++
                            issues.add(listOf("inspectEntry", "unsafeEntry"))
                        }
                    } else {
                        row.checkCoverage()
                        row.close()
                        stack.pop()
                    }
                } catch (e: Exception) {
                    if (e is SecurityException || e is OperationCanceledException || e is LimitReached ||
                        stack.size <= 1) throw e
                    stack.pop().rows?.close()
                    skippedDirs++
                    errors++
                    issues.add(listOf("enumerateDirectory", kind(e)))
                }
            }
            if (stack.isEmpty()) {
                if (!persisted(tree!!)) fail("accessDenied")
                status = if (errors == 0) "complete" else "incomplete"
            }
        } catch (e: Exception) {
            if (signal.isCanceled) {
                status = "cancelled"
            } else {
                errors++
                terminal = listOf(if (validating) "validateRoot" else "enumerateDirectory", kind(e))
                status = if (validating || !readRootRow) "rootFailed" else "incomplete"
            }
        }
        if (status != null) close()
        return mapOf("files" to batch, "issues" to issues, "progress" to
            listOf(files, dirs, skippedFiles, skippedDirs, errors), "status" to status, "terminal" to terminal)
    }

    private fun kind(e: Exception) = when (e) {
        is SecurityException -> "accessDenied"
        is FileNotFoundException -> "disappeared"
        is BadRow -> "unsafeEntry"
        is LimitReached -> "resourceLimit"
        is SafFailure -> when (e.code) {
            "invalidRoot" -> "unsafeEntry"
            "unsupportedProvider" -> "unsupportedRoot"
            else -> e.code
        }
        else -> "ioFailure"
    }

    override fun close() {
        if (finished) return
        finished = true
        try {
            while (stack.isNotEmpty()) {
                try { stack.pop().rows?.close() } catch (_: RuntimeException) { /* Continue closing ancestors. */ }
            }
        } finally {
            tree?.let(release)
            seen.clear()
        }
    }
}
