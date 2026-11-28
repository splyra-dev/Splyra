## Summary

- 简要描述本 PR 的改动目的与核心实现。

## Verification

- [ ] `python3 tests/test_splyra_cli.py` 全部通过
- [ ] 如改动了 `doc/api.md`，已同步 `doc/splyra-hook/references/api.md` 并确认 `diff -u` 无差异
- [ ] 如改动了引擎 / Stub / Kotlin 桥接，已通过 `./gradlew :app:assembleDebug :stub:clean buildStub` 校验
- [ ] 提交前已确认未包含个人本地路径、`keystore.properties` 或 `.jks`/`.keystore` 文件
