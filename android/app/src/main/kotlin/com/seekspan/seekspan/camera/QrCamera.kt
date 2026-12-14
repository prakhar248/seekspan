package com.seekspan.seekspan.camera

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Size
import android.view.View
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import com.google.zxing.BinaryBitmap
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class QrCameraFactory(
    private val activity: FragmentActivity,
    private val messenger: BinaryMessenger
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        QrCamera(activity, PreviewView(context), MethodChannel(messenger, "seekspan/qr/$viewId"))
}

// Only the centred square of the Y plane reaches ZXing. A QR finder handles
// all four rotations. No colour conversion, capture use case or image files.
internal fun decodeSquare(y: ByteBuffer, width: Int, height: Int, stride: Int): String? {
    val size = minOf(width, height, 1280)
    if (size < 64 || stride < width) return null
    val pixels = ByteArray(size * size)
    return try {
        val start = y.position() + ((height - size) / 2) * stride + (width - size) / 2
        for (row in 0 until size) {
            y.position(start + row * stride)
            y.get(pixels, row * size, size)
        }
        val source = PlanarYUVLuminanceSource(pixels, size, size, 0, 0, size, size, false)
        val text = QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source))).text
        if (text.length > 400 || text.any { it.code !in 32..126 }) "" else text
    } catch (_: Exception) {
        null
    } finally {
        pixels.fill(0)
    }
}

internal class QrCamera(
    private val activity: FragmentActivity,
    private val previewView: PreviewView,
    private val channel: MethodChannel
) : PlatformView, DefaultLifecycleObserver {
    private val main = ContextCompat.getMainExecutor(activity)
    private val handler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val completed = AtomicBoolean()
    private val timeout = Runnable { finish("unavailable") }
    private var provider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    private var result: MethodChannel.Result? = null
    private var preview: Preview? = null
    private var analysis: ImageAnalysis? = null
    internal var closed = false
        private set

    init {
        previewView.implementationMode = PreviewView.ImplementationMode.COMPATIBLE
        previewView.scaleType = PreviewView.ScaleType.FILL_CENTER
        activity.lifecycle.addObserver(this)
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "scan" -> start(reply)
                "stop" -> {
                    finish("cancelled")
                    reply.success(null)
                }
                "torch" -> {
                    val enable = call.arguments == true
                    val control = camera?.cameraControl
                    if (control == null) {
                        reply.success(false)
                    } else {
                        val toggle = control.enableTorch(enable)
                        toggle.addListener({
                            reply.success(!closed && runCatching { toggle.get() }.isSuccess)
                        }, main)
                    }
                }
                else -> reply.notImplemented()
            }
        }
    }

    override fun getView(): View = previewView

    private fun start(reply: MethodChannel.Result) {
        if (closed || result != null) {
            reply.success(mapOf("status" to "cancelled"))
            return
        }
        result = reply
        if (activity.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            finish("denied")
            return
        }
        handler.postDelayed(timeout, 12000)
        try {
            val pending = ProcessCameraProvider.getInstance(activity)
            pending.addListener({
                if (!closed) {
                    try {
                        bind(pending.get())
                    } catch (_: Exception) {
                        finish("unavailable")
                    }
                }
            }, main)
        } catch (_: Exception) {
            finish("unavailable")
        }
    }

    private fun bind(source: ProcessCameraProvider) {
        provider = source
        val selector = CameraSelector.DEFAULT_BACK_CAMERA
        if (!source.hasCamera(selector)) {
            finish("unavailable")
            return
        }
        val display = Preview.Builder().build()
        preview = display
        display.setSurfaceProvider(previewView.surfaceProvider)
        val resolution = ResolutionSelector.Builder().setResolutionStrategy(
            ResolutionStrategy(Size(1280, 960), ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER)
        ).build()
        val frames = ImageAnalysis.Builder()
            .setResolutionSelector(resolution)
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .build()
        analysis = frames
        frames.setAnalyzer(worker, ::read)
        val bound = source.bindToLifecycle(activity, selector, display, frames)
        camera = bound
        bound.cameraInfo.cameraState.observe(activity) { if (it.error != null) finish("unavailable") }
        observePreview { bound.cameraInfo.hasFlashUnit() }
    }

    internal fun observePreview(hasFlash: () -> Boolean) {
        // LiveData can deliver an existing error inline during cameraState.observe.
        // In that case finish() already detached both observers and unbound the camera.
        if (closed) return
        previewView.previewStreamState.observe(activity) {
            if (!closed && it == PreviewView.StreamState.STREAMING) {
                handler.removeCallbacks(timeout)
                channel.invokeMethod("ready", hasFlash())
            }
        }
    }

    private fun read(image: ImageProxy) {
        try {
            if (completed.get()) return
            val plane = image.planes.first()
            if (plane.pixelStride != 1) {
                main.execute { finish("unavailable") }
                return
            }
            val code = decodeSquare(plane.buffer.duplicate(), image.width, image.height, plane.rowStride)
            if (code != null && completed.compareAndSet(false, true)) {
                main.execute { finish("read", code) }
            }
        } catch (_: Exception) {
            main.execute { finish("unavailable") }
        } finally {
            image.close()
        }
    }

    private fun finish(status: String, code: String? = null) {
        if (closed) return
        closed = true
        completed.set(true)
        handler.removeCallbacks(timeout)
        activity.lifecycle.removeObserver(this)
        camera?.cameraInfo?.cameraState?.removeObservers(activity)
        previewView.previewStreamState.removeObservers(activity)
        analysis?.clearAnalyzer()
        provider?.unbind(*listOfNotNull(preview, analysis).toTypedArray())
        camera = null
        provider = null
        worker.shutdown()
        val pending = result
        result = null
        pending?.success(mapOf("status" to status, "text" to code, "model" to Build.MODEL))
    }

    override fun onPause(owner: LifecycleOwner) = finish("cancelled")
    override fun onDestroy(owner: LifecycleOwner) = dispose()
    override fun dispose() {
        finish("cancelled")
        channel.setMethodCallHandler(null)
    }
}
