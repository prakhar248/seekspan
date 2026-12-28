package com.seekspan.seekspan

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.result.contract.ActivityResultContracts
import com.seekspan.seekspan.camera.QrCameraFactory
import io.flutter.plugin.common.MethodChannel
import com.seekspan.seekspan.credentials.CredentialChannel
import com.seekspan.seekspan.storage.SafChannelHandler
import com.seekspan.seekspan.storage.TransferChannel
import com.seekspan.seekspan.storage.ImageSourceChannel
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    private var pendingCamera: MethodChannel.Result? = null
    private var permissionChannel: MethodChannel? = null
    private val permission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val result = pendingCamera
        pendingCamera = null
        result?.success(cameraStatus(granted, shouldShowRequestPermissionRationale(Manifest.permission.CAMERA)))
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        permissionChannel?.setMethodCallHandler(null)
        permissionChannel = null
        pendingCamera?.success("unavailable")
        pendingCamera = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "seekspan/qr", QrCameraFactory(this, messenger)
        )
        permissionChannel = MethodChannel(messenger, "seekspan/camera").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when {
                    call.method != "request" -> result.notImplemented()
                    pendingCamera != null || isFinishing ||
                        !packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) ->
                        result.success("unavailable")
                    checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED ->
                        result.success("granted")
                    else -> {
                        pendingCamera = result
                        try {
                            permission.launch(Manifest.permission.CAMERA)
                        } catch (_: Exception) {
                            pendingCamera = null
                            result.success("unavailable")
                        }
                    }
                }
            }
        }
        if (!flutterEngine.plugins.has(CredentialChannel::class.java)) {
            flutterEngine.plugins.add(CredentialChannel())
        }
        if (!flutterEngine.plugins.has(TransferChannel::class.java)) {
            flutterEngine.plugins.add(TransferChannel())
        }
        if (!flutterEngine.plugins.has(ImageSourceChannel::class.java)) {
            flutterEngine.plugins.add(ImageSourceChannel())
        }
        if (!flutterEngine.plugins.has(SafChannelHandler::class.java)) {
            flutterEngine.plugins.add(SafChannelHandler())
        }
    }
}

internal fun cameraStatus(granted: Boolean, retry: Boolean) = when {
    granted -> "granted"
    retry -> "denied"
    else -> "blocked"
}
