package com.seekspan.seekspan.credentials

import android.content.Context
import android.content.pm.ApplicationInfo
import android.net.wifi.WifiManager
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.system.Os
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.KeyStore
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

private val storeLock = Any()

internal class ProtectedRecord(context: Context, scope: String) {
    private val alias = "seekspan.identity.v1.$scope"
    private val current = File(context.noBackupFilesDir, alias)
    private val pending = File(context.noBackupFilesDir, "$alias.pending")
    private val witness = File(context.noBackupFilesDir, "$alias.created")
    private val creating = File(context.noBackupFilesDir, "$alias.creating")

    // All Flutter engines cooperate in one app process. Never replace an
    // existing wrapping key or undetectably repair a damaged record.
    fun access(candidate: ByteArray?): ByteArray? = synchronized(storeLock) {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keys.getKey(alias, null) as SecretKey?
        if (current.exists()) {
            val result = decrypt(current, checkNotNull(existing))
            if (!witness.exists()) check(witness.createNewFile())
            if (creating.exists()) check(creating.delete())
            return@synchronized result
        }
        check(!witness.exists())
        if (!pending.exists()) {
            // A surviving alias alone is evidence of loss, unless generation
            // was interrupted before the first sealed write.
            check(existing == null || creating.exists())
            if (candidate == null) return@synchronized null
            if (!creating.exists()) check(creating.createNewFile())
        }
        val key = existing ?: run {
            check(!pending.exists() && !keys.containsAlias(alias))
            val spec = KeyGenParameterSpec.Builder(
                alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            ).setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build()
            KeyGenerator.getInstance("AES", "AndroidKeyStore").apply { init(spec) }.generateKey()
        }
        if (!pending.exists()) {
            check(candidate != null && candidate.size == 65)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key)
            check(cipher.iv.size == 12)
            val sealed = cipher.iv + cipher.doFinal(candidate)
            check(pending.createNewFile())
            FileOutputStream(pending).use {
                it.write(sealed)
                it.fd.sync()
            }
        }
        val result = decrypt(pending, key)
        Os.rename(pending.path, current.path)
        check(witness.createNewFile())
        if (creating.exists()) check(creating.delete())
        result
    }

    private fun decrypt(file: File, key: SecretKey): ByteArray {
        check(file.length() == 12L + 65 + 16)
        val data = file.readBytes()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, 12))
        return cipher.doFinal(data, 12, data.size - 12)
    }
}

internal class CredentialChannel : FlutterPlugin {
    private lateinit var channel: MethodChannel
    private val worker = ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, ArrayBlockingQueue(4))
    private var multicast: WifiManager.MulticastLock? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val context = binding.applicationContext
        val fixture = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0 &&
            context.packageName == "com.seekspan.peerlab.fixture"
        channel = MethodChannel(binding.binaryMessenger, "com.seekspan.seekspan/credentials.v1")
        channel.setMethodCallHandler { call, result ->
            if (call.method != "installation" && !fixture) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                worker.execute {
                    val candidate = call.arguments as? ByteArray
                    try {
                        when (call.method) {
                            "installation", "fixture" -> {
                                val record = ProtectedRecord(context, call.method).access(candidate)
                                result.success(record)
                                record?.fill(0)
                            }
                            "acquire" -> {
                                check(multicast == null)
                                val wifi = context.getSystemService(WifiManager::class.java)
                                val lock = checkNotNull(wifi).createMulticastLock("seekspan-mdns")
                                lock.setReferenceCounted(false)
                                lock.acquire()
                                multicast = lock
                                result.success(null)
                            }
                            "release" -> {
                                releaseMulticast()
                                result.success(null)
                            }
                            else -> result.notImplemented()
                        }
                    } catch (_: Exception) {
                        result.error("unavailable", null, null)
                    } finally {
                        candidate?.fill(0)
                    }
                }
            } catch (_: RejectedExecutionException) {
                result.error("busy", null, null)
            }
        }
    }

    private fun releaseMulticast() {
        multicast?.let { if (it.isHeld) it.release() }
        multicast = null
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        worker.queue.clear()
        worker.execute { releaseMulticast() }
        worker.shutdown()
    }
}
