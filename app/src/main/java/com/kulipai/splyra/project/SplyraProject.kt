package com.kulipai.splyra.project

import java.io.File

data class SplyraProject(
    val id: String,
    val dir: File,
    val name: String,
    val version: String,
    val targetPackage: String,
    val entry: String,
    val description: String,
    val lastModified: Long,
    val fileCount: Int,
)

enum class ProjectTemplate(
    val id: String,
    val title: String,
    val summary: String,
) {
    BASIC("basic", "基础模板", "标准 onNativeInit + onPackageReady 起手结构"),
    UI("ui", "悬浮窗模板", "内置 Ui.Overlay / Ui.Tab / Ui.LogView / Ui.ReplBox"),
    DEX("dex", "DexKit 模板", "内置 Dex.cached 方法签名缓存扫描示例"),
    IL2CPP("il2cpp", "IL2CPP 模板", "Unity 游戏 Il2Cpp.perform 程序集枚举示例"),
}

data class ProjectFileNode(
    val file: File,
    val relativePath: String,
    val name: String,
    val isDirectory: Boolean,
    val depth: Int,
)

data class PushResult(
    val success: Boolean,
    val channel: String,
    val message: String,
)
