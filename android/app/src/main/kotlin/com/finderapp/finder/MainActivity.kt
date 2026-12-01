package com.finderapp.finder

import android.os.Bundle
import android.os.PowerManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Screen off while the phone is against the ear (calls and voice notes), on again when it is taken away.
    private var proximityLock: PowerManager.WakeLock? = null

    private fun setProximityScreenOff(on: Boolean): Boolean {
        val pm = getSystemService(POWER_SERVICE) as PowerManager
        if (!on) {
            proximityLock?.let { if (it.isHeld) it.release() }
            return true
        }
        if (!pm.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return false
        val lock = proximityLock ?: pm.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "vouby:proximity").also {
            it.setReferenceCounted(false)
            proximityLock = it
        }
        // A safety limit: a call never lasts longer, and the app releases it as soon as the call or note ends.
        if (!lock.isHeld) lock.acquire(2 * 60 * 60 * 1000L)
        return true
    }

    override fun onDestroy() {
        setProximityScreenOff(false)
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // FLAG_SECURE before the Flutter surface attaches: blocks screenshots,
        // screen recording, casting to insecure displays and Recents thumbnails
        // on every screen (deck, profiles, requests, chat).
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vouby/proximity").setMethodCallHandler { call, result ->
            when (call.method) {
                "on" -> result.success(setProximityScreenOff(true))
                "off" -> result.success(setProximityScreenOff(false))
                else -> result.notImplemented()
            }
        }
        // Back on the home screen sends the app to the background (like the
        // Home button) instead of closing it, so nothing restarts.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vouby/app").setMethodCallHandler { call, result ->
            if (call.method == "moveToBackground") {
                result.success(moveTaskToBack(true))
            } else {
                result.notImplemented()
            }
        }
    }
}
