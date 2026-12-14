# Stack traces & reflection / serialization metadata
-keepattributes SourceFile,LineNumberTable,Signature,InnerClasses,EnclosingMethod,*Annotation*
-renamesourcefileattribute SourceFile

# Preserve native JNI methods & MainActivity JNI registration (Zig main.zig registers com/kulipai/splyra/MainActivity)
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}
-keep class com.kulipai.splyra.MainActivity {
    native <methods>;
}

# Keep Xposed module entrypoints, LibXposed service/API, and Zig/Lua reflection bridge
-keep class com.kulipai.splyra.loader.** { *; }
-keep class com.kulipai.splyra.bridge.** { *; }
-keep class io.github.libxposed.** { *; }

# Keep DexKit JNI & FlatBuffers schema classes used by DexBridge
-keep class org.luckypray.dexkit.** { *; }

# Keep Sora Editor TextMate models, Joni regex nodes, and UTF-8 / ASCII encodings
-keep class org.eclipse.tm4e.languageconfiguration.internal.model.** { *; }
-keep class io.github.rosemoe.sora.langs.textmate.registry.model.** { *; }
-keep class org.joni.ast.QuantifierNode { *; }
-keep class org.jcodings.specific.UTF8Encoding { *; }
-keep class org.jcodings.specific.ASCIIEncoding { *; }
-keep class org.jcodings.specific.USASCIIEncoding { *; }
-dontwarn io.github.rosemoe.oniguruma.**
-dontwarn org.snakeyaml.**
-dontwarn org.jcodings.**
-dontwarn org.joni.**

# Keep AboutLibraries kotlinx.serialization models for R.raw.aboutlibraries
-keep class com.mikepenz.aboutlibraries.Libs { *; }
-keep class com.mikepenz.aboutlibraries.Libs$** { *; }
-keep class com.mikepenz.aboutlibraries.entity.** { *; }

# Keep Android apksig engine used for in-app standalone module APK signing & verification
-keep class com.android.apksig.** { *; }
-dontwarn com.android.apksig.**

# Keep libsu RootService & KpmNative / HostSandboxNative / KpmBridgeController JNI entrypoints
-keep class com.kulipai.splyra.runtime.KpmRootService { *; }
-keep class com.kulipai.splyra.runtime.KpmNative {
    native <methods>;
}
-keep class com.kulipai.splyra.runtime.HostSandboxNative {
    native <methods>;
}
-keep class com.kulipai.splyra.runtime.KpmBridgeController {
    public static int[] nativeBridgeFindPids(java.lang.String, int);
    public static java.lang.String nativeBridgeReadProcMaps(int);
    public static int[] nativeBridgeListTids(int);
}
