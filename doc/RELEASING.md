# 打包与发布

## 版本号怎么来的

构建时由 `gradle/versioning.gradle.kts` 从 git 自动推导，**不需要手动改版本号**：

| 字段 | 来源 | 当前示例 |
| :--- | :--- | :--- |
| `versionCode` | `git rev-list --count HEAD`（提交总数） | `30` |
| `versionName` | `<基础版本>+<短 hash>[-dirty]` | `0.1.0+ce89bf4` |

基础版本按优先级取：

1. HEAD 正好打在 `vX.Y.Z` 形式的 tag 上 → 用 tag（去掉 `v`）
2. 否则用 `app/build.gradle.kts` 里的 `splyraBaseVersion` 常量（默认 `0.1.0`）

工作区有未提交改动时追加 `-dirty`，这样 APK 能明确对应到"某个 commit + 未提交修改"，不会假装是干净版本。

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

## 打发布包

```bash
# 确认版本号
./gradlew printVersion

# 正式包（需要 keystore.properties；产物在 app/build/outputs/apk/release/）
./gradlew assembleRelease

# 调试包
./gradlew assembleDebug
```

`assembleRelease` 成功后会自动用 `apksigner` 校验产物并打印：

```
🔐 签名成功：.../app/build/outputs/apk/release/app-release.apk
📦 版本：0.1.0+d0f3a18  (versionCode=31)
✅ 证书： CN=KuLiPai
🔑 SHA-256：09c02bfe...
```

看到这一段就说明 APK 确实被签上了、且签名与发布 key 一致，可以直接分发。

Zig 原生库（四个 ABI 的 `libsplyra.so`）由 `preBuild` 自动联动 `buildZigNative` 任务编译进 `src/main/jniLibs/`，不需要单独跑。

## 发布 checklist

1. 提交所有改动（否则版本号会带 `-dirty`）
2. 需要正式版本号时打 tag：`git tag v0.2.0 && git push --tags`
3. `./gradlew printVersion` 确认 versionCode / versionName
4. `./gradlew assembleRelease`
5. `apksigner verify --print-certs <apk>` 确认签名与发布 key 一致

## skill 包

`doc/splyra-hook/` 是独立发布的 skill，打包时只压这个目录：

```bash
cd doc && zip -r ../splyra-hook.zip splyra-hook
```

该目录必须自包含——不得引用仓库里的 `lua/`、`lua-stubs/`、`app/src/`。
仓库单测 `lua/test_splyra_cli.py::test_skill_package_is_self_contained` 会守住这条。
