package com.reelsmith.reelsmith

import android.content.Intent
import androidx.media3.common.util.UnstableApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

@UnstableApi
class MainActivity : FlutterActivity() {
    private var engine: ReelsmithEngine? = null
    private var players: ReelsmithPlayerHost? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val e = ReelsmithEngine(applicationContext).also { it.activity = this }
        val channel = MethodChannel(messenger, "reelsmith/engine")
        channel.setMethodCallHandler(e)
        e.channel = channel
        EventChannel(messenger, "reelsmith/progress").setStreamHandler(e)
        engine = e

        val p = ReelsmithPlayerHost(applicationContext, flutterEngine.renderer)
        MethodChannel(messenger, "reelsmith/player").setMethodCallHandler(p)
        EventChannel(messenger, "reelsmith/player_events").setStreamHandler(p)
        players = p

        engine?.onIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        engine?.onIntent(intent)
    }

    @Deprecated("Uses the platform result API; FlutterActivity is not a ComponentActivity.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (engine?.onActivityResult(requestCode, resultCode, data) == true) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        players?.disposeAll()
        engine?.activity = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
