param([switch]$ResumeDependencies)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$repo = Join-Path $root 'rustdesk-work\rustdesk'
$tools = Join-Path $root 'toolchains'
$flutter = Join-Path $tools 'flutter-3.24.5\flutter'
$env:VCPKG_ROOT = Join-Path $tools 'vcpkg-9e593bb18ea69cc5095e012465dcd675a822ed0d'
$env:VCPKG_DEFAULT_HOST_TRIPLET = 'x64-windows-static'
$env:VCPKG_DISABLE_METRICS = '1'
$env:LIBCLANG_PATH = Join-Path $tools 'clang15\clang\native'
$env:Path = "$flutter\bin;$HOME\.cargo\bin;C:\Program Files\Git\cmd;$env:Path"
$env:PYTHONPATH = Join-Path $tools 'portable-python'
$cmake = 'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
$build = Join-Path $repo 'flutter\build\vs2026\x64'
$bundle = Join-Path $build 'runner\Release'
function Assert-BuildStage([string]$Stage) {
    if ($LASTEXITCODE -ne 0) { throw "$Stage failed ($LASTEXITCODE)" }
}
function Confirm-File([string]$File) {
    if (!(Test-Path -LiteralPath $File -PathType Leaf) -or (Get-Item -LiteralPath $File).Length -eq 0) { throw "Missing $File" }
}
Push-Location $repo
try {
    if ($ResumeDependencies) {
        & "$env:VCPKG_ROOT\vcpkg.exe" install "--x-manifest-root=$tools\local-manifest" --triplet x64-windows-static "--x-install-root=$env:VCPKG_ROOT\installed"
        Assert-BuildStage 'vcpkg'
    }
    foreach ($lib in 'avcodec','vpx','opus','aom') {
        if (!(Get-ChildItem "$env:VCPKG_ROOT\installed\x64-windows-static\lib\*$lib*.lib")) { throw "Missing $lib. Resume dependencies first." }
    }
    Confirm-File 'src\bridge_generated.rs'
    Confirm-File 'flutter\lib\generated_bridge.dart'
    & cargo.exe build --manifest-path libs/virtual_display/dylib/Cargo.toml --locked --release
    Assert-BuildStage 'Virtual display library'
    & cargo.exe build --locked --release --lib --features flutter,hwcodec,vram
    Assert-BuildStage 'RustDesk core'
    Confirm-File 'target\release\librustdesk.dll'
    Confirm-File 'target\release\deps\dylib_virtual_display.dll'
    & $cmake -S flutter/windows -B $build -G 'Visual Studio 18 2026' -A x64 '-DFLUTTER_TARGET_PLATFORM=windows-x64' '-DCMAKE_POLICY_VERSION_MINIMUM=3.5'
    Assert-BuildStage 'CMake generation'
    & $cmake --build $build --config Release --target INSTALL --parallel 4
    Assert-BuildStage 'Windows runner'
    Copy-Item -LiteralPath 'target\release\deps\dylib_virtual_display.dll' -Destination $bundle
    foreach ($file in 'rustdesk.exe','flutter_windows.dll','librustdesk.dll','dylib_virtual_display.dll','data\icudtl.dat','data\app.so','data\flutter_assets\AssetManifest.bin') {
        Confirm-File (Join-Path $bundle $file)
    }
    if ((Get-FileHash "$bundle\librustdesk.dll").Hash -ne (Get-FileHash 'target\release\librustdesk.dll').Hash) { throw 'Incorrect core' }
    & python.exe -m pip install --only-binary=:all: --require-hashes --target $env:PYTHONPATH -r .github/requirements/portable-pack.txt
    Assert-BuildStage 'Brotli'
    $resource = Get-ChildItem -LiteralPath "$build\runner" -Recurse -Filter Runner.res | Where-Object FullName -Match '\\Release\\' | Select-Object -First 1
    if ($resource) { Copy-Item -LiteralPath $resource.FullName -Destination 'libs\portable\Runner.res' }
    Push-Location 'libs\portable'
    try {
        & python.exe ./generate.py -f $bundle -o . -e "$bundle\rustdesk.exe"
        Assert-BuildStage 'Portable packer'
    } finally { Pop-Location }
    $packer = 'target\release\rustdesk-portable-packer.exe'
    Confirm-File $packer
    if ((Get-Item $packer).Length -lt (Get-Item 'libs\portable\data.bin').Length) { throw 'Missing packed data' }
    $ver = ([regex]::Match((Get-Content -LiteralPath 'Cargo.toml' -Raw), '(?m)^version\s*=\s*"([^"]+)"')).Groups[1].Value
    if (!$ver) { throw 'Cannot parse version from Cargo.toml' }
    $installer = Join-Path $PSScriptRoot "rustdesk-$ver-x64-test-install.exe"
    Copy-Item -LiteralPath $packer -Destination $installer
    Get-FileHash -LiteralPath $installer -Algorithm SHA256
} finally { Pop-Location }
