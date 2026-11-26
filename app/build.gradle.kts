import java.time.LocalDate
import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

// ==================== 版本号 ====================
// 基础版本取最近一个 vX.Y.Z tag（HEAD 超前 tag 时仍沿用该 tag 的版本号），
// 没有 tag 才回退到这里的常量。
// versionName 形如：
//   HEAD 恰在 tag 上       0.2.0+057239d
//   HEAD 超前 tag 2 个提交  0.2.0-2-g057239d
//   没有任何 tag           0.1.0+057239d
// 提交数同时用作 versionCode。
val splyraBaseVersion: String =
    (rootProject.extra["splyraBaseVersionFromTag"] as String?) ?: "0.1.0"
val splyraGitShortHash: String =
    (rootProject.extra["splyraGitShortHash"] as String?) ?: "nogit"
val splyraCommitCount: Int =
    (rootProject.extra["splyraGitCommitCount"] as Int?) ?: 1
val splyraIsDirty: Boolean =
    (rootProject.extra["splyraIsDirty"] as Boolean?) ?: false
val splyraCommitsSinceTag: Int =
    (rootProject.extra["splyraCommitsSinceTag"] as Int?) ?: 0
val splyraVersionName: String = run {
    // 超前 tag 时用 git describe 的标准写法 <版本>-<距离>-g<hash>，
    // 一眼能看出这版比上个发布多了几个提交。
    val core = if (splyraCommitsSinceTag > 0) {
        "$splyraBaseVersion-$splyraCommitsSinceTag-g$splyraGitShortHash"
    } else {
        "$splyraBaseVersion+$splyraGitShortHash"
    }
    core + if (splyraIsDirty) "-dirty" else ""
}

// ==================== 签名配置 ====================
// 从仓库根的 keystore.properties 读取（已被 .gitignore 排除，绝不可入库）：
//   storeFile=<你的 .jks 路径>
//   storePassword=<store 口令>
//   keyAlias=<密钥别名>
//   keyPassword=<key 口令>
// 仓库内只有 keystore.properties.example 模板，不含任何真实路径或口令。
// 文件缺失时 release 任务会明确报错而不是悄悄产出未签名 APK。
//
// 可用 -Psplyra.keystoreFile=/path/to/other.properties 指向别处，
// 便于自动化测试在不触碰真实签名配置的前提下验证签名流程。
val keystorePropertiesFile: File = run {
    val override = (project.findProperty("splyra.keystoreFile") as String?)?.trim()
    if (!override.isNullOrEmpty()) {
        // 相对路径按仓库根解析，绝对路径原样使用
        rootProject.file(override)
    } else {
        rootProject.file("keystore.properties")
    }
}
val keystoreProperties: Properties = Properties()
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}
val storeFileProp: String? = keystoreProperties.getProperty("storeFile")
val hasReleaseSigning = keystorePropertiesFile.exists() && !storeFileProp.isNullOrBlank()

android {
    namespace = "com.kulipai.splyra"
    compileSdk {
        version = release(37) {
            minorApiLevel = 2
        }

    }

    defaultConfig {
        applicationId = "com.kulipai.splyra"
        minSdk = 26
        targetSdk = 37
        versionCode = splyraCommitCount
        versionName = splyraVersionName

        // 只把 arm64-v8a 打进 APK。
        // Zig 端仍编译全部四个架构到 src/main/jniLibs，这里由 AGP 过滤掉其余三个，
        // 好处是 native 代码零改动，需要其它 ABI 时只改这一行即可。
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                // 同时产出 v1/v2/v3 签名，兼容老设备与 LSPosed 的安装校验
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
            optimization {
                enable = true
                packageScope = setOf("androidx.**", "kotlin.**", "kotlinx.**")
            }
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    buildFeatures {
        compose = true
    }
}

dependencies {
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.ktx)

    debugImplementation(libs.androidx.compose.ui.test.manifest)
    debugImplementation(libs.androidx.compose.ui.tooling)

    compileOnly(libs.libxposed.api)
    implementation(libs.libxposed.service)
    implementation(libs.dexkit)
}


// ==================== Zig Native 自动 / 手动构建任务 ====================
val buildZigNative = tasks.register<Exec>("buildZigNative") {
    group = "native"
    description = "Compile Zig native code into jniLibs"

    workingDir = file("src/main/native")

    commandLine("zig", "build", "-Doptimize=ReleaseFast")

    // 【核心：增量检测输入】只要 build.zig、splyra.map、libluajit.a 或 src 下任意 .zig/.h 文件变动，Gradle 就会触发重编
    inputs.file("src/main/native/build.zig")
    inputs.file("src/main/native/splyra.map")
    inputs.dir("src/main/native/deps/LuaJIT/libs")
    inputs.dir("src/main/native/src")

    // 【核心：声明输出目录】如果输入没变且 jniLibs 存在，Gradle 自动跳过 (UP-TO-DATE)
    outputs.dir("src/main/jniLibs")
}

