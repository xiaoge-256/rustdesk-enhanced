param(
    [string]$AndroidHome = $env:ANDROID_HOME,
    [string]$AndroidNdkHome = $env:ANDROID_NDK_HOME,
    [string]$VcpkgRoot = $env:VCPKG_ROOT,
    [string]$LibClangPath = $env:LIBCLANG_PATH,
    [string]$SodiumLibDir = $env:SODIUM_LIB_DIR,
    [string]$ExtraCargoConfig = ''
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent

if (-not $AndroidHome) { $AndroidHome = "$env:LOCALAPPDATA\Android\Sdk" }
if (!(Test-Path -LiteralPath $AndroidHome -PathType Container)) {
    throw "ANDROID_HOME not found: $AndroidHome. Set `$env:ANDROID_HOME or pass -AndroidHome <path>."
}
$env:ANDROID_HOME = (Resolve-Path -LiteralPath $AndroidHome).Path

if (-not $AndroidNdkHome) {
    $ndkDir = Get-ChildItem (Join-Path $env:ANDROID_HOME 'ndk') -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1
    if (-not $ndkDir) { throw "No Android NDK found under $env:ANDROID_HOME\ndk. Install NDK r28c+." }
    $AndroidNdkHome = $ndkDir.FullName
}
$env:ANDROID_NDK_HOME = (Resolve-Path -LiteralPath $AndroidNdkHome).Path

if (-not $VcpkgRoot) {
    throw "VCPKG_ROOT is not set. Pass -VcpkgRoot <path> or set `$env:VCPKG_ROOT with arm64-android libraries installed."
}
$env:VCPKG_ROOT = (Resolve-Path -LiteralPath $VcpkgRoot).Path

if ($LibClangPath) {
    $env:LIBCLANG_PATH = $LibClangPath
} elseif (-not $env:LIBCLANG_PATH) {
    foreach ($candidate in @('C:\Program Files\LLVM\bin', 'C:\Program Files (x86)\LLVM\bin')) {
        if (Test-Path -LiteralPath (Join-Path $candidate 'libclang.dll')) {
            $env:LIBCLANG_PATH = $candidate
            break
        }
    }
}
if (-not $env:LIBCLANG_PATH) {
    throw "LIBCLANG_PATH is not set. Install LLVM/Clang 15+ and set `$env:LIBCLANG_PATH."
}

$env:CFLAGS_aarch64_linux_android = '--target=aarch64-linux-android21'
$env:CXXFLAGS_aarch64_linux_android = $env:CFLAGS_aarch64_linux_android
$ndkBin = Join-Path $env:ANDROID_NDK_HOME 'toolchains\llvm\prebuilt\windows-x86_64\bin'
$env:CC_aarch64_linux_android = 'clang.exe'
$env:CXX_aarch64_linux_android = 'clang++.exe'
$env:AR_aarch64_linux_android = 'llvm-ar.exe'
$env:RANLIB_aarch64_linux_android = 'llvm-ranlib.exe'
$env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = "$ndkBin\aarch64-linux-android21-clang.cmd"
$sysroot = "$($env:ANDROID_NDK_HOME -replace '\\','/')/toolchains/llvm/prebuilt/windows-x86_64/sysroot"
$env:BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android = "--sysroot=$sysroot -I$sysroot/usr/include -I$sysroot/usr/include/aarch64-linux-android"
$env:BINDGEN_EXTRA_CLANG_ARGS = $env:BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android
$env:Path = "$ndkBin;$HOME\.cargo\bin;$env:Path"

# Cross-compiling hwcodec for Android on a Windows host requires patching hwcodec's build.rs
# (#[cfg(windows)] -> target_os == "windows"). When not supplied via -ExtraCargoConfig, we
# automatically stage a clean local patched copy under target/android-hwcodec.
$cargoArgs = @('build', '--target', 'aarch64-linux-android', '--locked', '--release', '--lib', '--features', 'flutter,hwcodec')
$generatedConfig = Join-Path $repo 'target\android-cargo-auto.toml'

if ($ExtraCargoConfig) {
    $cargoArgs += @('--config', $ExtraCargoConfig)
} else {
    $patchedHwcodec = Join-Path $repo 'target\android-hwcodec'
    if (!(Test-Path -LiteralPath (Join-Path $patchedHwcodec 'Cargo.toml'))) {
        $hwcodecSrc = Get-ChildItem "$HOME\.cargo\git\checkouts\hwcodec-*" -Directory -ErrorAction SilentlyContinue |
            Get-ChildItem -Directory | Select-Object -First 1
        if (-not $hwcodecSrc) {
            Push-Location $repo
            try { & cargo.exe fetch --locked } finally { Pop-Location }
            $hwcodecSrc = Get-ChildItem "$HOME\.cargo\git\checkouts\hwcodec-*" -Directory -ErrorAction SilentlyContinue |
                Get-ChildItem -Directory | Select-Object -First 1
        }
        if ($hwcodecSrc) {
            New-Item -ItemType Directory -Path (Split-Path $patchedHwcodec -Parent) -Force | Out-Null
            Copy-Item -LiteralPath $hwcodecSrc.FullName -Destination $patchedHwcodec -Recurse -Force
            Push-Location $patchedHwcodec
            try {
                & git apply (Join-Path $PSScriptRoot 'hwcodec-android.patch')
                if ($LASTEXITCODE -ne 0) { throw "Failed to apply scripts/hwcodec-android.patch to $patchedHwcodec" }
            } finally { Pop-Location }
        }
    }

    $cfgLines = @()
    if (Test-Path -LiteralPath (Join-Path $patchedHwcodec 'Cargo.toml')) {
        $cfgLines += "paths = [`"$($patchedHwcodec -replace '\\','/')`"]"
    }
    if (-not $SodiumLibDir) {
        $vcpkgSodium = Join-Path $env:VCPKG_ROOT 'installed\arm64-android\lib'
        if (Test-Path -LiteralPath (Join-Path $vcpkgSodium 'libsodium.a')) {
            $SodiumLibDir = $vcpkgSodium
        }
    }
    if ($SodiumLibDir) {
        $cfgLines += ''
        $cfgLines += '[target.aarch64-linux-android.sodium]'
        $cfgLines += "rustc-link-search = [`"native=$($SodiumLibDir -replace '\\','/')`"]"
        $cfgLines += 'rustc-link-lib = ["static=sodium"]'
    }
    if ($cfgLines.Count -gt 0) {
        New-Item -ItemType Directory -Path (Split-Path $generatedConfig -Parent) -Force | Out-Null
        Set-Content -LiteralPath $generatedConfig -Value ($cfgLines -join "`n") -Encoding UTF8
        $cargoArgs += @('--config', $generatedConfig)
    }
}

Push-Location $repo
try {
    if (!(Test-Path -LiteralPath 'libs\hbb_common\Cargo.toml')) {
        throw "Missing libs/hbb_common. Run: git submodule update --init --recursive"
    }
    Write-Host "Building Android arm64-v8a Rust core (liblibrustdesk.so) ..."
    & cargo.exe @cargoArgs
    if ($LASTEXITCODE -ne 0) { throw "Android Rust core build failed ($LASTEXITCODE)" }
    Get-FileHash -LiteralPath 'target\aarch64-linux-android\release\liblibrustdesk.so' -Algorithm SHA256
} finally { Pop-Location }
