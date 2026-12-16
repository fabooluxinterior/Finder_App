package com.finderapp.finder

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Screen off while the phone is against the ear (calls and voice notes), on again when it is taken away.
    private var proximityLock: PowerManager.WakeLock? = null

    // Tells the app when the phone is against the ear (near) or away, so the sound can move to the ear speaker and back.
    private var proximityChannel: MethodChannel? = null
    private var sensorManager: SensorManager? = null
    private var proximityListening = false
    private val proximityListener = object : SensorEventListener {
        override fun onSensorChanged(event: SensorEvent) {
            val range = event.sensor.maximumRange
            val near = event.values[0] < minOf(5f, range)
            proximityChannel?.invokeMethod("near", near)
        }

        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
    }

    private fun listenForProximity(on: Boolean) {
        val sm = sensorManager ?: (getSystemService(Context.SENSOR_SERVICE) as SensorManager).also { sensorManager = it }
        if (on && !proximityListening) {
            val sensor = sm.getDefaultSensor(Sensor.TYPE_PROXIMITY) ?: return
            proximityListening = sm.registerListener(proximityListener, sensor, SensorManager.SENSOR_DELAY_NORMAL)
        } else if (!on && proximityListening) {
            sm.unregisterListener(proximityListener)
            proximityListening = false
            proximityChannel?.invokeMethod("near", false)
        }
    }

    private fun setProximityScreenOff(on: Boolean): Boolean {
        val pm = getSystemService(POWER_SERVICE) as PowerManager
        if (!on) {
            proximityLock?.let { if (it.isHeld) it.release() }
            listenForProximity(false)
            return true
        }
        listenForProximity(true)
        if (!pm.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return false
        val lock = proximityLock ?: pm.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "vouby:proximity").also {
            it.setReferenceCounted(false)
            proximityLock = it
        }
        // A safety limit: a call never lasts longer, and the app releases it as soon as the call or note ends.
        if (!lock.isHeld) lock.acquire(2 * 60 * 60 * 1000L)
        return true
    }

    // ---- Ear speaker / loudspeaker, switched without touching what is playing ----
    private var savedVoiceVolume: Int? = null

    private fun audioManager() = getSystemService(Context.AUDIO_SERVICE) as AudioManager

    /** Headphones (wired, USB or Bluetooth) keep the sound: it never jumps to the ear speaker while they are connected. */
    private fun headphonesConnected(am: AudioManager): Boolean {
        if (Build.VERSION.SDK_INT < 23) return false
        return am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
            when (it.type) {
                AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> true
                else -> Build.VERSION.SDK_INT >= 31 && it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
            }
        }
    }

    private fun hasEarpiece(am: AudioManager): Boolean =
        Build.VERSION.SDK_INT >= 23 &&
            am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }

    @Suppress("DEPRECATION")
    private fun routeTo(am: AudioManager, earpiece: Boolean) {
        if (Build.VERSION.SDK_INT >= 31) {
            val wanted = if (earpiece) AudioDeviceInfo.TYPE_BUILTIN_EARPIECE else AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            val device = am.availableCommunicationDevices.firstOrNull { it.type == wanted }
            if (device != null && am.setCommunicationDevice(device)) return
        }
        am.isSpeakerphoneOn = !earpiece
    }

    private var appliedVoiceVolume: Int? = null

    /** While a voice note or a call plays, the phone's volume buttons must change the voice volume (the ear speaker), not the media one. */
    private fun voiceKeys(on: Boolean) {
        volumeControlStream = if (on) AudioManager.STREAM_VOICE_CALL else AudioManager.USE_DEFAULT_STREAM_TYPE
    }

    private fun scaled(from: Int, fromMax: Int, toMax: Int): Int =
        if (fromMax <= 0 || from <= 0) 0 else maxOf(1, Math.round(from.toFloat() / fromMax * toMax))

    /**
     * True when the sound was moved. Voice notes play on the voice stream, so on the first call its volume is set to match
     * the phone's normal (media) volume: a quiet phone stays quiet, a loud one stays loud. The volume buttons then change it
     * while playing, and [resetAudioRoute] hands that change back to the media volume and restores the voice-call volume.
     */
    private fun setEarpiece(on: Boolean): Boolean {
        val am = audioManager()
        voiceKeys(true)
        if (savedVoiceVolume == null) {
            savedVoiceVolume = am.getStreamVolume(AudioManager.STREAM_VOICE_CALL)
            val target = scaled(
                am.getStreamVolume(AudioManager.STREAM_MUSIC),
                am.getStreamMaxVolume(AudioManager.STREAM_MUSIC),
                am.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL),
            )
            try { am.setStreamVolume(AudioManager.STREAM_VOICE_CALL, target, 0) } catch (_: Exception) {}
            appliedVoiceVolume = target
        }
        if (on && (headphonesConnected(am) || !hasEarpiece(am))) return false
        if (am.mode != AudioManager.MODE_IN_COMMUNICATION) am.mode = AudioManager.MODE_IN_COMMUNICATION
        routeTo(am, on)
        return true
    }

    @Suppress("DEPRECATION")
    private fun resetAudioRoute() {
        val am = audioManager()
        voiceKeys(false)
        if (Build.VERSION.SDK_INT >= 31) am.clearCommunicationDevice()
        am.isSpeakerphoneOn = false
        am.mode = AudioManager.MODE_NORMAL
        val applied = appliedVoiceVolume
        if (applied != null) {
            val now = am.getStreamVolume(AudioManager.STREAM_VOICE_CALL)
            if (now != applied) {
                // The volume buttons were used while it played: the normal volume follows.
                val media = scaled(now, am.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL), am.getStreamMaxVolume(AudioManager.STREAM_MUSIC))
                try { am.setStreamVolume(AudioManager.STREAM_MUSIC, media, 0) } catch (_: Exception) {}
            }
        }
        savedVoiceVolume?.let {
            try { am.setStreamVolume(AudioManager.STREAM_VOICE_CALL, it, 0) } catch (_: Exception) {}
        }
        savedVoiceVolume = null
        appliedVoiceVolume = null
    }

    @Suppress("DEPRECATION")
    private fun describeAudioRoute(): String {
        val am = audioManager()
        val out = if (Build.VERSION.SDK_INT >= 31) {
            when (am.communicationDevice?.type) {
                AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "ear speaker"
                AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "loudspeaker"
                null -> if (am.isSpeakerphoneOn) "loudspeaker" else "default"
                else -> "other (${am.communicationDevice?.type})"
            }
        } else if (am.isSpeakerphoneOn) "loudspeaker" else "ear speaker / default"
        return "$out, mode ${am.mode}, call volume ${am.getStreamVolume(AudioManager.STREAM_VOICE_CALL)}/" +
            "${am.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL)}, earpiece ${hasEarpiece(am)}, headphones ${headphonesConnected(am)}"
    }

    override fun onDestroy() {
        resetAudioRoute()
        setProximityScreenOff(false)
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // FLAG_SECURE before the Flutter surface attaches: blocks screenshots,
        // screen recording, casting to insecure displays and Recents thumbnails
        // on every screen (deck, profiles, requests, chat).
        // Skipped while vouby.allowScreenshots=true in android/gradle.properties (closed testing only).
        if (!BuildConfig.ALLOW_SCREENSHOTS) {
            window.setFlags(
                WindowManager.LayoutParams.FLAG_SECURE,
                WindowManager.LayoutParams.FLAG_SECURE,
            )
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        proximityChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vouby/proximity")
        proximityChannel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "on" -> result.success(setProximityScreenOff(true))
                "off" -> result.success(setProximityScreenOff(false))
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vouby/audio").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "earpiece" -> result.success(setEarpiece(call.arguments == true))
                    "voiceKeys" -> { voiceKeys(call.arguments == true); result.success(null) }
                    "reset" -> { resetAudioRoute(); result.success(null) }
                    "describe" -> result.success(describeAudioRoute())
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("audio_route", e.message, null)
            }
        }
        // Back on the home screen sends the app to the background (like the
        // Home button) instead of closing it, so nothing restarts.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vouby/app").setMethodCallHandler { call, result ->
            when (call.method) {
                "moveToBackground" -> result.success(moveTaskToBack(true))
                "screenshotsBlocked" -> result.success(!BuildConfig.ALLOW_SCREENSHOTS)
                else -> result.notImplemented()
            }
        }
    }
}
