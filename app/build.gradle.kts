import java.time.LocalDate
import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.aboutLibraries.android)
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
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    packaging {
        resources {
            excludes += listOf(
                "tables/Transcoder_*",
                "DebugProbesKt.bin",
                "META-INF/*.version",
                "META-INF/CHANGES",
                "META-INF/README.md",
            )
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }

    sourceSets["main"].assets.directories.add("build/generated/luaStubsAssets")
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

    implementation(libs.miuix.ui)
    implementation(libs.miuix.preference)
    implementation(libs.miuix.icons)
    implementation(libs.miuix.blur)
    implementation(libs.miuix.glass)
    implementation(libs.kyant.backdrop)
    implementation(libs.kyant.shapes)

    implementation(platform(libs.sora.editor.bom))
    implementation(libs.sora.editor)
    implementation(libs.sora.language.textmate)

    debugImplementation(libs.androidx.compose.ui.test.manifest)
    debugImplementation(libs.androidx.compose.ui.tooling)

    compileOnly(libs.libxposed.api)
    implementation(libs.libxposed.service)
    implementation(libs.dexkit)
    implementation(libs.libsu.core)
    implementation(libs.libsu.service)

    implementation(libs.aboutlibraries.core)
    implementation(libs.aboutlibraries.compose.m3)
    implementation(libs.apksig)

    // 模板测试源集（app/src/test、app/src/androidTest）
    testImplementation(libs.junit)
    androidTestImplementation(libs.androidx.junit)
    androidTestImplementation(libs.androidx.espresso.core)
}

aboutLibraries {
    collect {
        fetchRemoteLicense = false
        fetchRemoteFunding = false
    }
}


// ==================== Zig Native 自动 / 手动构建任务 ====================
val splyraResolvedNdkDir: File? = run {
    val lpFile = rootProject.file("local.properties")
    val lpProps = Properties()
    if (lpFile.isFile) {
        lpFile.inputStream().use { lpProps.load(it) }
    }
    val directNdk = sequenceOf(
        System.getenv("ANDROID_NDK_HOME"),
        System.getenv("ANDROID_NDK_ROOT"),
        lpProps.getProperty("ndk.dir"),
    )
        .filterNotNull()
        .map { it.trim() }
        .filter { it.isNotEmpty() }
        .map { File(it) }
        .firstOrNull { it.isDirectory }
    if (directNdk != null) {
        directNdk
    } else {
        sequenceOf(
            lpProps.getProperty("sdk.dir"),
            System.getenv("ANDROID_HOME"),
            System.getenv("ANDROID_SDK_ROOT"),
            System.getProperty("user.home")?.let { "$it/Android/Sdk" },
        )
            .filterNotNull()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .map { File(it, "ndk") }
            .filter { it.isDirectory }
            .flatMap { dir ->
                dir.listFiles()?.filter { it.isDirectory }?.sortedByDescending { it.name }?.asSequence()
                    ?: emptySequence()
            }
            .firstOrNull()
    }
}

