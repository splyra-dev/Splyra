plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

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
        versionCode = 1
        versionName = "0.1.0"

    }

    buildTypes {
        release {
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