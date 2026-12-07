# Splyra TODO List

## 1. 共享模块市场（Splyra Modules Repo）
- [ ] 建立模块索引仓库（支持「`modules/<id>/` 源码直投托管」与「`external/<id>.json` 外链作者 GitHub Release 自动同步」双模式）
- [ ] 编写 `build_repo.py` 与 GitHub Actions 工作流（PR 校验 `splyra.json`/Lua 语法与明文源码限制、自动打包 `.sly`、计算 SHA-256、静态扫描 `require(...)` 生成 `capabilities`、分层输出 `index.json` + `details/<id>.json` 到 `gh-pages`）
- [ ] 接入 Cloudflare Pages / 自定义镜像分发与 App 内多仓库源管理
- [ ] 解锁客户端 `SplyraTab.REPO` 页面（搜索、标签筛选、「仅看本机已安装应用适配」过滤、Markdown 详情页渲染、SHA-256 校验一键导入、本地项目版本更新提示）

## 2. CLI 多语言支持（i18n）
- [ ] 为 `splyra` Python CLI 抽离提示文案与帮助文本
- [ ] 支持按系统 `LANG` / `LC_ALL` 自动检测中/英文，并提供显式语言切换选项（如 `--lang` / 环境变量）

## 3. 多架构支持（非 `arm64-v8a`）
- [ ] 补全 `armeabi-v7a`（及可选模拟器 `x86_64` / `x86`）原生 Zig 编译与 ABI 适配验证
- [ ] 适配不同架构下的内联 Hook 跳板、ARM32/Thumb 指令处理、离线反汇编与栈回溯支持
- [ ] 完善独立模块 Stub APK 与 CLI 多 ABI 检测/打包分发逻辑

## 4. （探索）KernelPatch / KPM 内核能力集成
- [ ] 设计通用常驻桥接模块 `splyra_bridge.kpm`（内置 `fp_hook_syscalln` / `hook_wrapN` 规则引擎、`do_exit` 退出自动回收）
- [ ] 建立安全控制面与数据面通道：Splyra 主 App 授权作用域 UID 与一次性 Session Token，目标进程内 `libsplyra.so` 通过私有 `prctl` 魔数零 SELinux 阻碍调用内核规则（绝不在目标进程内留存 APatch SuperKey）
- [ ] 提供 Lua `require("Kernel")` 声明式 API（路径隐藏/重定向、`/proc/self/maps` & `status` 过滤、抗内联 `svc #0` 的 Syscall 追踪、隐身硬件断点等，无 KPM 时 `Kernel.isAvailable()` 返回 `false` 平滑降级）
