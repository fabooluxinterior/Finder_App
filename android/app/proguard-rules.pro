# ZEGOCLOUD Express (voice calls): its native library looks up these Java classes by name, so the release build's
# code shrinker (R8) must not remove or rename them. Without this the audio engine cannot start ("engine" error).
-keep class **.zego.** { *; }
-keep class **.**.zego_effects.** { *; }
-keep class im.zego.** { *; }
-dontwarn im.zego.**
