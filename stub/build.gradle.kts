import java.util.zip.ZipEntry
import java.util.zip.ZipFile

plugins {
    alias(libs.plugins.android.application)
}

val splyraBaseVersion: String =
    (rootProject.extra["splyraBaseVersionFromTag"] as String?) ?: "0.1.0"
val splyraGitShortHash: String =
    (rootProject.extra["splyraGitShortHash"] as String?) ?: "nogit"
val splyraIsDirty: Boolean =
    (rootProject.extra["splyraIsDirty"] as Boolean?) ?: false
val splyraCommitsSinceTag: Int =
    (rootProject.extra["splyraCommitsSinceTag"] as Int?) ?: 0
val splyraStubVersionTag: String = run {
    val core = if (splyraCommitsSinceTag > 0) {
        "$splyraBaseVersion-$splyraCommitsSinceTag-g$splyraGitShortHash"
    } else {
        "$splyraBaseVersion+$splyraGitShortHash"
    }
    (core + if (splyraIsDirty) "-dirty" else "").removeSuffix("-dirty")
}

val sharedRuntimeDir = layout.buildDirectory.get().asFile.resolve("generated/sharedRuntimeSrc")
val syncSharedRuntimeSources = tasks.register<Sync>("syncSharedRuntimeSources") {
    from(rootProject.file("app/src/main/java")) {
        include("com/kulipai/splyra/bridge/**")
        include("com/kulipai/splyra/loader/**")
    }
    into(sharedRuntimeDir)
}

