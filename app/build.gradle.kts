import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

// ==================== 版本号 ====================
// 基础版本由 tag（vX.Y.Z）优先，其次回退到这里的常量。
// 提交数作为 versionCode，短 hash 拼到 versionName 末尾，便于把 APK 反查到源码。
val splyraBaseVersion: String =
    (rootProject.extra["splyraBaseVersionFromTag"] as String?) ?: "0.1.0"
val splyraGitShortHash: String =
    (rootProject.extra["splyraGitShortHash"] as String?) ?: "nogit"
val splyraCommitCount: Int =
    (rootProject.extra["splyraGitCommitCount"] as Int?) ?: 1
val splyraIsDirty: Boolean =
    (rootProject.extra["splyraIsDirty"] as Boolean?) ?: false
val splyraVersionName: String =
    "$splyraBaseVersion+$splyraGitShortHash" + if (splyraIsDirty) "-dirty" else ""

// ==================== 签名配置 ====================
// 从仓库根的 keystore.properties 读取（该文件已被 .gitignore 排除，绝不可入库）：
//   storeFile=/absolute/path/to/kulipai.jks
//   storePassword=******
//   keyAlias=******
//   keyPassword=******
// 文件缺失时 release 任务会明确报错而不是悄悄产出未签名 APK。
val keystorePropertiesFile = rootProject.file("keystore.properties")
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
// 缺少签名配置时不让 assembleRelease 静默产出未签名包（那种包装不上且难排查）。
// 这里用 taskGraph.whenReady 在“确定要跑 release 任务”时抛出，
// 而不是 doFirst 闭包——后者会把脚本对象带进 configuration cache 而报错。
run {
    val missingSigningMessage =
        """
        |未找到发布签名配置：${keystorePropertiesFile.absolutePath}
        |
        |请在该文件写入（路径可自定，文件本身不会入库）：
        |  storeFile=/home/you/Desktop/tokens/kulipai.jks
        |  storePassword=你的store口令
        |  keyAlias=你的key别名
        |  keyPassword=你的key口令
        |
        |只想打调试包请改用：./gradlew assembleDebug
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