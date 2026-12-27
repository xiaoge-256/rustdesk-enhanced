param(
    [switch]$InstallDependencies,
    [string]$VcpkgRoot = $env:VCPKG_ROOT,
    [string]$FlutterRoot = $env:FLUTTER_ROOT,
    [string]$LibClangPath = $env:LIBCLANG_PATH,
    [string]$CmakeGenerator = '',
    [string]$OutputDir = ''
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent

function Assert-BuildStage([string]$Stage) {
    if ($LASTEXITCODE -ne 0) { throw "$Stage failed with exit code $LASTEXITCODE" }
}
function Confirm-File([string]$File) {
    if (!(Test-Path -LiteralPath $File -PathType Leaf) -or (Get-Item -LiteralPath $File).Length -eq 0) {
        throw "Missing or empty build artifact: $File"
    }
}

# 1. Resolve toolchains strictly from parameters / standard environment / PATH
if (-not $VcpkgRoot) {
    throw "VCPKG_ROOT is not set. Pass -VcpkgRoot <path> or set `$env:VCPKG_ROOT (baseline commit: 9e593bb18ea69cc5095e012465dcd675a822ed0d)."
}
$env:VCPKG_ROOT = (Resolve-Path -LiteralPath $VcpkgRoot).Path
$env:VCPKG_DEFAULT_HOST_TRIPLET = 'x64-windows-static'
$env:VCPKG_DISABLE_METRICS = '1'

if (-not $FlutterRoot) {
    $flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
    if ($flutterCmd) {
        $FlutterRoot = Split-Path (Split-Path $flutterCmd.Source -Parent) -Parent
    } else {
        throw "Flutter SDK not found. Add Flutter 3.24.5 to PATH or pass -FlutterRoot <path>."
    }
}
$env:Path = "$FlutterRoot\bin;$HOME\.cargo\bin;$env:Path"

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
    throw "LIBCLANG_PATH is not set and LLVM was not auto-detected. Install LLVM/Clang 15+ and set `$env:LIBCLANG_PATH."
}

$cmakeCmd = Get-Command cmake -ErrorAction SilentlyContinue
if ($cmakeCmd) {
    $cmake = $cmakeCmd.Source
} else {
    $cmake = Get-ChildItem 'C:\Program Files','C:\Program Files (x86)' -Filter cmake.exe -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match 'Microsoft Visual Studio' } |
        Select-Object -First 1 -ExpandProperty FullName
}
if (-not $cmake) { throw "CMake not found. Install Visual Studio Build Tools (Desktop development with C++) or CMake." }

if (-not $CmakeGenerator) {
    $vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path -LiteralPath $vswhere) {
        $vsMajor = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationVersion) -split '\.' | Select-Object -First 1
        switch ($vsMajor) {
            '18' { $CmakeGenerator = 'Visual Studio 18 2026' }
            '17' { $CmakeGenerator = 'Visual Studio 17 2022' }
            '16' { $CmakeGenerator = 'Visual Studio 16 2019' }
        }
    }
    if (-not $CmakeGenerator) { $CmakeGenerator = 'Visual Studio 17 2022' }
}

if (-not $OutputDir) { $OutputDir = Join-Path $repo 'dist' }
New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

$build = Join-Path $repo 'flutter\build\windows\x64'
$bundle = Join-Path $build 'runner\Release'

