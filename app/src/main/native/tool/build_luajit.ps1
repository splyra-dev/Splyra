<#
.SYNOPSIS
    Cross-compile LuaJIT static libraries for Android (4 ABIs) on Windows.

.DESCRIPTION
    PowerShell equivalent of tool/build_luajit.sh.
    The shell script assumes a Linux host (NDK linux-x86_64 prebuilt) plus
    bash/make/rm/sed. Windows NDK ships only windows-x86_64 toolchains and no
    make/rm/sed, so this script builds the host tools (minilua/buildvm) with a
    local compiler and compiles the target objects with the NDK clang.

.PARAMETER Abi
    arm64-v8a | armeabi-v7a | x86_64 | x86 | all

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tool\build_luajit.ps1 all
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet("arm64-v8a", "armeabi-v7a", "x86_64", "x86", "all")]
    [string]$Abi = "arm64-v8a",

    [string]$Ndk = "",
    [string]$HostCc = "",
    # 32-bit targets (armv7/x86) need a 32-bit buildvm (same pointer size as the target).
    # gcc -m32 usually lacks 32-bit mingw libs, so default to zig cc.
    [string]$HostCc32 = "zig cc -target x86-windows-gnu",
    [int]$ApiLevel = 26
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$LuaJitDir = Join-Path $Root "deps\LuaJIT"
$SrcDir = Join-Path $LuaJitDir "src"
$HostDir = Join-Path $SrcDir "host"
$LibsDir = Join-Path $LuaJitDir "libs"
$DynasmDir = Join-Path $LuaJitDir "dynasm"

if (-not (Test-Path $SrcDir)) { throw "LuaJIT source not found: $SrcDir" }

# ---------- locate NDK & host toolchain ----------
if (-not $Ndk) { $Ndk = $env:ANDROID_NDK_HOME }
if (-not $Ndk) { $Ndk = $env:ANDROID_NDK_ROOT }
if (-not $Ndk) {
    $sdk = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT) | Where-Object { $_ } | Select-Object -First 1
    if ($sdk -and (Test-Path (Join-Path $sdk "ndk"))) {
        $Ndk = Get-ChildItem (Join-Path $sdk "ndk") -Directory |
            Sort-Object { [version](($_.Name -split "-")[0]) } |
            Select-Object -Last 1 -ExpandProperty FullName
    }
}
if (-not $Ndk -or -not (Test-Path $Ndk)) {
    throw "Android NDK not found. Set ANDROID_NDK_HOME or pass -Ndk <path>."
}

$PrebuiltRoot = Join-Path $Ndk "toolchains\llvm\prebuilt"
$Prebuilt = Get-ChildItem $PrebuiltRoot -Directory |
    Where-Object { Test-Path (Join-Path $_.FullName "bin\clang.exe") } |
    Select-Object -First 1 -ExpandProperty FullName
if (-not $Prebuilt) { throw "No usable NDK prebuilt toolchain under $PrebuiltRoot" }
$BinDir = Join-Path $Prebuilt "bin"
$LlvmAr = Join-Path $BinDir "llvm-ar.exe"

if (-not $HostCc) {
    if (Get-Command gcc -ErrorAction SilentlyContinue) {
        $HostCc = "gcc"
    } elseif (Get-Command zig -ErrorAction SilentlyContinue) {
        $HostCc = "zig cc"
    } else {
        throw "No host C compiler found (need gcc on PATH or zig)."
    }
}
$HostCcParts = $HostCc -split " "
$HostCcExe = $HostCcParts[0]
$HostCcOpts = @()
if ($HostCcParts.Length -gt 1) { $HostCcOpts = $HostCcParts[1..($HostCcParts.Length - 1)] }

Write-Host "=================================================" -ForegroundColor Cyan
Write-Host "  LuaJIT cross build (Windows host)" -ForegroundColor Cyan
Write-Host "  NDK      : $Ndk"
Write-Host "  Toolchain: $Prebuilt"
Write-Host "  Host CC  : $HostCc"
Write-Host "=================================================" -ForegroundColor Cyan

$AbiSpecs = [ordered]@{
    "arm64-v8a"   = @{ Prefix = "aarch64-linux-android$ApiLevel";    Dasm = "arm64"; LjArch = "arm64"; Extra = @("-ffixed-x18"); Host32 = $false }
    "armeabi-v7a" = @{ Prefix = "armv7a-linux-androideabi$ApiLevel"; Dasm = "arm";   LjArch = "arm";   Extra = @();              Host32 = $true }
    "x86_64"      = @{ Prefix = "x86_64-linux-android$ApiLevel";      Dasm = "x64";   LjArch = "x64";   Extra = @();              Host32 = $false }
    "x86"         = @{ Prefix = "i686-linux-android$ApiLevel";        Dasm = "x86";   LjArch = "x86";   Extra = @();              Host32 = $true }
}

