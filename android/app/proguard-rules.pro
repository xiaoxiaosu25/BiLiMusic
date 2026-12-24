# BiLiMusic Android R8 / ProGuard keep rules

# General attributes needed for annotations, generics, inner classes, and Parcelable
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-keepclassmembers class * implements android.os.Parcelable {
    public static final ** CREATOR;
}

# Flutter embedding & app entrypoints
-keep class app.bilimusic.bilimusic.** { *; }
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }

# media_kit / libmpv / mediakitandroidhelper (JNI callbacks & native methods)
-keep class com.alexmercerind.mediakitandroidhelper.** { *; }
-keep class com.alexmercerind.media_kit_libs_android_audio.** { *; }
-keepclasseswithmembers class com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper {
    native <methods>;
}

# sqlite3 / Dart JNI bridge / sqflite
-keep class com.github.dart_lang.jni.** { *; }
-keep class com.github.dart_lang.jni_flutter.** { *; }
-keep class com.tekartik.sqflite.** { *; }

# audio_service / audio_session / androidx.media (MediaBrowserService & MediaSession)
-keep class com.ryanheise.audioservice.** { *; }
-keep class com.ryanheise.audio_session.** { *; }
-keep class androidx.media.** { *; }
-keep class android.support.v4.media.** { *; }
-keepclassmembers class * extends androidx.media.MediaBrowserServiceCompat { *; }
-keepclassmembers class * extends android.support.v4.media.session.MediaSessionCompat$Callback { *; }

# flutter_secure_storage & Google Tink / AndroidKeyStore ciphers
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-dontwarn org.joda.time.**

# Remaining Flutter Android plugins
-keep class com.mr.flutter.plugin.filepicker.** { *; }
-keep class io.flutter.plugins.urllauncher.** { *; }
-keep class io.flutter.plugins.pathprovider.** { *; }
