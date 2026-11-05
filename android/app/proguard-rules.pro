# IJK 0.8.8 JNI invokes these classes/members by their original names.
-keep class tv.danmaku.ijk.media.** { *; }

# Flutter's native/Java boundary. Other embedding/plugin code uses normal
# references and the consumer rules shipped with its libraries.
-keep class io.flutter.embedding.engine.FlutterJNI { *; }
-keep class io.flutter.embedding.engine.FlutterJNI$* { *; }
-keep class io.flutter.view.AccessibilityBridge { *; }
-keep class io.flutter.view.AccessibilityBridge$* { *; }
-keep class io.flutter.embedding.engine.dart.DartMessenger { *; }

# Media3 locates FFmpeg by reflection; its decoder also has JNI callbacks.
-keep class androidx.media3.decoder.ffmpeg.** { *; }
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}
-keepattributes Signature,*Annotation*,InnerClasses,EnclosingMethod
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# Optional deferred components are not included in this application.
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
