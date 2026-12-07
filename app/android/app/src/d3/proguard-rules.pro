# Merged only into the d3 flavor. Flutter sets release minify on, and the
# harness reads these two private fields by name after R8.
-keepclassmembers class com.it_nomads.fluttersecurestorage.FlutterSecureStorage {
    private com.it_nomads.fluttersecurestorage.ciphers.StorageCipher storageCipher;
    private android.content.SharedPreferences preferences;
}

# Manifest components, plus the fault payload records this simple name.
-keep class com.example.muse_app.d3.D3MainWriterService { *; }
-keep class com.example.muse_app.d3.D3SideWriterService { *; }
-keep class com.example.muse_app.d3.D3InjectedFaultException { *; }

# AndroidJUnitRunner.onCreate loads androidx.tracing.Trace from the target
# process. AGP drops that class from the androidTest dex because this app
# already depends on it, then release R8 removes the unused class. The
# runner still names Landroidx/tracing/Trace;. Keep that name in d3 only.
-keep class androidx.tracing.Trace { *; }

# The androidTest runtime classpath omits libraries expected from the target.
# Keep the Kotlin runtime in d3 only so AndroidJUnitRunner can load in release.
-keep class kotlin.** { *; }
