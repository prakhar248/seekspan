package com.seekspan.seekspan

import com.seekspan.seekspan.credentials.CredentialChannel
import com.seekspan.seekspan.storage.SafChannelHandler
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (!flutterEngine.plugins.has(CredentialChannel::class.java)) {
            flutterEngine.plugins.add(CredentialChannel())
        }
        if (!flutterEngine.plugins.has(SafChannelHandler::class.java)) {
            flutterEngine.plugins.add(SafChannelHandler())
        }
    }
}
