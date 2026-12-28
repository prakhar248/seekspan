package com.seekspan.seekspan.storage

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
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
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

// A separate bounded worker and session prevent local image reads from
// occupying the authenticated sender's source slot. Both use SafSource.
internal class ImageSourceChannel : TransferChannel(images = true)

internal open class TransferChannel(private val images: Boolean = false) : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val worker = object : ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, ArrayBlockingQueue(6)) {
        // Drain accepted operations before cleanup, even when the queue was
        // full at detach. No further submit can race a terminated executor.
        override fun terminated() {
            clear(null)
        }
    }
    private val key = "seekspan.destination." + UUID.randomUUID()
    private var picker: ActivityResultLauncher<Intent>? = null
    private var picking: Pair<String, MethodChannel.Result>? = null
    private lateinit var channel: MethodChannel
    private lateinit var context: android.content.Context
    private lateinit var permissions: SafPermissionManager
    // Worker-confined, including the handoff from the activity result.
    private var source: Pair<String, SafSource>? = null
    private var sink: Pair<String, SafDestination>? = null
    @Volatile private var reading: Pair<String, CancellationSignal>? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        permissions = SafPermissionManager(context)
        val name = if (images) "imageSource" else "transfer"
        channel = MethodChannel(binding.binaryMessenger, "com.seekspan.seekspan/$name")
        channel.setMethodCallHandler(this)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        if (images) return
        val registry = (binding.activity as ActivityResultRegistryOwner).activityResultRegistry
        picker = registry.register(key, ActivityResultContracts.StartActivityForResult()) { reply ->
            val (id, result) = picking ?: return@register
            picking = null
            val data = reply.data
            if (reply.resultCode == Activity.RESULT_CANCELED) result.success(false)
            else submit(result) {
                check(reply.resultCode == Activity.RESULT_OK && data?.data != null &&
                    data.flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION != 0)
                destination(id).tree = permissions.tree(data.data.toString())
                true
            }
        }
    }

    private fun submit(result: MethodChannel.Result, action: () -> Any?) {
        try {
            worker.execute {
                try {
                    val value = action()
                    main.post { result.success(value) }
                } catch (_: Exception) {
                    main.post { result.error("storage", null, null) }
                }
            }
        } catch (_: RuntimeException) { result.error("busy", null, null) }
    }

    private fun destination(id: String) = checkNotNull(sink?.takeIf { it.first == id }).second
    private fun input(id: String) = checkNotNull(source?.takeIf { it.first == id }).second

    private fun clear(id: String?) {
        var closed = true
        if (id == null || source?.first == id) {
            val old = source
            source = null
            reading = null
            if (runCatching { old?.second?.close() }.isFailure) closed = false
        }
        if (id == null || sink?.first == id) {
            val old = sink
            sink = null
            if (runCatching { old?.second?.close() }.isFailure) closed = false
        }
        if (id != null) check(closed)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        // Public DocumentsContract.isChildDocument is required on both sides.
        val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        if (call.method == "supported") return result.success(supported)
        if (!supported) return result.error("unsupported", null, null)
        if (images && call.method !in setOf("open", "read", "digest", "checkRead", "close", "interrupt")) {
            return result.error("invalid", null, null)
        }
        val args = call.arguments as? Map<*, *>
        val id = args?.get("session") as? String
        if (id == null || id.length != 36) return result.error("invalid", null, null)
        if (call.method == "pick") {
            if (picking != null) return result.error("busy", null, null)
            picking = id to result
            try {
                checkNotNull(picker).launch(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                })
            } catch (_: Exception) {
                picking = null
                result.error("picker", null, null)
            }
            return
        }
        if (call.method == "interrupt") {
            interrupt(id)
            return result.success(null)
        }
        if (call.method == "close") interrupt(id)
        submit(result) {
            when (call.method) {
                "open" -> {
                    check(source == null)
                    val signal = CancellationSignal()
                    val file = SafSource(context.contentResolver, permissions, args, signal)
                    reading = id to signal
                    source = id to file
                    try { file.open() } catch (e: Exception) { clear(id); throw e }
                    null
                }
                "checkRead" -> { input(id).checkRead(); null }
                "read" -> input(id).read(args["count"] as Int)
                "stage" -> {
                    check(sink == null)
                    sink = id to SafDestination(context, args["name"] as String, (args["size"] as Number).toLong())
                    null
                }
                "write" -> { destination(id).write(args["bytes"] as ByteArray); null }
                "digest" -> if (source?.first == id) input(id).finish() else destination(id).finish()
                "publish" -> { destination(id).publish(); null }
                "close" -> { clear(id); null }
                else -> fail("invalid")
            }
        }
    }

    private fun interrupt(id: String?) {
        val active = reading ?: return
        if (id == null || active.first == id) {
            Thread { active.second.cancel() }.start()
        }
    }

    override fun onDetachedFromActivityForConfigChanges() {
        picker?.unregister()
        picker = null
    }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges()
        picking?.second?.success(false)
        picking = null
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        onDetachedFromActivity()
        interrupt(null)
        worker.shutdown()
    }
}