android {
    namespace = "com.kulipai.splyra.stub"
    compileSdk {
        version = release(37) {
            minorApiLevel = 2
        }
    }

    defaultConfig {
        // 全局唯一占位符，供 splyra build 改写 AXML StringPool / TypedValue
        applicationId = "com.kulipai.splyra.stub.placeholder"
        minSdk = 26
        targetSdk = 37
        versionCode = 99999999
        versionName = "__SPLYRA_VER_NAME__"

        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = false
        }
    }

    androidResources {
        noCompress += listOf("sly")
    }

    buildTypes {
        release {
            // Stub 不含 Compose / AndroidX 体积本身极小，关闭混淆以 100% 保留反射入口与调试可读性
            isMinifyEnabled = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    sourceSets["main"].apply {
        java.directories.add("build/generated/sharedRuntimeSrc")
        kotlin.directories.add("build/generated/sharedRuntimeSrc")
        jniLibs.directories.add("../app/src/main/jniLibs")
    }
}

dependencies {
    compileOnly(libs.libxposed.api)
    compileOnly(libs.androidx.annotation)
    implementation(libs.libxposed.service)
    implementation(libs.dexkit)
}

tasks.matching { it.name == "preBuild" || it.name.startsWith("compile") }.configureEach {
    dependsOn(":app:buildZigNative", syncSharedRuntimeSources)
}

val stubReleaseDir: File = file("build/outputs/apk/release")
val rootReleaseDir: File = rootProject.file("app/release")

tasks.register("buildStub") {
    group = "release"
    description = "构建极简 Standalone Stub 壳 APK 到 app/release/ 并校验零 Provider / 压缩与图标合规性"
    dependsOn("assembleRelease")

    val versionTag = splyraStubVersionTag
    val srcDir = stubReleaseDir
    val outDir = rootReleaseDir
    val buildToolsDir = sequenceOf(
        System.getenv("ANDROID_HOME"),
        System.getenv("ANDROID_SDK_ROOT"),
        System.getProperty("user.home")?.let { "$it/Android/Sdk" },
    ).filterNotNull()
        .map { File(it, "build-tools") }
        .filter { it.isDirectory }
        .flatMap { dir ->
            dir.listFiles()?.sortedByDescending { it.name }?.asSequence() ?: emptySequence()
        }
        .firstOrNull { File(it, "aapt2").canExecute() }
    val aapt2 = buildToolsDir?.let { File(it, "aapt2") }?.takeIf { it.canExecute() }
    val dexdump = buildToolsDir?.let { File(it, "dexdump") }?.takeIf { it.canExecute() }

    doLast {
        val apk = srcDir
            .takeIf { it.isDirectory }
            ?.walkTopDown()
            ?.filter { it.isFile && it.name.endsWith(".apk") }
            ?.maxByOrNull { it.lastModified() }
            ?: throw GradleException("未找到 :stub release APK，请检查 ${srcDir.absolutePath}")

        outDir.mkdirs()
        val dest = File(outDir, "Splyra-stub-$versionTag.apk")
        apk.copyTo(dest, overwrite = true)

        ZipFile(dest).use { zip ->
            val names = zip.entries().asSequence().map { it.name }.toSet()
            require("lib/arm64-v8a/libsplyra.so" in names) {
                "Stub APK 缺少 lib/arm64-v8a/libsplyra.so"
            }
            require("assets/splyra_standalone.json" in names) {
                "Stub APK 缺少 assets/splyra_standalone.json"
            }
            require("resources.arsc" in names) {
                "Stub APK 缺少 resources.arsc"
            }
            require(names.none { "mipmap-anydpi" in it }) {
                "Stub APK 不应包含 mipmap-anydpi 自适应 XML 图标"
            }
            require(names.any { it.startsWith("res/") && it.endsWith(".png") }) {
                "Stub APK 缺少静态 PNG 图标"
            }
            val soEntry = zip.getEntry("lib/arm64-v8a/libsplyra.so")
            require(soEntry.method == ZipEntry.STORED) {
                "libsplyra.so 必须为 ZIP_STORED（实际 method=${soEntry.method}）"
            }

            val dexEntries = zip.entries().asSequence()
                .filter { it.name.matches(Regex("""classes\d*\.dex""")) }
                .toList()
            if (dexEntries.isEmpty()) {
                throw GradleException("Stub APK 缺少 classes.dex！")
            }
            val dexCorpus = dexEntries.joinToString("\n") { e ->
                zip.getInputStream(e).use { it.readBytes().toString(Charsets.ISO_8859_1) }
            }
            val requiredClasses = listOf(
                "Lcom/kulipai/splyra/loader/SplyraModule;",
                "Lcom/kulipai/splyra/bridge/JavaBridge;",
                "Lcom/kulipai/splyra/bridge/ui/UiBridge;",
                "Lcom/kulipai/splyra/bridge/dex/DexBridge;",
                "Lcom/kulipai/splyra/stub/StubInfoActivity;",
            )
            val missingClasses = requiredClasses.filter { it !in dexCorpus }
            if (missingClasses.isNotEmpty()) {
                throw GradleException("Stub DEX 缺少核心运行时类：${missingClasses.joinToString(", ")}")
            }
        }

        if (dexdump != null) {
            val proc = ProcessBuilder(
                dexdump.absolutePath, dest.absolutePath
            ).redirectErrorStream(true).start()
            val dexOut = proc.inputStream.bufferedReader().readText()
            val rc = proc.waitFor()
            if (rc != 0) {
                throw GradleException("dexdump 校验失败 ($rc):\n${dexOut.take(500)}")
            }
            for (desc in listOf(
                "Class descriptor  : 'Lcom/kulipai/splyra/loader/SplyraModule;'",
                "Class descriptor  : 'Lcom/kulipai/splyra/bridge/JavaBridge;'",
                "Class descriptor  : 'Lcom/kulipai/splyra/bridge/XposedLifecycleBridge;'",
                "Class descriptor  : 'Lcom/kulipai/splyra/bridge/ui/UiBridge;'",
                "Class descriptor  : 'Lcom/kulipai/splyra/bridge/ui/UiXposedHooks;'",
                "Class descriptor  : 'Lcom/kulipai/splyra/stub/StubApp;'",
                "Class descriptor  : 'Lcom/kulipai/splyra/stub/StubInfoActivity;'",
                "Class descriptor  : 'Lio/github/libxposed/service/XposedProvider;'",
            )) {
                if (desc !in dexOut) {
                    throw GradleException("dexdump 未在 Stub DEX 中找到已编译类定义: $desc")
                }
            }
            for (isolatedCls in listOf(
                "Lcom/kulipai/splyra/bridge/JavaBridge;",
                "Lcom/kulipai/splyra/bridge/ui/UiBridge;",
            )) {
                val marker = "Class descriptor  : '$isolatedCls'"
                val section = dexOut.substringAfter(marker, "")
                    .substringBefore("Class descriptor  : '")
                if ("Lio/github/libxposed/api/" in section) {
                    throw GradleException(
                        "Stub DEX 类 $isolatedCls 仍直接引用 Lio/github/libxposed/api/，" +
                            "在模块独立 UI 进程反射时会触发 NoClassDefFoundError！\n$section"
                    )
                }
            }
        }

        if (aapt2 != null) {
            val proc = ProcessBuilder(
                aapt2.absolutePath, "dump", "xmltree", "--file", "AndroidManifest.xml", dest.absolutePath
            ).redirectErrorStream(true).start()
            val dump = proc.inputStream.bufferedReader().readText()
            val rc = proc.waitFor()
            if (rc != 0) {
                throw GradleException("aapt2 dump AndroidManifest.xml 失败 ($rc):\n$dump")
            }
            if ("com.kulipai.splyra.stub.LauncherAlias" !in dump) {
                throw GradleException("Stub APK 的 AndroidManifest.xml 缺少 com.kulipai.splyra.stub.LauncherAlias！\n$dump")
            }
            val expectedAuthority = "com.kulipai.splyra.stub.placeholder.XposedService"
            val providerBlocks = dump.split(Regex("""(?=\n\s*E:\s+provider\s*\()""")).drop(1)
            if (providerBlocks.size != 1 || expectedAuthority !in providerBlocks[0]) {
                throw GradleException(
                    "Stub APK 的 AndroidManifest.xml 必须仅包含 $expectedAuthority Provider，防止多模块冲突！\n$dump"
                )
            }
        }

        val kb = dest.length() / 1024
        println()
        println("📦 Stub 壳 APK 构建并校验通过：${dest.absolutePath} (${kb} KB)")
        println("   • 零 <provider> 冲突  • 无 mipmap-anydpi  • .so ZIP_STORED  • DEX 核心类校验通过  • 唯一 AXML 占位符就绪")
        println()
    }
}