val buildZigNative = tasks.register<Exec>("buildZigNative") {
    group = "native"
    description = "Compile Zig native code into jniLibs"

    workingDir = file("src/main/native")

    val zigCmd = buildList {
        add("zig")
        add("build")
        add("-Doptimize=ReleaseFast")
        if (splyraResolvedNdkDir != null) {
            add("-Dndk=${splyraResolvedNdkDir.absolutePath}")
        }
    }
    commandLine(zigCmd)

    // cross 也会读取 ANDROID_NDK_HOME；显式设置可让 -Dndk 缺省时仍能定位 NDK。
    if (splyraResolvedNdkDir != null) {
        environment("ANDROID_NDK_HOME", splyraResolvedNdkDir.absolutePath)
    }

    // 【核心：增量检测输入】只要 build.zig、splyra.map、libluajit.a 或 src 下任意 .zig/.h 文件变动，Gradle 就会触发重编
    inputs.file("src/main/native/build.zig")
    inputs.file("src/main/native/build.zig.zon")
    inputs.file("src/main/native/splyra.map")
    inputs.dir("src/main/native/deps/LuaJIT/libs")
    inputs.dir("src/main/native/include")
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

// ==================== Lua Stubs Assets 同步 ====================
val syncLuaStubsAssets = tasks.register<Sync>("syncLuaStubsAssets") {
    group = "build"
    description = "Sync lua-stubs/*.lua into generated assets for in-app Sora autocomplete"
    from(rootProject.file("lua-stubs")) {
        include("*.lua")
    }
    into(layout.buildDirectory.dir("generated/luaStubsAssets/lua-stubs"))
}

// ==================== GitHub 贡献者自动同步 ====================
val contributorsRepoProp = providers.gradleProperty("splyra.contributors.repo")
    .orElse("splyra-dev/Splyra")
val contributorsTokenProp = providers.gradleProperty("splyra.githubToken")
    .orElse(providers.environmentVariable("GITHUB_TOKEN"))
    .orElse(providers.environmentVariable("GH_TOKEN"))
val contributorsStrictProp = providers.gradleProperty("splyra.contributors.strict")
    .orElse("false")
val contributorsRefreshOnBuild = providers.gradleProperty("splyra.contributors.refresh")
    .map { it.equals("true", ignoreCase = true) }
    .orElse(false)

val refreshContributors = tasks.register<Exec>("refreshContributors") {
    group = "build"
    description = "Fetch GitHub contributors stats & avatars into app/src/main/assets/splyra_contributors.json"
    workingDir = rootProject.projectDir
    val scriptPath = rootProject.file("scripts/sync_contributors.py").absolutePath
    val repoSlug = contributorsRepoProp.get()
    val strictMode = contributorsStrictProp.get().equals("true", ignoreCase = true)
    val cmd = mutableListOf("python3", scriptPath, "--repo", repoSlug)
    if (strictMode) {
        cmd += "--strict"
    } else {
        cmd += "--git-fallback"
    }
    commandLine(cmd)
    val tok = contributorsTokenProp.orNull
    if (!tok.isNullOrBlank()) {
        environment("GITHUB_TOKEN", tok)
    }
}

// 【自动联动】每次打包 / Run APK 时，先自动检查是否需要重新编译 Zig 与同步 lua-stubs assets
tasks.matching { it.name == "preBuild" || it.name.startsWith("merge") && it.name.endsWith("Assets") }.configureEach {
    dependsOn(buildZigNative, syncLuaStubsAssets)
    if (contributorsRefreshOnBuild.get()) {
        dependsOn(refreshContributors)
    }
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
    description = "把 release APK 复制为 app/release/Splyra-<版本>.apk 并校验签名"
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
        val finalApk = File(releaseOutDir, "Splyra-$versionNameText.apk")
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

// ==================== Skill 打包 ====================
// doc/splyra-hook/ 单独发布，且**与 APK 解耦**：APK 迭代通常不需要重发 skill，
// 所以 release 只出 APK，skill 由单独的 packageSkill 任务产出。
//
// 元数据策略：SKILL.md 源文件里只维护 skill 自己的 `version`，以及 keywords 等静态内容；
// `splyra-version` / `cli-version` / `last-updated` 属于「每次打包才确定」的信息，
// **只在 zip 内的副本里注入**，不回写源文件——避免每发一次版就弄脏 git 工作区。
val skillDir: File = rootProject.file("doc/splyra-hook")

fun readLatestGitTagVersion(matchPattern: String, stripPrefix: String): String? {
    return try {
        val execOut = providers.exec {
            workingDir = rootProject.projectDir
            commandLine("git", "describe", "--tags", "--abbrev=0", "--match", matchPattern)
            isIgnoreExitValue = true
        }
        val rc = execOut.result.get().exitValue
        val out = execOut.standardOutput.asText.get().trim()
        if (rc == 0 && out.startsWith(stripPrefix) && out.length > stripPrefix.length) {
            out.removePrefix(stripPrefix)
        } else {
            null
        }
    } catch (_: Exception) {
        null
    }
}

fun readCliVersion(): String {
    val override = (project.findProperty("splyra.cliVersion") as String?)?.trim()
    if (!override.isNullOrEmpty()) return override
    readLatestGitTagVersion("cli-v*", "cli-v")?.let { return it }
    val cli = rootProject.file("splyra")
    if (!cli.isFile) return "unknown"
    val m = Regex("""(?m)^__version__\s*=\s*["']([^"']+)["']""").find(cli.readText(Charsets.UTF_8))
    return m?.groupValues?.get(1) ?: "unknown"
}

/** skill 自身版本：优先 `-Psplyra.skillVersion`，其次最新 `skill-v*` Tag，最后回退 SKILL.md */
fun readSkillVersion(): String {
    val override = (project.findProperty("splyra.skillVersion") as String?)?.trim()
    if (!override.isNullOrEmpty()) return override
    readLatestGitTagVersion("skill-v*", "skill-v")?.let { return it }
    val md = File(skillDir, "SKILL.md")
    if (!md.isFile) return "0.0.0"
    val text = md.readText(Charsets.UTF_8)
    val m = Regex("""(?m)^\s{2}version:\s*['"]?([^'"\s]+)['"]?\s*$""").find(text)
    return m?.groupValues?.get(1) ?: "0.0.0"
}

tasks.register<Zip>("packageSkill") {
    group = "release"
    description = "单独打包 skill 为 splyra-skill-<skill版本>.zip（不影响 APK，也不修改源文件）"

    val skillVersion = readSkillVersion()
    val apkVersion = splyraVersionName.removeSuffix("-dirty")
    val cliVersion = readCliVersion()
    val today = LocalDate.now().toString()

    archiveFileName.set("splyra-skill-$skillVersion.zip")
    destinationDirectory.set(File(projectDir, "release"))
    from(skillDir) {
        exclude("**/.DS_Store", "**/*.swp", "**/__pycache__/**")
        // 只改写 zip 内的这份副本，磁盘上的 SKILL.md 保持干净。
        // 仅替换 frontmatter 中首个 `  version:` 行并紧随注入运行时字段；
        // 若源文件已含同名运行时字段则就地替换，不会重复插入。
        filesMatching("SKILL.md") {
            var replacedVersion = false
            filter { line: String ->
                val indent = "  "
                val existing = mapOf(
                    "splyra-version" to apkVersion,
                    "cli-version" to cliVersion,
                    "last-updated" to "'$today'",
                )
                val m = Regex("^(\\s{2})([A-Za-z-]+):").find(line)
                val key = m?.groupValues?.get(2)
                when {
                    // 已有字段：就地更新
                    key != null && existing.containsKey(key) ->
                        "$indent$key: ${existing[key]}"
                    // frontmatter 首个 version 行：写入目标版本并插入运行时字段（保持固定顺序）
                    !replacedVersion && line.matches(Regex("\\s{2}version:.*")) -> {
                        replacedVersion = true
                        buildString {
                            append(indent).append("version: $skillVersion")
                            append('\n')
                            append(indent).append("splyra-version: $apkVersion")
                            append('\n')
                            append(indent).append("cli-version: $cliVersion")
                            append('\n')
                            append(indent).append("last-updated: '$today'")
                        }
                    }
                    else -> line
                }
            }
        }
    }
    // zip 内顶层目录名固定为 splyra-hook，解压即得完整 skill
    into("splyra-hook")

    doLast {
        val zf = archiveFile.get().asFile
        println("📚 Skill 包：${zf.absolutePath} (${zf.length() / 1024} KB)")
        println("   skill=$skillVersion  apk=$apkVersion  cli=$cliVersion  date=$today")
        println("   （这三个字段只写进了 zip 内的 SKILL.md，源文件未改动）")
    }
}

fun readLuaStubsVersion(): String {
    val override = (project.findProperty("splyra.stubsVersion") as String?)?.trim()
    if (!override.isNullOrEmpty()) return override
    val vf = rootProject.file("lua-stubs/VERSION")
    return if (vf.isFile) vf.readText(Charsets.UTF_8).trim().ifEmpty { "1.0.0" } else "1.0.0"
}

tasks.register<Zip>("packageLuaStubs") {
    group = "release"
    description = "单独打包 lua-stubs 为 splyra-lua-stubs-<stubs版本>.zip（与 APK 版本解耦）"

    val stubsVersion = readLuaStubsVersion()
    archiveFileName.set("splyra-lua-stubs-$stubsVersion.zip")
    destinationDirectory.set(File(projectDir, "release"))
    from(rootProject.file("lua-stubs")) {
        exclude("**/.DS_Store", "**/*.swp")
    }
    into("lua-stubs")

    doLast {
        val zf = archiveFile.get().asFile
        println("🧩 LuaLS Stubs 包：${zf.absolutePath} (${zf.length() / 1024} KB)")
        println("   stubs=$stubsVersion")
    }
}

// ==================== 一键发布 ====================
// ./gradlew release  ->  只出签名 APK：app/release/Splyra-<版本>.apk
// skill 与 APK 解耦，需要时单独跑：./gradlew packageSkill
tasks.register("release") {
    group = "release"
    description = "产出签名 APK 到 app/release/Splyra-<版本>.apk（skill 请单独跑 packageSkill）"
    dependsOn("collectReleaseApk")
}
