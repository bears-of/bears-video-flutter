# Keep Flutter embedding & plugin entry points
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }

# Keep media_kit JNI bridges & native helpers
-keep class com.alexmercerind.media_kit_video.** { *; }
-keep class com.alexmercerind.mediakitandroidhelper.** { *; }
-keep class com.alexmercerind.media_kit_libs_android_video.** { *; }

# Keep app MainActivity
-keep class com.bearsof.bears_video.** { *; }

# Keep JNI native methods across all plugins
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}

-dontwarn io.flutter.embedding.**
-dontwarn com.alexmercerind.**
