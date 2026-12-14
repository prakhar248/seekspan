package com.seekspan.seekspan.camera

import android.content.Intent
import androidx.camera.view.PreviewView
import androidx.test.platform.app.InstrumentationRegistry
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import com.seekspan.seekspan.MainActivity
import com.seekspan.seekspan.cameraStatus
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.engine.FlutterEngine
import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer

class QrCameraTest {
    @Test fun mapsPermissionResultsWithoutRequestingAccess() {
        assertEquals("granted", cameraStatus(true, false))
        assertEquals("denied", cameraStatus(false, true))
        assertEquals("blocked", cameraStatus(false, false))
    }

    private fun decode(value: String): String? {
        val size = 640
        val bits = QRCodeWriter().encode(value, BarcodeFormat.QR_CODE, size, size)
        val bytes = ByteArray(816 * size)
        for (y in 0 until size) for (x in 0 until size) {
            bytes[y * 816 + 80 + x] = if (bits[y, size - 1 - x]) 0 else -1
        }
        return decodeSquare(ByteBuffer.wrap(bytes), 800, size, 816)
    }

    @Test fun readsRotatedQrWithPaddedPlaneOffline() {
        val synthetic = "seekspan-pair" + "az25_".repeat(70)
        assertEquals(synthetic, decode(synthetic))
    }

    @Test fun boundsBeforeChannelAndDropsTruncatedFrames() {
        assertEquals("", decode("x".repeat(401)))
        assertNull(decodeSquare(ByteBuffer.allocate(1), 640, 480, 640))
        assertNull(decodeSquare(ByteBuffer.allocate(640 * 480), 640, 480, 639))
    }

    @Test fun pauseIsTerminalAndDisposeIsIdempotent() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val intent = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val activity = instrumentation.startActivitySync(intent) as MainActivity
        instrumentation.runOnMainSync {
            val engine = FlutterEngine(context)
            try {
                val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "seekspan/test-qr")
                val preview = PreviewView(activity)
                val camera = QrCamera(activity, preview, channel)
                assertFalse(camera.closed)
                camera.onPause(activity)
                camera.onResume(activity)
                assertTrue(camera.closed)
                // A terminal callback may run before preview observation begins.
                camera.observePreview { false }
                assertFalse(preview.previewStreamState.hasObservers())
                camera.dispose()
                camera.dispose()
                assertTrue(camera.closed)
            } finally {
                engine.destroy()
                activity.finish()
            }
        }
    }
}
