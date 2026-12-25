# 打包与发布

## 版本号怎么来的

构建时由 `gradle/versioning.gradle.kts` 从 git 自动推导，**不需要手动改版本号**：

| 字段 | 来源 | 当前示例 |
| :--- | :--- | :--- |
| `versionCode` | `git rev-list --count HEAD`（提交总数） | `38` |
| `versionName` | `<基础版本>+<hash>` 或 `<基础版本>-<距离>-g<hash>` | `0.2.0+68d82e7` |

基础版本取**最近一个** `vX.Y.Z` tag（去掉 `v`）；一个 tag 都没有时才回退到
`app/build.gradle.kts` 里的 `splyraBaseVersion` 常量（默认 `0.1.0`）。

versionName 的三种形态：

| 状态 | versionName |
| :--- | :--- |
| HEAD 恰好在 tag 上 | `0.2.0+68d82e7` |
| HEAD 超前 tag 3 个提交 | `0.2.0-3-g057239d` |
| 仓库里没有任何 tag | `0.1.0+057239d` |

`-<N>-g<hash>` 是 `git describe` 的标准写法，`N` 就是距上次发布的提交数。
工作区有未提交改动时再追加 `-dirty`，这样 APK 能明确对应到"某个 commit + 未提交修改"。

> 打完 tag 后继续提交不会让版本号跌回常量——基础版本仍沿用最近的 tag，
> 只是后面多了距离信息。发布新版时记得 `git tag vX.Y.Z`，否则永远停在旧版本号。

想确认当前会产出什么版本号：

```bash
./gradlew printVersion
# versionCode=38
# versionName=0.2.0+68d82e7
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

APK 与 skill **分开发布**——APK 迭代频繁，skill 不必跟着重发。

### APK

```bash
./gradlew release
```

只产出签名 APK 到 `app/release/Splyra-<版本>.apk`。
`collectReleaseApk` 会用 `apksigner` 校验并打印：

```
🔐 签名成功：.../app/release/Splyra-0.2.0+68d82e7.apk
📦 版本：0.2.0+68d82e7  (versionCode=38)
✅ 证书： CN=<Your Certificate>
🔑 SHA-256：09c02bfe...
```

看到这三行就说明签名正确，可以直接分发。

### skill（需要时才打）

```bash
./gradlew packageSkill
# 指定版本号（CI 打 skill-v* Tag 时自动传入）
./gradlew packageSkill -Psplyra.skillVersion=1.7.0
```

产出 `app/release/splyra-skill-<skill版本>.zip`。版本优先级：`-Psplyra.skillVersion` → 最新 `skill-v*` Git Tag → `SKILL.md` 源文件的 `version` 字段，**无需手动改版本号**。

打包时只改写 zip 内的 `SKILL.md` 副本，不回写源文件，因此不会弄脏 git 工作区：

| 字段 | 来源 |
| :--- | :--- |
| `version` | `-Psplyra.skillVersion` / 最新 `skill-v*` Tag / 源文件 `version` |
| `splyra-version` | 打包时的 APK versionName |
| `cli-version` | `-Psplyra.cliVersion` / 最新 `cli-v*` Tag / `./splyra` 回退值 |
| `last-updated` | 打包当天日期 |

解压后 zip 内的 `SKILL.md` 含完整元数据，可直接放进 `~/.claude/skills/`。

### 其它命令

```bash
./gradlew printVersion       # 只看版本号
./gradlew assembleRelease    # 只出未重命名的 APK（build/outputs/apk/release/）
./gradlew collectReleaseApk  # 出 APK 并重命名到 app/release/
./gradlew buildStub          # 构建供 splyra build 使用的 Stub 壳 APK
./gradlew packageLuaStubs    # 打包 lua-stubs LuaLS 类型定义压缩包
./gradlew assembleDebug      # 调试包
```

### ABI

APK 只包含 **arm64-v8a**（`defaultConfig.ndk.abiFilters`）。Zig 端仍编译四个架构到
`src/main/jniLibs/`，由 AGP 打包时过滤掉其余三个；需要其它 ABI 时只改
`abiFilters` 那一行，native 代码无需改动。只留 arm64 可把 APK 从约 10 MB 降到 3.7 MB。

Zig 原生库由 `preBuild` 自动联动 `buildZigNative` 编译进 `src/main/jniLibs/`，不需要单独跑。

## 发布 checklist

1. 提交所有改动（否则版本号会带 `-dirty`）
2. 通过多前缀 Git Tag 触发 GitHub Actions 独立发版（各产物互不干扰，且均会在配置 `TELEGRAM_BOT_TOKEN` 后自动推送通知、更新摘要与文件到频道 `@Splyra`）：
   - `git tag v0.3.0 && git push origin v0.3.0`：构建并发布 `Splyra-*.apk` + `Splyra-stub-*.apk`（`versioning.gradle.kts` 仅匹配 `v[0-9]*`，不会受前缀 Tag 干扰）
   - `git tag stubs-v1.0.0 && git push origin stubs-v1.0.0`：单独发布 `splyra-lua-stubs-*.zip`（打 `stubs-v*` Tag 时自动使用 Tag 中的版本号）
   - `git tag cli-v1.2.0 && git push origin cli-v1.2.0`：单独发布 `splyra`（Python 单文件）、`splyra.bat`（Windows 启动器）与 `splyra-windows-x64.exe`（PyInstaller 免 Python 单文件），CI 通过 `.github/scripts/stamp_cli_version.py` 自动从 Tag 注入 `__version__` 并校验 `--version`（**无需手动改 `splyra` 里的版本号**），附 `SHA256SUMS.txt`
   - `git tag skill-v1.0.2 && git push origin skill-v1.0.2`：单独发布 `splyra-skill-*.zip`，CI 自动传入 `-Psplyra.skillVersion` 注入 zip 内 `SKILL.md` 的 `version`（**无需手动改 `SKILL.md`**）

### 组件独立更新日志

单仓多组件发布时不再使用 GitHub 默认的跨前缀 `generate_release_notes`，改为由 `.github/scripts/gen_release_notes.py` 按**同前缀上一个 Tag** 和**组件路径白名单**过滤提交并按 Conventional Commit 分类生成（同时输出 Telegram 简短摘要）：

```bash
# 本地预览某组件即将生成的更新日志
python3 .github/scripts/gen_release_notes.py --component engine --tag v0.6.2 --ref HEAD
python3 .github/scripts/gen_release_notes.py --component cli    --tag cli-v1.6.0 --ref HEAD
python3 .github/scripts/gen_release_notes.py --component skill  --tag skill-v1.7.0 --ref HEAD
python3 .github/scripts/gen_release_notes.py --component stubs  --tag stubs-v1.2.0 --ref HEAD
```

若使用**附注标签**（`git tag -a v0.6.2 -m "这里写重点说明"`），脚本会把标签说明置顶放到 `### 📌 版本说明` 中，便于补充人工摘要。
3. 若本机手动发版：按需运行 `./gradlew release buildStub`、`./gradlew packageLuaStubs` 或 `./gradlew packageSkill`；检查输出里的 `🔐 / ✅ / 🔑` 三行确认签名

## skill 包

`doc/splyra-hook/` 单独作为 zip 发布，由 `./gradlew packageSkill` 产出
`app/release/splyra-skill-<skill版本>.zip`，解压后顶层是 `splyra-hook/` 目录。

该目录必须自包含——不得引用仓库里的 `examples/`、`lua-stubs/`、`app/src/`。
仓库单测 `test_skill_package_is_self_contained` 会守住这条。
