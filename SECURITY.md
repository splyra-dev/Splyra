# Security Policy

## Supported Scope

Security reports apply to the core Splyra Android runtime (`app/`, `stub/`), native Zig/LuaJIT engine (`app/src/main/native/`), and the `splyra` CLI packaging toolchain.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for unpatched security vulnerabilities (such as IPC spoofing, arbitrary bundle execution bypasses in standalone modules, or signing/credential leaks).

Report vulnerabilities privately via GitHub Security Advisories:

- **Advisories**: https://github.com/splyra-dev/Splyra/security/advisories/new

Please include:
1. Affected Splyra version (`./gradlew printVersion` or `./splyra --version`)
2. Android version, ABI, and LSPosed / LibXposed API version
3. Clear reproduction steps or a minimal proof-of-concept

## Responsible Use

Splyra is developed strictly for **authorized security research, debugging, education, and legitimate Android customization**. Never use Splyra against applications or systems without explicit permission.
