# 打包与发布

## 版本号怎么来的

构建时由 `gradle/versioning.gradle.kts` 从 git 自动推导，**不需要手动改版本号**：

| 字段 | 来源 | 当前示例 |
| :--- | :--- | :--- |
| `versionCode` | `git rev-list --count HEAD`（提交总数） | `37` |
| `versionName` | `<基础版本>[+-]<距离/g?>短 hash[-dirty]` | `0.2.0+ebfae21` |

基础版本取**最近一个** `vX.Y.Z` tag（去掉 `v`）；一个 tag 都没有时才回退到
`app/build.gradle.kts` 里的 `splyraBaseVersion` 常量（默认 `0.1.0`）。

versionName 的三种形态：

| 状态 | versionName |
| :--- | :--- |
| HEAD 恰好在 tag 上 | `0.2.0+ebfae21` |
| HEAD 超前 tag 3 个提交 | `0.2.0-3-g057239d` |
| 仓库里没有任何 tag | `0.1.0+057239d` |

`-<N>-g<hash>` 是 `git describe` 的标准写法，`N` 就是距上次发布的提交数。
工作区有未提交改动时再追加 `-dirty`，这样 APK 能明确对应到"某个 commit + 未提交修改"，
不会假装是干净版本。

> 打完 tag 后继续提交不会让版本号跌回常量——基础版本仍沿用最近的 tag，
> 只是后面多了距离信息。发布新版时记得 `git tag vX.Y.Z`，否则永远停在旧版本号。

想确认当前会产出什么版本号：

```bash
./gradlew printVersion
# versionCode=30
# versionName=0.1.0+ce89bf4
```

### 为什么 versionCode 用提交数

`versionCode` 是 Android 的内部整数，只能递增、不能带 hash，所以 hash 只能放 `versionName`。
用提交数的好处是**确定性**：同一个 commit 在任何机器、任何时间构建，得到的 `versionCode` 都相同，便于把线上 APK 反查到源码。

代价是有分支合并时，号可能不严格单调递增。如果你更想要"每次构建必 +1"，把 `versioning.gradle.kts` 里的 `count` 换成读一个本地递增的版本文件即可。

## 签名

签名口令**不入库**。仓库里只有一个不含任何真实路径与口令的模板：

```bash
cp keystore.properties.example keystore.properties
# 编辑 keystore.properties，填入 storeFile / storePassword / keyAlias / keyPassword
```

`.gitignore` 已排除 `keystore.properties`、`*.jks`、`*.keystore`。
仓库单测 `test_tracked_files_contain_no_personal_paths` 会拦截把个人路径提交进库的行为。

没有 `keystore.properties` 时，`assembleRelease` 会直接失败并给出补全步骤，不会悄悄产出装不上的未签名包；`assembleDebug` 不受影响。

需要临时换一份签名配置（例如换机器、或跑自动化测试）时，用参数覆盖路径，不要改动默认文件：

```bash
./gradlew collectReleaseApk -Psplyra.keystoreFile=/tmp/other-signing.properties
```

## 打发布包

一键产出两个发布物：

```bash
./gradlew release
```

等价于依次执行 `updateSkillMeta` → `packageSkill` → `assembleRelease` → `collectReleaseApk`。
产物都在 `app/release/`：

| 文件 | 说明 |
| :--- | :--- |
| `Splyra-<版本>.apK` | 签名 APK。**后缀是大写 K**，避免 QQ 传文件时按扩展名自动改名或拦截 |
| `splyra-skill-<版本>.zip` | skill 包，解压即得 `splyra-hook/` 目录，可直接放进 `~/.claude/skills/` |

`collectReleaseApk` 会用 `apksigner` 校验产物并打印：

```
🔐 签名成功：.../app/release/Splyra-0.1.0+962d18d.apK
📦 版本：0.1.0+962d18d  (versionCode=34)
✅ 证书： CN=KuLiPai
🔑 SHA-256：09c02bfe...
```

看到这一段就说明 APK 确实被签上了、且签名与发布 key 一致，可以直接分发。

### 只跑其中一部分

```bash
./gradlew printVersion       # 只看版本号
./gradlew assembleRelease    # 只出 APK（在 build/outputs/apk/release/，不重命名）
./gradlew collectReleaseApk  # 出 APK 并重命名到 app/release/
./gradlew updateSkillMeta    # 只同步 SKILL.md 元数据
./gradlew packageSkill       # 只打 skill zip（会先同步元数据）
./gradlew assembleDebug      # 调试包
```

### ABI

APK 只包含 **arm64-v8a**（`defaultConfig.ndk.abiFilters`）。Zig 端仍编译四个架构到
`src/main/jniLibs/`，由 AGP 在打包时过滤掉其余三个；需要其它 ABI 时只改
`abiFilters` 那一行，native 代码无需改动。只留 arm64 可把 APK 从约 10 MB 降到 3.7 MB。

### skill 元数据

`doc/splyra-hook/SKILL.md` 的 frontmatter 有三个版本字段，`updateSkillMeta` 会按各自来源自动更新：

| 字段 | 来源 |
| :--- | :--- |
| `version` | skill 自身版本，手动维护 |
| `splyra-version` | 当前 APK 的 `versionName` |
| `cli-version` | `./splyra` 里的 `__version__` |
| `last-updated` | 执行任务当天日期 |

该任务**不挂在 `assembleRelease` 上**，避免每次构建都修改源文件、让版本号带上 `-dirty`。
`packageSkill` 会先跑它，所以 zip 里的元数据始终是最新的。改完后记得把 `SKILL.md` 一起提交。

Zig 原生库由 `preBuild` 自动联动 `buildZigNative` 编译进 `src/main/jniLibs/`，不需要单独跑。

## 发布 checklist

1. 提交所有改动（否则版本号会带 `-dirty`）
2. 需要正式版本号时打 tag：`git tag v0.3.0 && git push --tags`（HEAD 上的 `vX.Y.Z` tag 会成为 versionName 的基础版本）
3. `./gradlew release` 一键产出 APK 与 skill zip
4. 检查输出里的 `🔐 / ✅ / 🔑` 三行，确认签名证书是发布 key
5. 把 `app/release/` 下两个产物发出去
6. 若 `updateSkillMeta` 改动了 `SKILL.md`，把该文件一起提交

## skill 包

`doc/splyra-hook/` 单独作为 zip 发布，由 `./gradlew packageSkill` 产出
`app/release/splyra-skill-<版本>.zip`，解压后顶层是 `splyra-hook/` 目录。

该目录必须自包含——不得引用仓库里的 `lua/`、`lua-stubs/`、`app/src/`。
仓库单测 `test_skill_package_is_self_contained` 会守住这条。
