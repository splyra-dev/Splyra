// Top-level build file where you can add configuration options common to all sub-projects/modules.
plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.kotlin.compose) apply false
    alias(libs.plugins.aboutLibraries.android) apply false
}

// 版本号自动推导（git 提交数 -> versionCode，短 hash -> versionName 后缀）
// 必须在 app 模块应用前执行，app/build.gradle.kts 通过 rootProject.extra 读取结果。
apply(from = rootProject.file("gradle/versioning.gradle.kts"))

tasks.register("buildStub") {
    group = "release"
    description = "构建极简 Standalone Stub 壳 APK 到 app/release/"
    dependsOn(":stub:buildStub")
}
