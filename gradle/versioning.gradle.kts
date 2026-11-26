// ==================== 版本号自动推导 ====================
//
// 规则：
//   versionName = <基础版本>+<短 hash>[-dirty]
//     - 基础版本来自 app/build.gradle.kts 的 `splyraBaseVersion`（默认 "0.1.0"）
//     - 若 HEAD 正好打在 vX.Y.Z tag 上，则用 tag 作为基础版本
//     - 工作区有未提交改动时追加 -dirty
//   versionCode = git 提交总数（确定性：同一个 commit 永远同一个号）
//
// 为什么用 ValueSource：本项目启用了 configuration-cache，
// 在配置阶段直接执行 git 命令会被判定为“不可缓存”，
// 用 providers.of(...).get() 才能在缓存命中时复用结果。
//
// 注意：versionCode 由提交数推导，因此在版本发布前必须把改动提交干净。
// 若工作区 dirty，APK 里会带 -dirty 字样，便于把 APK 反查到确切源码。

import org.gradle.api.provider.Property
import org.gradle.api.provider.ValueSource
import org.gradle.api.provider.ValueSourceParameters
import java.io.File

/** 把仓库根目录作为参数传入，避免 obtain() 里用当前工作目录（可能是 Gradle daemon 的目录） */
interface ProjectAwareParameters : ValueSourceParameters {
    val projectDirectory: Property<File>
}

abstract class GitAllValueSource : ValueSource<String, ProjectAwareParameters> {
    /** 一次性返回 "count|shortHash|describe|dirty" 四个字段，避免多次起进程 */
    override fun obtain(): String {
        val workDir = parameters.projectDirectory.orNull

        fun run(vararg args: String): String = try {
            val builder = ProcessBuilder(*args).redirectErrorStream(true)
            if (workDir != null) builder.directory(workDir)
            val proc = builder.start()
            val out = proc.inputStream.bufferedReader().readText().trim()
            if (proc.waitFor() == 0) out else ""
        } catch (_: Exception) {
            ""
        }

        val head = run("git", "rev-parse", "HEAD")
        if (head.isEmpty()) {
            // 没有 git（例如从 zip 解压源码构建）时退回可用的默认值
            return "1|nogit|none|"
        }
        val count = run("git", "rev-list", "--count", "HEAD").ifEmpty { "1" }
        val short = run("git", "rev-parse", "--short", "HEAD").ifEmpty { "nogit" }
        // 完整的 git describe：HEAD 恰好在 tag 上时输出 "v0.2.0"，
        // 超前若干提交时输出 "v0.2.0-2-g057239d"。
        // 不能用 --exact-match：打 tag 后继续提交会让版本号跌回常量。
        val describe = run("git", "describe", "--tags")
        val dirty = if (run("git", "status", "--porcelain").isNotEmpty()) "dirty" else ""
        return "$count|$short|${describe.ifEmpty { "none" }}|$dirty"
    }
}

val gitInfo = providers.of(GitAllValueSource::class.java) {
    parameters.projectDirectory.set(rootProject.layout.projectDirectory.asFile)
}.get()
val gitParts = gitInfo.split("|")
val gitCommitCount = gitParts.getOrNull(0)?.toIntOrNull() ?: 1
val gitShortHash = gitParts.getOrNull(1)?.ifEmpty { "nogit" } ?: "nogit"
val gitDescribe = gitParts.getOrNull(2)?.takeIf { it != "none" && it.isNotEmpty() }
val gitDirty = gitParts.getOrNull(3)?.isNotEmpty() == true

/**
 * 基础版本：取 describe 输出里 vX.Y.Z 那一段并去掉 v 前缀。
 *   "v0.2.0"             -> "0.2.0"   （HEAD 恰好在 tag 上）
 *   "v0.2.0-2-g057239d"  -> "0.2.0"   （超前 2 个提交，距离信息放到后缀）
 */
val baseVersionFromTag: String? =
    gitDescribe?.substringBefore("-")?.removePrefix("v")?.takeIf { it.isNotEmpty() }

/** 距最近 tag 的提交数；HEAD 恰好在 tag 上时为 0 */
val commitsSinceTag: Int =
    gitDescribe
        ?.split("-")
        ?.getOrNull(1)
        ?.toIntOrNull()
        ?: 0

/** 供 app 模块使用的版本信息 */
extra["splyraGitShortHash"] = gitShortHash
extra["splyraGitCommitCount"] = gitCommitCount
extra["splyraIsDirty"] = gitDirty
extra["splyraBaseVersionFromTag"] = baseVersionFromTag
extra["splyraCommitsSinceTag"] = commitsSinceTag
extra["splyraGitDescribe"] = gitDescribe

logger.lifecycle(
    "Splyra build version: code=$gitCommitCount base=${baseVersionFromTag ?: "<constant>"}" +
        " commitsSinceTag=$commitsSinceTag describe=${gitDescribe ?: "none"}" +
        (if (gitDirty) " (dirty)" else "")
)
