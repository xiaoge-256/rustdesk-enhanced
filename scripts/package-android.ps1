$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$repo = Join-Path $root 'rustdesk-work\rustdesk'
$tools = Join-Path $root 'toolchains'
$env:ANDROID_HOME = 'C:\Android\Sdk'
$env:JAVA_HOME = 'C:\Program Files\Eclipse Adoptium\jdk-17.0.19.10-hotspot'
$env:Path = "$tools\flutter-3.24.5\flutter\bin;$HOME\.cargo\bin;$env:Path"
$llvm = "$env:ANDROID_HOME\ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64"
$bin = "$env:ANDROID_HOME\build-tools\35.0.0"
$abi = 'arm64-v8a'
$jni = "$repo\flutter\android\app\src\main\jniLibs\$abi"
$core = "$repo\target\aarch64-linux-android\release\liblibrustdesk.so"
function Assert-AndroidStep([string]$Step) {
    if ($LASTEXITCODE -ne 0) { throw "$Step failed with $LASTEXITCODE" }
}
Push-Location $repo
try {
    $ver = ([regex]::Match((Get-Content -LiteralPath 'Cargo.toml' -Raw), '(?m)^version\s*=\s*"([^"]+)"')).Groups[1].Value
    if (!$ver) { throw 'Cannot parse version from Cargo.toml' }
    $pubspec = Get-Content -LiteralPath 'flutter\pubspec.yaml' -Raw
    $pubMatch = [regex]::Match($pubspec, '(?m)^version:\s*([0-9.]+)\+([0-9]+)')
    if (!$pubMatch.Success) { throw 'Cannot parse version from flutter/pubspec.yaml' }
    $pubVer = $pubMatch.Groups[1].Value
    $pubCode = $pubMatch.Groups[2].Value
    if ($pubVer -ne $ver) { throw "Version mismatch: Cargo.toml=$ver vs pubspec.yaml=$pubVer" }
    $localPropsPath = "$repo\flutter\android\local.properties"
    if (Test-Path -LiteralPath $localPropsPath) {
        $lp = Get-Content -LiteralPath $localPropsPath -Raw
        $lp = [regex]::Replace($lp, '(?m)^flutter\.versionName=.*$', "flutter.versionName=$pubVer")
        $lp = [regex]::Replace($lp, '(?m)^flutter\.versionCode=.*$', "flutter.versionCode=$pubCode")
        Set-Content -LiteralPath $localPropsPath -Value $lp -NoNewline
    }
    if (!(Test-Path -LiteralPath $core -PathType Leaf)) { throw "Build the Rust core first: $core" }
    New-Item -ItemType Directory -Path $jni -Force | Out-Null
    Copy-Item -LiteralPath $core -Destination "$jni\librustdesk.so"
    Copy-Item -LiteralPath "$llvm\sysroot\usr\lib\aarch64-linux-android\libc++_shared.so" -Destination $jni
    & "$tools\gradle-8.11.1\bin\gradle.bat" -p flutter/android --no-daemon --max-workers=3 '-Dorg.gradle.jvmargs=-Xmx3g' '-Pkotlin.incremental=false' '-Pkotlin.compiler.execution.strategy=in-process' '-Ptarget-platform=android-arm64' '-Psplit-per-abi=true' -I "$PSScriptRoot\android-test.gradle" :app:assembleRelease
    Assert-AndroidStep 'Gradle release'
    $apk = "$repo\flutter\build\app\outputs\flutter-apk\app-$abi-release.apk"
    & "$bin\apksigner.bat" verify --verbose --print-certs $apk
    Assert-AndroidStep 'APK signature'
    & "$bin\zipalign.exe" -c -P 16 4 $apk
    Assert-AndroidStep 'ZIP alignment'
    $badging = & "$bin\aapt.exe" dump badging $apk | Select-String '^(package:|sdkVersion:|targetSdkVersion:|native-code:)'
    $badging
    Assert-AndroidStep 'Manifest'
    if (($badging | Out-String) -notmatch "versionName='$([regex]::Escape($ver))'") {
        throw "APK versionName does not match Cargo.toml ($ver)!"
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($apk)
    try {
        foreach ($name in 'librustdesk.so','libc++_shared.so','libapp.so','libflutter.so') {
            $entry = $archive.GetEntry("lib/$abi/$name")
            if (!$entry -or $entry.Length -lt 64) { throw "Missing $name" }
            $stream = $entry.Open()
            try {
                $header = [System.IO.BinaryReader]::new($stream).ReadBytes(20)
                if ([BitConverter]::ToUInt32($header,0) -ne 0x464C457F -or $header[4] -ne 2 -or [BitConverter]::ToUInt16($header,18) -ne 183) { throw "Wrong architecture: $name" }
            } finally { $stream.Dispose() }
        }
        $stream = $archive.GetEntry("lib/$abi/librustdesk.so").Open()
        try {
            if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne (Get-FileHash $core).Hash) { throw 'Rust library does not match this build' }
        } finally { $stream.Dispose() }
    } finally { $archive.Dispose() }
    $dest = Join-Path $PSScriptRoot "rustdesk-$ver-arm64-test.apk"
    Copy-Item -LiteralPath $apk -Destination $dest
    Get-FileHash -LiteralPath $dest
} finally { Pop-Location }
