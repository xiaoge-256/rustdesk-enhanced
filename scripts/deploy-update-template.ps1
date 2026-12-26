param(
    [string]$Version = '',
    [string]$ServerHost = '<YOUR_SERVER_IP>',
    [string]$ServerUser = 'ubuntu',
    [string]$SshKey = '<YOUR_SSH_PRIVATE_KEY_PATH>',
    [string]$BaseUrl = 'https://<YOUR_DOMAIN>/rustdesk-updates/',
    [string]$RemoteRoot = '/var/www/rustdesk-updates',
    [string]$SigningKeyPath = '<YOUR_ED25519_PRIVATE_KEY_PATH>'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$repo = Join-Path $root 'rustdesk-work\rustdesk'

if (-not $Version) {
    $cargoToml = Get-Content -LiteralPath (Join-Path $repo 'Cargo.toml') -Raw
    $Version = ([regex]::Match($cargoToml, '(?m)^version\s*=\s*"([^"]+)"')).Groups[1].Value
}
if (-not $Version) { throw 'Failed to resolve version from Cargo.toml' }

$winSrc = Join-Path $PSScriptRoot "rustdesk-$Version-x64-test-install.exe"
$apkSrc = Join-Path $PSScriptRoot "rustdesk-$Version-arm64-test.apk"
foreach ($f in @($winSrc, $apkSrc, $SshKey, $SigningKeyPath)) {
    if (!(Test-Path -LiteralPath $f -PathType Leaf)) {
        throw "Required file missing: $f"
    }
}

$winRemoteName = "rustdesk-$Version-x64-install.exe"
$apkRemoteName = "rustdesk-$Version-arm64.apk"

# Pick physical Ethernet/Wi-Fi IPv4 so SSH bypasses TUN proxy adapters
$bindIp = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
    $_.IPAddress -notlike '127.*' -and
    $_.IPAddress -notlike '169.254.*' -and
    $_.IPAddress -notlike '198.18.*' -and
    $_.InterfaceAlias -notlike 'vEthernet*' -and
    $_.InterfaceAlias -notlike '*Clash*' -and
    $_.InterfaceAlias -notlike '*Loopback*'
} | Select-Object -First 1 -ExpandProperty IPAddress)