Push-Location $repo
try {
    Confirm-File 'libs\hbb_common\Cargo.toml'
    Confirm-File 'src\bridge_generated.rs'
    Confirm-File 'flutter\lib\generated_bridge.dart'

    if ($InstallDependencies) {
        Write-Host "Installing vcpkg dependencies (x64-windows-static) from repository vcpkg.json ..."
        & "$env:VCPKG_ROOT\vcpkg.exe" install "--x-manifest-root=$repo" --triplet x64-windows-static "--x-install-root=$env:VCPKG_ROOT\installed"
        Assert-BuildStage 'vcpkg install'
    }

    foreach ($lib in 'avcodec', 'vpx', 'opus', 'aom') {
        if (!(Get-ChildItem "$env:VCPKG_ROOT\installed\x64-windows-static\lib\*$lib*.lib" -ErrorAction SilentlyContinue)) {
            throw "Missing vcpkg library *$lib*.lib under $env:VCPKG_ROOT\installed\x64-windows-static\lib. Re-run with -InstallDependencies."
        }
    }

    Write-Host "Building virtual display driver helper ..."
    & cargo.exe build --manifest-path libs/virtual_display/dylib/Cargo.toml --locked --release
    Assert-BuildStage 'Virtual display library'

    Write-Host "Building RustDesk Windows core (librustdesk.dll) ..."
    & cargo.exe build --locked --release --lib --features flutter,hwcodec,vram
    Assert-BuildStage 'RustDesk core'
    Confirm-File 'target\release\librustdesk.dll'
    Confirm-File 'target\release\deps\dylib_virtual_display.dll'

    Write-Host "Preparing Flutter dependencies and Windows ephemeral config ..."
    Push-Location 'flutter'
    try {
        & flutter pub get
        Assert-BuildStage 'flutter pub get'
        if (!(Test-Path -LiteralPath 'windows\flutter\ephemeral\generated_config.cmake' -PathType Leaf)) {
            Write-Host "Bootstrapping Flutter Windows ephemeral config (generated_config.cmake) ..."
            & flutter build windows --release 2>&1 | Out-Host
            $global:LASTEXITCODE = 0
        }
    } finally { Pop-Location }
    Confirm-File 'flutter\windows\flutter\ephemeral\generated_config.cmake'

    $cacheFile = Join-Path $build 'CMakeCache.txt'
    if (Test-Path -LiteralPath $cacheFile -PathType Leaf) {
        $cacheContent = Get-Content -LiteralPath $cacheFile -Raw
        if ($cacheContent -notmatch [regex]::Escape("CMAKE_GENERATOR:INTERNAL=$CmakeGenerator")) {
            Remove-Item -LiteralPath $build -Recurse -Force
        }
    }

    Write-Host "Configuring and building Windows Flutter runner ($CmakeGenerator) ..."
    & $cmake -S flutter/windows -B $build -G $CmakeGenerator -A x64 '-DFLUTTER_TARGET_PLATFORM=windows-x64' '-DCMAKE_POLICY_VERSION_MINIMUM=3.5'
    Assert-BuildStage 'CMake generation'
    & $cmake --build $build --config Release --target INSTALL --parallel 4
    Assert-BuildStage 'Windows runner'

    Copy-Item -LiteralPath 'target\release\deps\dylib_virtual_display.dll' -Destination $bundle -Force
    foreach ($file in 'rustdesk.exe','flutter_windows.dll','librustdesk.dll','dylib_virtual_display.dll','data\icudtl.dat','data\app.so','data\flutter_assets\AssetManifest.bin') {
        Confirm-File (Join-Path $bundle $file)
    }
    if ((Get-FileHash "$bundle\librustdesk.dll").Hash -ne (Get-FileHash 'target\release\librustdesk.dll').Hash) {
        throw 'Bundled librustdesk.dll does not match freshly built core'
    }

    $pyLibs = Join-Path $repo 'target\portable-python'
    $env:PYTHONPATH = $pyLibs
    & python.exe -m pip install --only-binary=:all: --require-hashes --target $pyLibs -r .github/requirements/portable-pack.txt
    Assert-BuildStage 'Portable packer Python dependencies (Brotli)'

    $resource = Get-ChildItem -LiteralPath "$build\runner" -Recurse -Filter Runner.res | Where-Object FullName -Match '\\Release\\' | Select-Object -First 1
    if ($resource) { Copy-Item -LiteralPath $resource.FullName -Destination 'libs\portable\Runner.res' -Force }

    Push-Location 'libs\portable'
    try {
        & python.exe ./generate.py -f $bundle -o . -e "$bundle\rustdesk.exe"
        Assert-BuildStage 'Portable single-file packer'
    } finally { Pop-Location }

    $packer = 'target\release\rustdesk-portable-packer.exe'
    Confirm-File $packer
    if ((Get-Item $packer).Length -lt (Get-Item 'libs\portable\data.bin').Length) {
        throw 'Packed executable is smaller than data.bin'
    }

    $ver = ([regex]::Match((Get-Content -LiteralPath 'Cargo.toml' -Raw), '(?m)^version\s*=\s*"([^"]+)"')).Groups[1].Value
    if (!$ver) { throw 'Cannot parse version from Cargo.toml' }
    $installer = Join-Path $OutputDir "rustdesk-$ver-x64-install.exe"
    Copy-Item -LiteralPath $packer -Destination $installer -Force
    Write-Host "Built Windows installer: $installer"
    Get-FileHash -LiteralPath $installer -Algorithm SHA256
} finally { Pop-Location }
