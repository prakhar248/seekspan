package com.seekspan.seekspan.storage

import android.app.Activity
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.ActivityResultRegistryOwner
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

// The picker is a UID-wide operation across Flutter engines in this process.
private val pickerActive = AtomicBoolean()
private data class Pick(val owner: String, val database: String?, val result: MethodChannel.Result)

private fun boundedWorker() = ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, ArrayBlockingQueue<Runnable>(4))

internal class SafChannelHandler : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val worker = boundedWorker()
    private val interrupts = boundedWorker()
    private val pickerKey = "seekspan.tree." + UUID.randomUUID()
    private var launcher: ActivityResultLauncher<Intent>? = null
    private lateinit var channel: MethodChannel
    private lateinit var permissions: SafPermissionManager
    private lateinit var folderName: (Uri) -> String
    private lateinit var createSession: (String) -> SafScanSession
    private val pending = mutableSetOf<MethodChannel.Result>()
    private var picking: Pick? = null
    private var controlBusy = false
    private var probing = false
    private var pulling = false
    private var cancelling = false
    private var session: SafScanSession? = null
    private var sessionId: String? = null
    private var sessionTree: String? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val context = binding.applicationContext
        permissions = SafPermissionManager(context)
        folderName = { tree ->
            val document = DocumentsContract.buildDocumentUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree)
            )
            val projection = arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            context.contentResolver.query(document, projection, null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) fail("invalidRoot")
                cursor.getString(0)?.takeIf { it.isNotBlank() }
            } ?: fail("invalidRoot")
        }
        createSession = { root -> SafScanSession(root, permissions::tree, permissions::lease,
            permissions::endLease, permissions::persisted) { uri, signal ->
            context.contentResolver.query(uri, columns, null, null, null, signal)
        } }
        channel = MethodChannel(binding.binaryMessenger, "com.seekspan.seekspan/saf.v1")
        channel.setMethodCallHandler(this)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        val registry = (binding.activity as? ActivityResultRegistryOwner)?.activityResultRegistry ?: return
        launcher = registry.register(pickerKey, ActivityResultContracts.StartActivityForResult()) { reply ->
            val (owner, database, result) = picking ?: return@register
            picking = null
            val data = reply.data
            if (reply.resultCode != Activity.RESULT_OK || data?.data == null) {
                pickerActive.set(false)
                if (reply.resultCode == Activity.RESULT_CANCELED) complete(result, null)
                else error(result, "invalidRoot")
            } else control(result) {
                try {
                    permissions.acquire(data.data.toString(), data.flags, owner, database)
                } finally {
                    pickerActive.set(false)
                }
            }
        }
    }

    override fun onDetachedFromActivityForConfigChanges() { launcher?.unregister(); launcher = null }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges()
        picking?.let {
            pickerActive.set(false)
            error(it.result, "activityUnavailable")
        }
        picking = null
    }

    private fun complete(result: MethodChannel.Result, value: Any?) {
        if (pending.remove(result)) result.success(value)
    }

    private fun error(result: MethodChannel.Result, code: String) {
        if (pending.remove(result)) result.error(code, null, null)
    }

    private fun arg(call: MethodCall, key: String, max: Int): String =
        ((call.arguments as? Map<*, *>)?.get(key) as? String)?.takeIf { it.length in 1..max }
            ?: fail("invalidArgument")

    private fun owner(call: MethodCall) = arg(call, "owner", 128).also {
        if (!it.matches(Regex("[a-zA-Z0-9_.-]+"))) fail("invalidArgument")
    }

    private fun control(result: MethodChannel.Result, action: () -> Any?) {
        controlBusy = true
        worker.execute {
            try {
                val value = action()
                main.post { controlBusy = false; complete(result, value) }
            } catch (e: Exception) {
                val code = when (e) {
                    is SafFailure -> e.code
                    is SecurityException -> "accessDenied"
                    else -> "ioFailure"
                }
                main.post { controlBusy = false; error(result, code) }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        pending.add(result)
        try {
            when (call.method) {
                "pick", "hasRead", "release", "folderName", "pending", "prepareRemoval", "settle" -> {
                    if (controlBusy || picking != null) fail("busy")
                    when (call.method) {
                        "pick" -> {
                            val picker = launcher ?: fail("activityUnavailable")
                            val initial = (call.arguments as? Map<*, *>)?.get("initialTree")?.let {
                                val uri = Uri.parse(arg(call, "initialTree", 16384))
                                if (uri.scheme != "content" || uri.authority != AUTHORITY ||
                                    uri.pathSegments.size != 2 || uri.pathSegments.first() != "tree") fail("invalidArgument")
                                DocumentsContract.buildDocumentUri(AUTHORITY, DocumentsContract.getTreeDocumentId(uri))
                            }
                            val database = if (call.hasArgument("database")) arg(call, "database", 4096) else null
                            val request = Pick(owner(call), database, result)
                            if (!pickerActive.compareAndSet(false, true)) fail("busy")
                            picking = request
                            try {
                                picker.launch(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                    flags = READ or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                                    putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                    if (initial != null && Build.VERSION.SDK_INT >= 26)
                                        putExtra(DocumentsContract.EXTRA_INITIAL_URI, initial)
                                })
                            } catch (_: RuntimeException) {
                                picking = null
                                pickerActive.set(false)
                                fail("activityUnavailable")
                            }
                        }
                        "pending" -> {
                            val database = arg(call, "database", 4096)
                            control(result) {
                                if (pickerActive.get()) fail("busy")
                                permissions.pending(database)
                            }
                        }
                        "prepareRemoval" -> {
                            val database = arg(call, "database", 4096)
                            val uri = arg(call, "tree", 16384)
                            val claim = owner(call)
                            control(result) {
                                permissions.prepareRemoval(database, uri, claim)
                                true
                            }
                        }
                        "settle" -> {
                            val database = arg(call, "database", 4096)
                            val token = arg(call, "token", 64)
                            val decision = arg(call, "decision", 16)
                            val active = sessionTree
                            control(result) { permissions.settle(database, token, decision, active) }
                        }
                        "folderName" -> {
                            val uri = arg(call, "tree", 16384)
                            val claim = owner(call)
                            control(result) {
                                val tree = permissions.tree(uri)
                                if (!permissions.ownedRead(tree, claim)) fail("accessDenied")
                                folderName(tree)
                            }
                        }
                        "hasRead" -> {
                            val uri = arg(call, "tree", 16384)
                            val claim = if (call.hasArgument("owner")) owner(call) else null
                            control(result) {
                                val tree = permissions.tree(uri)
                                if (claim == null) permissions.persisted(tree) else permissions.ownedRead(tree, claim)
                            }
                        }
                        else -> {
                            val uri = arg(call, "tree", 16384)
                            val owner = owner(call)
                            if (uri == sessionTree) fail("busy")
                            control(result) { permissions.release(uri, owner) }
                        }
                    }
                }
                "probeRoot" -> {
                    // A probe must never occupy the control slot needed by a
                    // refresh or removal. At most one waits on the same worker.
                    if (probing || controlBusy || picking != null) fail("busy")
                    val uri = arg(call, "tree", 16384)
                    val claim = owner(call)
                    probing = true
                    worker.execute {
                        val available = try {
                            val tree = permissions.tree(uri)
                            permissions.ownedRead(tree, claim) && createSession(uri).use {
                                it.validateRoot()
                                permissions.ownedRead(tree, claim)
                            }
                        } catch (_: Exception) {
                            false
                        }
                        main.post { probing = false; complete(result, available) }
                    }
                }
                "start" -> {
                    if (session != null) fail("busy")
                    val tree = arg(call, "tree", 16384)
                    session = createSession(tree)
                    sessionTree = tree
                    sessionId = UUID.randomUUID().toString()
                    complete(result, sessionId)
                }
                "next" -> {
                    val active = session
                    if (arg(call, "id", 64) != sessionId || active == null) fail("unknownSession")
                    if (pulling || cancelling) fail("busy")
                    pulling = true
                    worker.execute {
                        try {
                            val batch = active.next()
                            main.post {
                                pulling = false
                                if (active.finished && !cancelling) clearSession()
                                complete(result, batch)
                            }
                        } catch (_: Exception) {
                            active.close()
                            main.post {
                                pulling = false
                                if (!cancelling) clearSession()
                                error(result, "ioFailure")
                            }
                        }
                    }
                }
                "cancel" -> {
                    val id = arg(call, "id", 64)
                    val active = session
                    if (id != sessionId || active == null) {
                        complete(result, null) // Idempotent after an already delivered terminal page.
                    } else {
                        if (cancelling) fail("busy")
                        cancelling = true
                        val interrupt = interrupts.submit { active.signal.cancel() }
                        worker.execute {
                            active.close()
                            try {
                                interrupt.get()
                                main.post { clearSession(); complete(result, null) }
                            } catch (_: Exception) {
                                main.post { clearSession(); error(result, "ioFailure") }
                            }
                        }
                    }
                }
                else -> { pending.remove(result); result.notImplemented() }
            }
        } catch (e: SafFailure) {
            error(result, e.code)
        }
    }

    private fun clearSession() {
        session = null
        sessionId = null
        sessionTree = null
        cancelling = false
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        onDetachedFromActivity()
        for (result in pending.toList()) error(result, "detached")
        val active = session
        if (active != null && !cancelling) {
            interrupts.execute { active.signal.cancel() }
            worker.execute { active.close() }
        }
        interrupts.shutdown()
        worker.shutdown()
    }
}