// 可选：加一个清理任务，方便手动强制重编
tasks.register<Delete>("cleanZigNative") {
    group = "native"
    description = "Clean Zig build cache and generated jniLibs"
    delete("src/main/native/.zig-cache", "src/main/native/zig-out", "src/main/jniLibs")
}

// 【自动联动】每次打包 / Run APK 时，先自动检查是否需要重新编译 Zig
tasks.matching { it.name == "preBuild" }.configureEach {
    dependsOn(buildZigNative)
}

// ==================== 发布前校验 ====================
// 缺少签名配置时不让 assembleRelease 静默产出未签名包（那种包装不上且难排查）。
// 这里用 taskGraph.whenReady 在“确定要跑 release 任务”时抛出，
// 而不是 doFirst 闭包——后者会把脚本对象带进 configuration cache 而报错。
run {
    val missingSigningMessage =
        """
        |⚠️  未找到发布签名配置：${keystorePropertiesFile.absolutePath}
        |
        |   1) 复制模板：cp keystore.properties.example keystore.properties
        |   2) 填入你自己的 keystore 路径与口令（该文件不会入库）
        |
        |   需要的四个字段：
        |     storeFile=<你的 .jks 路径>
        |     storePassword=<store 口令>
        |     keyAlias=<密钥别名，可用 keytool -list 查看>
        |     keyPassword=<key 口令>
        |
        |   只想打调试包：./gradlew assembleDebug
        """.trimMargin()
    val signingReady = hasReleaseSigning
    gradle.taskGraph.whenReady {
        if (!signingReady && allTasks.any { it.name == "packageRelease" }) {
            throw GradleException(missingSigningMessage)
        }
    }
}

// 打印将要产出的版本号，便于 CI / 发布脚本读取。
// 注意：闭包里不能直接引用脚本级 val（会把脚本对象序列化进 configuration cache），
// 所以先取值成局部常量。
run {
    val codeText = splyraCommitCount.toString()
    val nameText = splyraVersionName
    tasks.register("printVersion") {
        group = "help"
        description = "打印本次构建的 versionCode / versionName"
        doLast {
            println("versionCode=$codeText")
            println("versionName=$nameText")
        }
    }
}

// ==================== 发布产物：重命名 + 签名校验 ====================
// 用独立任务而不是挂在 packageRelease 的 doLast 上：
// packageRelease 一旦 UP-TO-DATE 就不会执行 doLast，产物就不会被重命名。
// 闭包里只捕获 File / String，避免把 Project 带进 configuration cache。
val releaseApkDirs: List<File> = listOf(
    file("build/outputs/apk/release"),
    file("build/outputs/apk"),
)

tasks.register("collectReleaseApk") {
    group = "release"
    description = "把 release APK 复制为 app/release/Splyra-<版本>.apK 并校验签名"
    dependsOn("assembleRelease")

    val versionNameText = splyraVersionName.removeSuffix("-dirty")
    val versionCodeText = splyraCommitCount.toString()
    val apkDirs = releaseApkDirs
    // 明确指向 app/release，file("release") 会跟随 Gradle 的工作目录而不稳定
    val releaseOutDir = File(projectDir, "release")
    val apksigner = sequenceOf(
        System.getenv("ANDROID_HOME"),
        System.getenv("ANDROID_SDK_ROOT"),
        System.getProperty("user.home")?.let { "$it/Android/Sdk" },
    ).filterNotNull()
        .map { File(it, "build-tools") }
        .filter { it.isDirectory }
        .flatMap { dir ->
            dir.listFiles()?.sortedByDescending { it.name }?.asSequence() ?: emptySequence()
        }
        .map { File(it, "apksigner") }
        .firstOrNull { it.canExecute() }

    doLast {
        val apk = apkDirs
            .filter { it.isDirectory }
            .flatMap { dir ->
                dir.walkTopDown().filter { it.isFile && it.name.endsWith(".apk") }.toList()
            }
            .maxByOrNull { it.lastModified() }
        println()
        if (apk == null) {
            println("⚠️  未找到 release APK 产物，请检查 build/outputs/apk/release/")
            return@doLast
        }
        releaseOutDir.mkdirs()
        // 后缀故意写成 .apK（大写 K）：QQ 传文件时不会把它识别为 apk 而自动改名/拦截
        val finalApk = File(releaseOutDir, "Splyra-$versionNameText.apK")
        apk.copyTo(finalApk, overwrite = true)
        println("🔐 签名成功：${finalApk.absolutePath}")
        println("📦 版本：$versionNameText  (versionCode=$versionCodeText)")
        if (apksigner != null) {
            val proc = ProcessBuilder(
                apksigner.absolutePath, "verify", "--print-certs", finalApk.absolutePath
            ).redirectErrorStream(true).start()
            val out = proc.inputStream.bufferedReader().readText()
            val code = proc.waitFor()
            if (code == 0) {
                out.lineSequence()
                    .firstOrNull { "certificate DN" in it }
                    ?.let { println("✅ 证书：${it.substringAfter("certificate DN:")}") }
                out.lineSequence()
                    .firstOrNull { "SHA-256 digest" in it }
                    ?.let { println("🔑 SHA-256：${it.substringAfter("SHA-256 digest:").trim()}") }
            } else {
                println("❌ apksigner 校验失败（退出码 $code）：")
                out.trim().lines().take(5).forEach { println("   $it") }
            }
        } else {
            println("⚠️  未找到 apksigner，跳过签名校验（设置 ANDROID_HOME 或装 build-tools）")
        }
        println()
    }
}

