param(
    [string]$ServerHost = '<YOUR_SERVER_IP>',
    [string]$ServerUser = 'ubuntu',
    [string]$SshKey = '<YOUR_SSH_PRIVATE_KEY_PATH>',
    [string]$RemoteDir = '/var/www/rustdesk-site',
    [string]$PublicUrl = 'https://<YOUR_DOMAIN>/rustdesk/'
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$siteDir = Join-Path $repo 'website'
$indexFile = Join-Path $siteDir 'index.html'
if (!(Test-Path -LiteralPath $indexFile -PathType Leaf)) {
    throw "Missing site file: $indexFile"
}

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

$target = "${ServerUser}@${ServerHost}"
& ssh @sshArgs $target "sudo mkdir -p '$RemoteDir/assets' && sudo chown -R ${ServerUser}:${ServerUser} '$RemoteDir'"
if ($LASTEXITCODE -ne 0) { throw 'Remote mkdir failed' }

$assetsDir = Join-Path $siteDir 'assets'
if (Test-Path -LiteralPath $assetsDir -PathType Container) {
    $imgs = Get-ChildItem -LiteralPath $assetsDir -File
    foreach ($img in $imgs) {
        & scp @scpArgs $img.FullName "${target}:${RemoteDir}/assets/$($img.Name).tmp"
        if ($LASTEXITCODE -ne 0) { throw "Upload asset failed: $($img.Name)" }
    }
    & ssh @sshArgs $target "for f in '${RemoteDir}'/assets/*.tmp; do [ -e `"`$f`" ] && mv -f `"`$f`" `"`${f%.tmp}`"; done && chmod 644 '${RemoteDir}'/assets/*"
    if ($LASTEXITCODE -ne 0) { throw 'Atomic asset publish failed' }
}

& scp @scpArgs $indexFile "${target}:${RemoteDir}/index.html.tmp"
if ($LASTEXITCODE -ne 0) { throw 'Upload index.html failed' }

& ssh @sshArgs $target "mv -f '${RemoteDir}/index.html.tmp' '${RemoteDir}/index.html' && chmod 644 '${RemoteDir}/index.html'"
if ($LASTEXITCODE -ne 0) { throw 'Atomic site publish failed' }

$uriHost = ([Uri]$PublicUrl).Host
$curlArgs = @('-fsSI', '--max-time', '15')
if ($bindIp -and $uriHost) {
    $curlArgs += @('--interface', $bindIp, '--resolve', "${uriHost}:443:${ServerHost}")
}
& curl.exe @curlArgs $PublicUrl | Select-String 'HTTP/|Content-Type|Content-Length'
if ($LASTEXITCODE -ne 0) { throw "Live site check failed for $PublicUrl" }

Write-Host "=== DOWNLOAD SITE DEPLOYED OK -> $PublicUrl ==="