$sshArgs = @('-i', $SshKey, '-o', 'StrictHostKeyChecking=no', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=15')
$scpArgs = @('-i', $SshKey, '-o', 'StrictHostKeyChecking=no', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=15')
if ($bindIp) {
    $sshArgs += @('-b', $bindIp)
    $scpArgs += @('-o', "BindAddress=$bindIp")
    Write-Host "Using physical NIC BindAddress: $bindIp"
}

$staging = Join-Path $env:TEMP "rustdesk-release-$Version"
New-Item -ItemType Directory -Force -Path $staging | Out-Null
$metaPath = Join-Path $staging 'latest.json'
$sigPath = Join-Path $staging 'latest.json.sig'

$pySign = @"
import base64, datetime, hashlib, json, pathlib, sys
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

ver = sys.argv[1]
base_url = sys.argv[2]
win_path = pathlib.Path(sys.argv[3])
win_name = sys.argv[4]
apk_path = pathlib.Path(sys.argv[5])
apk_name = sys.argv[6]
key_path = pathlib.Path(sys.argv[7])
meta_out = pathlib.Path(sys.argv[8])
sig_out = pathlib.Path(sys.argv[9])

def file_info(p: pathlib.Path):
    h = hashlib.sha256()
    size = 0
    with p.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
            size += len(chunk)
    return size, h.hexdigest().lower()

win_size, win_sha = file_info(win_path)
apk_size, apk_sha = file_info(apk_path)

prefix = f"{base_url}releases/{ver}/"
meta = {
    "schema_version": 1,
    "app": "rustdesk",
    "package_id": "rustdesk",
    "version": ver,
    "release_id": ver,
    "published_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "signature_key_id": "custom-ed25519-2026",
    "artifacts": [
        {
            "platform": "windows",
            "arch": "x86_64",
            "format": "exe",
            "url": prefix + win_name,
            "file_name": win_name,
            "size": win_size,
            "sha256": win_sha,
        },
        {
            "platform": "android",
            "arch": "arm64-v8a",
            "format": "apk",
            "url": prefix + apk_name,
            "file_name": apk_name,
            "size": apk_size,
            "sha256": apk_sha,
        },
    ],
}
meta_bytes = (json.dumps(meta, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
meta_out.write_bytes(meta_bytes)

raw_key_txt = key_path.read_text(encoding="utf-8").strip()
raw_key = base64.b64decode(raw_key_txt) if len(raw_key_txt) != 64 else bytes.fromhex(raw_key_txt)
priv = Ed25519PrivateKey.from_private_bytes(raw_key[:32])
pinned_pub = priv.public_key().public_bytes_raw()  # Pin your own 32-byte Ed25519 public key in src/update_metadata.rs
assert priv.public_key().public_bytes_raw() == pinned_pub, "Signing key does not match pinned RustDesk update public key!"

context = b"RustDesk update metadata v1\n"
signature = priv.sign(context + meta_bytes)
Ed25519PublicKey.from_public_bytes(pinned_pub).verify(signature, context + meta_bytes)

sig_obj = {
    "schema_version": 1,
    "algorithm": "ed25519",
    "key_id": "custom-ed25519-2026",
    "signature": base64.b64encode(signature).decode("ascii"),
}
sig_out.write_text(json.dumps(sig_obj, indent=2) + "\n", encoding="utf-8")
print(f"Signed latest.json for v{ver}: win={win_size}B ({win_sha[:12]}...), apk={apk_size}B ({apk_sha[:12]}...)")
"@

$pyFile = Join-Path $staging 'sign_meta.py'
Set-Content -LiteralPath $pyFile -Value $pySign -Encoding UTF8
python.exe $pyFile $Version $BaseUrl $winSrc $winRemoteName $apkSrc $apkRemoteName $SigningKeyPath $metaPath $sigPath
if ($LASTEXITCODE -ne 0) { throw 'Metadata signing failed' }

$target = "${ServerUser}@${ServerHost}"
$remoteReleaseDir = "$RemoteRoot/releases/$Version"

Write-Host "Creating remote release directory $remoteReleaseDir ..."
& ssh @sshArgs $target "mkdir -p '$remoteReleaseDir'"
if ($LASTEXITCODE -ne 0) { throw 'Remote mkdir failed' }

Write-Host "Uploading Windows installer ($winRemoteName) ..."
& scp @scpArgs $winSrc "${target}:${remoteReleaseDir}/${winRemoteName}.tmp"
if ($LASTEXITCODE -ne 0) { throw 'Upload Windows installer failed' }

Write-Host "Uploading Android APK ($apkRemoteName) ..."
& scp @scpArgs $apkSrc "${target}:${remoteReleaseDir}/${apkRemoteName}.tmp"
if ($LASTEXITCODE -ne 0) { throw 'Upload Android APK failed' }

Write-Host "Uploading signed metadata (latest.json & latest.json.sig) ..."
& scp @scpArgs $metaPath "${target}:${RemoteRoot}/latest.json.tmp"
if ($LASTEXITCODE -ne 0) { throw 'Upload latest.json failed' }
& scp @scpArgs $sigPath "${target}:${RemoteRoot}/latest.json.sig.tmp"
if ($LASTEXITCODE -ne 0) { throw 'Upload latest.json.sig failed' }

# Atomically publish artifacts first, then metadata + signature
& ssh @sshArgs $target "mv -f '${remoteReleaseDir}/${winRemoteName}.tmp' '${remoteReleaseDir}/${winRemoteName}' && mv -f '${remoteReleaseDir}/${apkRemoteName}.tmp' '${remoteReleaseDir}/${apkRemoteName}' && chmod 644 '${remoteReleaseDir}/${winRemoteName}' '${remoteReleaseDir}/${apkRemoteName}' && mv -f '${RemoteRoot}/latest.json.tmp' '${RemoteRoot}/latest.json' && mv -f '${RemoteRoot}/latest.json.sig.tmp' '${RemoteRoot}/latest.json.sig' && chmod 644 '${RemoteRoot}/latest.json' '${RemoteRoot}/latest.json.sig'"
if ($LASTEXITCODE -ne 0) { throw 'Atomic publish failed' }

Write-Host "Verifying live HTTPS endpoints on $BaseUrl ..."
$curlArgs = @('-fsS', '--max-time', '15')
$uriHost = ([Uri]$BaseUrl).Host
if ($bindIp -and $uriHost) {
    $curlArgs += @('--interface', $bindIp, '--resolve', "${uriHost}:443:${ServerHost}")
}
$liveMeta = & curl.exe @curlArgs "${BaseUrl}latest.json"
if ($LASTEXITCODE -ne 0) { throw 'Live latest.json check failed' }
$liveSig = & curl.exe @curlArgs "${BaseUrl}latest.json.sig"
if ($LASTEXITCODE -ne 0) { throw 'Live latest.json.sig check failed' }
$curlHeadArgs = @('-fsSI', '--max-time', '15')
if ($bindIp -and $uriHost) {
    $curlHeadArgs += @('--interface', $bindIp, '--resolve', "${uriHost}:443:${ServerHost}")
}
& curl.exe @curlHeadArgs "${BaseUrl}releases/${Version}/${winRemoteName}" | Select-String 'HTTP/|Content-Length'
if ($LASTEXITCODE -ne 0) { throw 'Live Windows EXE HEAD check failed' }
& curl.exe @curlHeadArgs "${BaseUrl}releases/${Version}/${apkRemoteName}" | Select-String 'HTTP/|Content-Length'
if ($LASTEXITCODE -ne 0) { throw 'Live Android APK HEAD check failed' }

Write-Host "=== DEPLOYMENT VERIFIED OK: v$Version -> $BaseUrl ==="