// ==================== Skill 元数据同步与打包 ====================
// doc/splyra-hook/ 会单独作为 zip 发布。版本号分散在三处，容易漂移，这里统一处理：
//   version        -> skill 自身版本，仓库内维护（splyra.json 风格的常量）
//   splyra-version -> 跟随 APK 的 versionName
//   cli-version    -> 跟随 ./splyra 脚本里的 __version__
//   last-updated   -> 执行本任务当天
// 设计成独立任务而非挂在 assembleRelease 上：构建不改源文件，避免工作区变脏。
val skillDir: File = rootProject.file("doc/splyra-hook")
val skillMd: File = File(skillDir, "SKILL.md")

fun readCliVersion(): String {
    val cli = rootProject.file("splyra")
    if (!cli.isFile) return "unknown"
    val m = Regex("""(?m)^__version__\s*=\s*["']([^"']+)["']""").find(cli.readText(Charsets.UTF_8))
    return m?.groupValues?.get(1) ?: "unknown"
}

tasks.register("updateSkillMeta") {
    group = "release"
    description = "把当前 APK 版本 / CLI 版本 / 日期写回 doc/splyra-hook/SKILL.md"

    // 值在配置阶段算好，闭包里只捕获 String / File，兼容 configuration-cache。
    // 改写逻辑也放进闭包内部，避免引用脚本级函数而把脚本对象序列化进去。
    val apkVersion = splyraVersionName.removeSuffix("-dirty")
    val cliVersion = readCliVersion()
    val today = LocalDate.now().toString()
    val target = skillMd

    doLast {
        if (!target.isFile) {
            println("⚠️  未找到 $target，跳过 skill 元数据同步")
            return@doLast
        }
        fun setField(text: String, key: String, value: String): String {
            val re = Regex("(?m)^(\\s{2})" + Regex.escape(key) + ":\\s*.*$")
            return if (re.containsMatchIn(text)) {
                re.replace(text, "$1$key: $value")
            } else {
                text.replaceFirst(Regex("(?m)^metadata:\\s*$"), "metadata:\n  $key: $value")
            }
        }
        val before = target.readText(Charsets.UTF_8)
        var after = before
        after = setField(after, "splyra-version", apkVersion)
        after = setField(after, "cli-version", cliVersion)
        after = setField(after, "last-updated", "'$today'")
        if (after == before) {
            println("ℹ️  SKILL.md 元数据已是最新（splyra=$apkVersion cli=$cliVersion date=$today）")
        } else {
            target.writeText(after, Charsets.UTF_8)
            println("✅ 已更新 SKILL.md 元数据：splyra-version=$apkVersion cli-version=$cliVersion last-updated=$today")
        }
    }
}

tasks.register<Zip>("packageSkill") {
    group = "release"
    description = "把 doc/splyra-hook 打成 splyra-skill-<版本>.zip（解压即为完整 skill 目录）"

    archiveFileName.set("splyra-skill-${splyraVersionName.removeSuffix("-dirty")}.zip")
    destinationDirectory.set(File(projectDir, "release"))
    from(skillDir) {
        // 排除开发者本地残留，保证 zip 干净
        exclude("**/.DS_Store", "**/*.swp", "**/__pycache__/**")
    }
    // zip 内顶层目录名固定为 splyra-hook
    into("splyra-hook")

    // 先同步元数据，避免包里版本号落后
    dependsOn("updateSkillMeta")
    // 元数据改过之后要重新打包，否则 Gradle 会认为输入没变
    mustRunAfter("updateSkillMeta")

    doLast {
        val zf = archiveFile.get().asFile
        println("📚 Skill 包：${zf.absolutePath} (${zf.length() / 1024} KB)")
    }
}

// ==================== 一键发布 ====================
// ./gradlew release  ->  同步 skill 元数据 + 打 skill zip + 出签名 APK
// 两个产物都落在 app/release/：
//   Splyra-<版本>.apK
//   splyra-skill-<版本>.zip
tasks.register("release") {
    group = "release"
    description = "一键产出发布包：Splyra-<版本>.apK 与 splyra-skill-<版本>.zip"
    dependsOn("collectReleaseApk", "packageSkill")
}