# target sources: src/Makefile's LJVM_O + LJCORE_O + LJLIB_O
$TargetSources = @(
    "lj_assert", "lj_gc", "lj_err", "lj_char", "lj_bc", "lj_obj", "lj_buf", "lj_str", "lj_tab",
    "lj_func", "lj_udata", "lj_meta", "lj_debug", "lj_prng", "lj_state", "lj_dispatch", "lj_vmevent",
    "lj_vmmath", "lj_strscan", "lj_strfmt", "lj_strfmt_num", "lj_serialize", "lj_api", "lj_profile",
    "lj_lex", "lj_parse", "lj_bcread", "lj_bcwrite", "lj_load", "lj_ir", "lj_opt_mem", "lj_opt_fold",
    "lj_opt_narrow", "lj_opt_dce", "lj_opt_loop", "lj_opt_split", "lj_opt_sink", "lj_mcode", "lj_snap",
    "lj_record", "lj_crecord", "lj_ffrecord", "lj_asm", "lj_trace", "lj_gdbjit", "lj_ctype", "lj_cdata",
    "lj_cconv", "lj_ccall", "lj_ccallback", "lj_carith", "lj_clib", "lj_cparse", "lj_lib", "lj_alloc",
    "lib_aux", "lib_base", "lib_math", "lib_bit", "lib_string", "lib_table", "lib_io", "lib_os",
    "lib_package", "lib_debug", "lib_jit", "lib_ffi", "lib_buffer", "lib_init"
)

function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments, [string]$What)
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$What failed with exit code $LASTEXITCODE" }
}

function Clear-Intermediates {
    foreach ($pattern in @("*.o", "*.obj", "lj_vm.S", "luajit.h", "luajit_relver.txt",
                           "lj_bcdef.h", "lj_ffdef.h", "lj_libdef.h", "lj_recdef.h", "lj_folddef.h")) {
        Get-ChildItem -Path $SrcDir -Filter $pattern -File -ErrorAction SilentlyContinue | Remove-Item -Force
    }
    foreach ($name in @("minilua.exe", "minilua", "buildvm.exe", "buildvm", "buildvm_arch.h")) {
        Remove-Item (Join-Path $HostDir $name) -Force -ErrorAction SilentlyContinue
    }
}

function Get-TargetMacros {
    param([string]$Clang)
    $out = & $Clang -E -dM lj_arch.h 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        throw ("failed to probe target macros with " + $Clang + [Environment]::NewLine + $out)
    }
    $defs = @{}
    foreach ($line in ($out -split '\r?\n')) {
        if ($line -match '^\s*#define\s+(\S+)(?:\s+(.*))?$') {
            if ($Matches.Count -gt 2 -and $Matches[2]) { $defs[$Matches[1]] = $Matches[2].Trim() }
            else { $defs[$Matches[1]] = "1" }
        }
    }
    return $defs
}

