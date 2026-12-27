param(
    [string]$AndroidHome = $env:ANDROID_HOME,
    [string]$AndroidNdkHome = $env:ANDROID_NDK_HOME,
    [string]$FlutterRoot = $env:FLUTTER_ROOT,
    [string]$GradleExe = '',
    [switch]$UseReleaseKeystore,
    [string]$KeyPropertiesPath = '',
    [string]$OutputDir = ''
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent

function Assert-AndroidStep([string]$Step) {
    if ($LASTEXITCODE -ne 0) { throw "$Step failed with exit code $LASTEXITCODE" }
}

if (-not $AndroidHome) { $AndroidHome = "$env:LOCALAPPDATA\Android\Sdk" }
if (!(Test-Path -LiteralPath $AndroidHome -PathType Container)) {
    throw "ANDROID_HOME not found: $AndroidHome. Set `$env:ANDROID_HOME or pass -AndroidHome <path>."
}
$env:ANDROID_HOME = (Resolve-Path -LiteralPath $AndroidHome).Path

if (-not $AndroidNdkHome) {
    $ndkDir = Get-ChildItem (Join-Path $env:ANDROID_HOME 'ndk') -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1
    if (-not $ndkDir) { throw "No Android NDK found under $env:ANDROID_HOME\ndk." }
    $AndroidNdkHome = $ndkDir.FullName
}
$env:ANDROID_NDK_HOME = (Resolve-Path -LiteralPath $AndroidNdkHome).Path
$ndkVersionName = Split-Path $env:ANDROID_NDK_HOME -Leaf
$env:RUSTDESK_ANDROID_NDK_VERSION = $ndkVersionName

if (-not $FlutterRoot) {
    $flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
    if ($flutterCmd) {
        $FlutterRoot = Split-Path (Split-Path $flutterCmd.Source -Parent) -Parent
    } else {
        throw "Flutter SDK not found. Add Flutter 3.24.5 to PATH or pass -FlutterRoot <path>."
    }
}
$env:Path = "$FlutterRoot\bin;$HOME\.cargo\bin;$env:Path"

$buildToolsDir = Get-ChildItem (Join-Path $env:ANDROID_HOME 'build-tools') -Directory -ErrorAction SilentlyContinue |
    Sort-Object Name -Descending | Select-Object -First 1
if (-not $buildToolsDir) { throw "No Android build-tools found under $env:ANDROID_HOME\build-tools." }
$bin = $buildToolsDir.FullName

$llvm = Join-Path $env:ANDROID_NDK_HOME 'toolchains\llvm\prebuilt\windows-x86_64'
$abi = 'arm64-v8a'
$jni = "$repo\flutter\android\app\src\main\jniLibs\$abi"
$core = "$repo\target\aarch64-linux-android\release\liblibrustdesk.so"
if (-not $OutputDir) { $OutputDir = Join-Path $repo 'dist' }
New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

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

    # Ensure flutter/android/local.properties exists with current machine paths
    $localPropsPath = "$repo\flutter\android\local.properties"
    $sdkEsc = $env:ANDROID_HOME -replace '\\', '\\'
    $flutterEsc = $FlutterRoot -replace '\\', '\\'
    $lpContent = @(
        "sdk.dir=$sdkEsc",
        "flutter.sdk=$flutterEsc",
        "flutter.buildMode=release",
        "flutter.versionName=$pubVer",
        "flutter.versionCode=$pubCode"
    ) -join "`n"
    Set-Content -LiteralPath $localPropsPath -Value $lpContent -NoNewline

    Push-Location 'flutter'
    try {
        & flutter pub get
        Assert-AndroidStep 'flutter pub get'
    } finally { Pop-Location }

    if (!(Test-Path -LiteralPath $core -PathType Leaf)) {
        throw "Build the Android Rust core first via scripts/build-android-core.ps1 (missing $core)"
    }
    New-Item -ItemType Directory -Path $jni -Force | Out-Null
    Copy-Item -LiteralPath $core -Destination "$jni\librustdesk.so" -Force
    Copy-Item -LiteralPath "$llvm\sysroot\usr\lib\aarch64-linux-android\libc++_shared.so" -Destination $jni -Force

    $gradlew = Join-Path $repo 'flutter\android\gradlew.bat'
    if ($GradleExe) {
        $gradleBin = $GradleExe
    } elseif (Test-Path -LiteralPath $gradlew -PathType Leaf) {
        $gradleBin = $gradlew
    } else {
        $gradleCmd = Get-Command gradle -ErrorAction SilentlyContinue
        if ($gradleCmd) {
            $gradleBin = $gradleCmd.Source
        } else {
            throw "Neither flutter/android/gradlew.bat nor 'gradle' in PATH was found. Install Gradle 8.11.1+ and add it to PATH or pass -GradleExe <path-to-gradle.bat>."
        }
    }

    $repoKeyPropsPath = Join-Path $repo 'flutter\android\key.properties'
    $copiedKeyProps = $false
    if ($KeyPropertiesPath) {
        if (!(Test-Path -LiteralPath $KeyPropertiesPath -PathType Leaf)) {
            throw "KeyPropertiesPath not found: $KeyPropertiesPath"
        }
        Copy-Item -LiteralPath $KeyPropertiesPath -Destination $repoKeyPropsPath -Force
        $copiedKeyProps = $true
        $UseReleaseKeystore = $true
    }
    if ($UseReleaseKeystore) {
        if (!(Test-Path -LiteralPath $repoKeyPropsPath -PathType Leaf)) {
            throw "UseReleaseKeystore requires flutter/android/key.properties or -KeyPropertiesPath <path>."
        }
        $env:RUSTDESK_USE_RELEASE_KEYSTORE = '1'
    } else {
        $env:RUSTDESK_USE_RELEASE_KEYSTORE = '0'
    }

    $gradleArgs = @(
        '-p', 'flutter/android',
        '--no-daemon',
        '--max-workers=3',
        '-Dorg.gradle.jvmargs=-Xmx3g',
        '-Pkotlin.incremental=false',
        '-Pkotlin.compiler.execution.strategy=in-process',
        '-Ptarget-platform=android-arm64',
        '-Psplit-per-abi=true',
        '-I', "$PSScriptRoot\android-test.gradle",
        ':app:assembleRelease'
    )

    try {
        & $gradleBin @gradleArgs
        Assert-AndroidStep 'Gradle assembleRelease'
    } finally {
        if ($copiedKeyProps -and (Test-Path -LiteralPath $repoKeyPropsPath -PathType Leaf)) {
            Remove-Item -LiteralPath $repoKeyPropsPath -Force
        }
    }

    $apk = "$repo\flutter\build\app\outputs\flutter-apk\app-$abi-release.apk"
    $certOut = & "$bin\apksigner.bat" verify --verbose --print-certs $apk
    $certOut
    Assert-AndroidStep 'APK signature verification'
    if ($UseReleaseKeystore -and (($certOut | Out-String) -match 'CN=Android Debug')) {
        throw 'APK was unexpectedly signed with Android Debug keystore instead of release keystore!'
    }
    & "$bin\zipalign.exe" -c -P 16 4 $apk
    Assert-AndroidStep 'APK 16KB page zipalign check'

    $badging = & "$bin\aapt.exe" dump badging $apk | Select-String '^(package:|sdkVersion:|targetSdkVersion:|native-code:)'
    $badging
    Assert-AndroidStep 'APK manifest check'
    if (($badging | Out-String) -notmatch "versionName='$([regex]::Escape($ver))'") {
        throw "APK versionName does not match Cargo.toml ($ver)"
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($apk)
    try {
        foreach ($name in 'librustdesk.so','libc++_shared.so','libapp.so','libflutter.so') {
            $entry = $archive.GetEntry("lib/$abi/$name")
            if (!$entry -or $entry.Length -lt 64) { throw "Missing $name inside APK" }
            $stream = $entry.Open()
            try {
                $header = [System.IO.BinaryReader]::new($stream).ReadBytes(20)
                if ([BitConverter]::ToUInt32($header,0) -ne 0x464C457F -or $header[4] -ne 2 -or [BitConverter]::ToUInt16($header,18) -ne 183) {
                    throw "Unexpected ELF architecture for $name"
                }
            } finally { $stream.Dispose() }
        }
        $stream = $archive.GetEntry("lib/$abi/librustdesk.so").Open()
        try {
            if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne (Get-FileHash $core).Hash) {
                throw 'Bundled librustdesk.so does not match compiled Rust core'
            }
        } finally { $stream.Dispose() }
    } finally { $archive.Dispose() }

    $dest = Join-Path $OutputDir "rustdesk-$ver-arm64.apk"
    Copy-Item -LiteralPath $apk -Destination $dest -Force
    Write-Host "Built Android APK: $dest"
    Get-FileHash -LiteralPath $dest -Algorithm SHA256
} finally { Pop-Location }
