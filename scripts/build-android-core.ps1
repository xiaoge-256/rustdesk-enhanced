$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$tools = Join-Path $root 'toolchains'
$env:ANDROID_HOME = 'C:\Android\Sdk'
$env:ANDROID_NDK_HOME = "$env:ANDROID_HOME\ndk\28.2.13676358"
$env:VCPKG_ROOT = "$tools\vcpkg-9e593bb18ea69cc5095e012465dcd675a822ed0d"
$env:LIBCLANG_PATH = "$tools\clang15\clang\native"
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
$env:Path = "$ndkBin;$HOME\.cargo\bin;$env:VCPKG_ROOT\downloads\tools\msys2\e2658da9dc9ffbb3\usr\bin;$env:Path"
Push-Location "$root\rustdesk-work\rustdesk"
try {
    & cargo.exe build --target aarch64-linux-android --config "$tools\android-cargo.toml" --locked --release --lib --features flutter,hwcodec
    if ($LASTEXITCODE) {throw 'Android core failed'}
} finally {Pop-Location}