function Build-Abi {
    param([string]$Name, [hashtable]$Spec)

    Write-Host ""
    Write-Host ">>> Building LuaJIT for [$Name] (API $ApiLevel)" -ForegroundColor Yellow

    $clang = Join-Path $BinDir ($Spec.Prefix + "-clang.cmd")
    if (-not (Test-Path $clang)) { throw "target compiler not found: $clang" }

    Clear-Intermediates
    Push-Location $SrcDir
    try {
        # 1) probe target arch macros from lj_arch.h (same approach as src/Makefile)
        $defs = Get-TargetMacros $clang
        $ljArch = $Spec.LjArch
        if (-not $defs.ContainsKey("LJ_TARGET_ARM64") -and -not $defs.ContainsKey("LJ_TARGET_ARM") -and
            -not $defs.ContainsKey("LJ_TARGET_X64") -and -not $defs.ContainsKey("LJ_TARGET_X86")) {
            throw "cannot identify target architecture from lj_arch.h"
        }

        $dasmFlags = @()
        $targetArch = @()

        if ($defs["LJ_LE"] -eq "1") { $dasmFlags += @("-D", "ENDIAN_LE") } else { $dasmFlags += @("-D", "ENDIAN_BE") }
        if ($defs["LJ_ARCH_BITS"] -eq "64") { $dasmFlags += @("-D", "P64") }
        if ($defs["LJ_HASJIT"] -eq "1") { $dasmFlags += @("-D", "JIT") }
        if ($defs["LJ_HASFFI"] -eq "1") { $dasmFlags += @("-D", "FFI") }
        if ($defs["LJ_DUALNUM"] -eq "1") { $dasmFlags += @("-D", "DUALNUM") }

        if ($defs["LJ_ARCH_HASFPU"] -eq "1") { $dasmFlags += @("-D", "FPU"); $targetArch += "-DLJ_ARCH_HASFPU=1" }
        else { $targetArch += "-DLJ_ARCH_HASFPU=0" }

        if ($defs["LJ_ABI_SOFTFP"] -eq "1") { $targetArch += "-DLJ_ABI_SOFTFP=1" }
        else { $dasmFlags += @("-D", "HFABI"); $targetArch += "-DLJ_ABI_SOFTFP=0" }

        if ($defs["LJ_NO_UNWIND"] -eq "1") { $dasmFlags += @("-D", "NO_UNWIND"); $targetArch += "-DLUAJIT_NO_UNWIND" }
        if ($defs["LJ_ABI_PAUTH"] -eq "1") { $dasmFlags += @("-D", "PAUTH"); $targetArch += "-DLJ_ABI_PAUTH=1" }
        if ($defs["LJ_ABI_BRANCH_TRACK"] -eq "1") { $dasmFlags += @("-D", "BRANCH_TRACK"); $targetArch += "-DLJ_ABI_BRANCH_TRACK=1" }
        if ($defs["LJ_ABI_SHADOW_STACK"] -eq "1") { $dasmFlags += @("-D", "SHADOW_STACK"); $targetArch += "-DLJ_ABI_SHADOW_STACK=1" }
        if ($defs["LJ_ARCH_VERSION"]) { $dasmFlags += @("-D", ("VER=" + $defs["LJ_ARCH_VERSION"])) }

        $dasmArch = $Spec.Dasm
        if ($ljArch -eq "x64" -and $defs["LJ_FR2"] -ne "1") { $dasmArch = "x86" }

        $targetArch += ("-DLUAJIT_TARGET=LUAJIT_ARCH_" + $ljArch)

        $commonTarget = @(
            "-O2", "-fomit-frame-pointer", "-Wall",
            "-D_FILE_OFFSET_BITS=64", "-D_LARGEFILE_SOURCE", "-U_FORTIFY_SOURCE",
            "-DLUAJIT_UNWIND_EXTERNAL"
        ) + $targetArch + $Spec.Extra
        if ($ljArch -eq "x86") { $commonTarget += @("-march=i686", "-msse", "-msse2", "-mfpmath=sse") }

        # 2) host minilua (arch independent)
        $minilua = Join-Path $HostDir "minilua.exe"
        $miniluaArgs = @($HostCcOpts) + @("-O2", "-fomit-frame-pointer", "-Wall", ("-I" + $SrcDir), "-o", $minilua,
                                         (Join-Path $HostDir "minilua.c"))
        if ($HostCcExe -eq "gcc") { $miniluaArgs += "-lm" }
        Invoke-Native $HostCcExe $miniluaArgs "build minilua"

        # 2.5) generate luajit.h (host/genversion.lua -> luajit.h, needs a relver stamp)
        $relverFile = Join-Path $SrcDir "luajit_relver.txt"
        if (-not (Test-Path $relverFile)) {
            $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            Set-Content -Path $relverFile -Value $stamp -Encoding ascii -NoNewline
        }
        Invoke-Native $minilua @((Join-Path $HostDir "genversion.lua")) "generate luajit.h"

        # 3) DynASM: minilua generates buildvm_arch.h (buildvm.c includes it).
        #    Keep the .dasc path relative: dynasm writes it into a #line directive,
        #    and a Windows absolute path (C:\Users\...) would be mangled by C escapes.
        $dasc = "vm_" + $dasmArch + ".dasc"
        $dynasmLua = Join-Path $DynasmDir "dynasm.lua"
        $archHeader = "host/buildvm_arch.h"
        $gen = @($dynasmLua) + $dasmFlags + @("-o", $archHeader, $dasc)
        Invoke-Native $minilua $gen "generate buildvm_arch.h"

        # 4) host buildvm (must be compiled with the target arch macros).
        #    For 32-bit targets buildvm itself must be 32-bit: it checks
        #    "pointer size mismatch in cross-build" against the target ABI.
        $bvExe = $HostCcExe
        $bvOpts = $HostCcOpts
        if ($Spec.Host32) {
            if (-not $HostCc32) { throw "32-bit target requires -HostCc32 (e.g. 'zig cc -target x86-windows-gnu')" }
            $bvParts = $HostCc32 -split " "
            $bvExe = $bvParts[0]
            $bvOpts = @()
            if ($bvParts.Length -gt 1) { $bvOpts = $bvParts[1..($bvParts.Length - 1)] }
        }
        $buildvm = Join-Path $HostDir "buildvm.exe"
        $buildvmArgs = @($bvOpts) + @("-O2", "-fomit-frame-pointer", "-Wall", ("-I" + $SrcDir),
                                      "-DLUAJIT_OS=LUAJIT_OS_LINUX") + $targetArch + @(
                                      "-o", $buildvm,
                                      (Join-Path $HostDir "buildvm.c"),
                                      (Join-Path $HostDir "buildvm_asm.c"),
                                      (Join-Path $HostDir "buildvm_peobj.c"),
                                      (Join-Path $HostDir "buildvm_lib.c"),
                                      (Join-Path $HostDir "buildvm_fold.c"))
        Invoke-Native $bvExe $buildvmArgs "build buildvm"

        # 5) buildvm generates lj_vm.S, def headers and vmdef.lua
        $libSources = @()
        foreach ($base in $TargetSources) { if ($base -like "lib_*") { $libSources += ($base + ".c") } }
        Invoke-Native $buildvm @("-m", "elfasm", "-o", (Join-Path $SrcDir "lj_vm.S")) "generate lj_vm.S"
        Invoke-Native $buildvm (@("-m", "bcdef", "-o", (Join-Path $SrcDir "lj_bcdef.h")) + $libSources) "generate lj_bcdef.h"
        Invoke-Native $buildvm (@("-m", "ffdef", "-o", (Join-Path $SrcDir "lj_ffdef.h")) + $libSources) "generate lj_ffdef.h"
        Invoke-Native $buildvm (@("-m", "libdef", "-o", (Join-Path $SrcDir "lj_libdef.h")) + $libSources) "generate lj_libdef.h"
        Invoke-Native $buildvm (@("-m", "recdef", "-o", (Join-Path $SrcDir "lj_recdef.h")) + $libSources) "generate lj_recdef.h"
        Invoke-Native $buildvm @("-m", "folddef", "-o", (Join-Path $SrcDir "lj_folddef.h"), "lj_opt_fold.c") "generate lj_folddef.h"
        $vmdefDir = Join-Path $SrcDir "jit"
        if (-not (Test-Path $vmdefDir)) { New-Item -ItemType Directory -Path $vmdefDir | Out-Null }
        Invoke-Native $buildvm (@("-m", "vmdef", "-o", (Join-Path $vmdefDir "vmdef.lua")) + $libSources) "generate vmdef.lua"

        # 6) compile target objects (-fPIC: the archive is linked into libsplyra.so)
        $objects = @()
        foreach ($base in $TargetSources) {
            $obj = $base + ".o"
            $objects += $obj
            Invoke-Native $clang (@("-fPIC") + $commonTarget + @("-c", "-o", $obj, ($base + ".c"))) ("compile " + $base + ".c")
        }
        Invoke-Native $clang ($commonTarget + @("-c", "-o", "lj_vm.o", "lj_vm.S")) "assemble lj_vm.S"
        $objects += "lj_vm.o"

        # 7) archive
        $outDir = Join-Path $LibsDir $Name
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
        $outLib = Join-Path $outDir "libluajit.a"
        Remove-Item $outLib -Force -ErrorAction SilentlyContinue
        Invoke-Native $LlvmAr (@("rcus", $outLib) + $objects) "archive libluajit.a"

        $sizeKb = [math]::Round((Get-Item $outLib).Length / 1024, 1)
        Write-Host ("OK [" + $Name + "] -> " + $outLib + " (" + $sizeKb + " KB)") -ForegroundColor Green
    } finally {
        Pop-Location
    }
}

$targetsToBuild = if ($Abi -eq "all") { @($AbiSpecs.Keys) } else { @($Abi) }
foreach ($name in $targetsToBuild) { Build-Abi $name $AbiSpecs[$name] }

Write-Host ""
Write-Host "All LuaJIT builds finished. Output: $LibsDir" -ForegroundColor Cyan
