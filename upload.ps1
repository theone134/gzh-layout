param(
    [Parameter(Mandatory = $true)][string[]]$Paths,
    [string]$Slug = "",
    [string]$ConfigFile = "",
    [switch]$AsJson
)

# 把本地图片传到图床，返回公网地址。
# 流程：按需压缩/缩放 → scp 到服务器 /tmp → sudo 搬到 img 目录 → 输出 URL
#
# 依赖：Windows 自带 ssh/scp；服务器 Caddy 已配置 /img/* 静态服务。

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($ConfigFile)) { $ConfigFile = Join-Path $Root "图床配置.json" }

$defaults = [ordered]@{
    host        = "8.136.146.114"
    user        = "friend"
    key         = (Join-Path $env:USERPROFILE ".ssh\friend_key")
    remote_dir  = "/var/lib/docker/volumes/cloud-package_caddy_data/_data/img"
    public_base = "https://8.136.146.114.sslip.io/img"
    max_width   = 1080
    max_kb      = 400
}

if (-not (Test-Path $ConfigFile)) {
    [System.IO.File]::WriteAllText($ConfigFile, ($defaults | ConvertTo-Json),
        (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "已生成配置：$ConfigFile"
}

$cfg = Get-Content $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($k in $defaults.Keys) {
    if (-not $cfg.$k) { $cfg | Add-Member -NotePropertyName $k -NotePropertyValue $defaults[$k] -Force }
}

if ([string]::IsNullOrWhiteSpace($Slug)) { $Slug = "misc" }
$Slug = ($Slug -replace '[^a-zA-Z0-9_-]', '-').Trim('-')
if ([string]::IsNullOrWhiteSpace($Slug)) { $Slug = "misc" }

function Compress-IfNeeded([string]$src, [string]$tmpDir) {
    $fi = Get-Item $src
    $ext = $fi.Extension.ToLower()
    try { $img = [System.Drawing.Image]::FromFile($src) } catch { return $src }

    $maxW  = [int]$cfg.max_width
    $maxKB = [int]$cfg.max_kb
    $hasAlpha = ($ext -eq ".png")

    $curW = [Math]::Min($img.Width, $maxW)
    $outName = [System.IO.Path]::GetFileNameWithoutExtension($fi.Name) + $(if ($hasAlpha) { ".png" } else { ".jpg" })
    $outPath = Join-Path $tmpDir $outName

    # 反复缩小直到体积达标（PNG 靠尺寸，JPEG 还有质量兜底）
    $done = $false
    for ($i = 0; $i -lt 7 -and -not $done; $i++) {
        $scale = $curW / $img.Width
        $nw = [Math]::Max(1, [int]($img.Width * $scale))
        $nh = [Math]::Max(1, [int]($img.Height * $scale))
        $bmp = New-Object System.Drawing.Bitmap($nw, $nh)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.Clear([System.Drawing.Color]::White)
        $g.DrawImage($img, 0, 0, $nw, $nh)
        $g.Dispose()
        if ($hasAlpha) {
            $bmp.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
        } else {
            $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq "image/jpeg" }
            $enc = New-Object System.Drawing.Imaging.EncoderParameters(1)
            $enc.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]84)
            $bmp.Save($outPath, $codec, $enc)
        }
        $bmp.Dispose()
        if (((Get-Item $outPath).Length / 1KB) -le $maxKB) { $done = $true }
        else { $curW = [int]($curW * 0.8) }
    }
    $img.Dispose()
    return $outPath
}

$tmpDir = Join-Path $env:TEMP ("gzh-upload-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null

$results = @()
foreach ($p in $Paths) {
    if (-not (Test-Path $p)) { Write-Output "跳过（不存在）：$p"; continue }
    $src = (Resolve-Path $p).Path
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"

    try {
        $prepared = Compress-IfNeeded $src $tmpDir
    } catch {
        Write-Output "压缩失败（按原图上传）：$($_.Exception.Message)"
        $prepared = $src
    }

    $base = [System.IO.Path]::GetFileNameWithoutExtension($prepared)
    $ext = [System.IO.Path]::GetExtension($prepared)
    $remoteName = "$base-$stamp$ext"

    $scpArgs = @("-i", $cfg.key, "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new",
                 $prepared, "$($cfg.user)@$($cfg.host):/tmp/$remoteName")
    $scpOut = & scp @scpArgs 2>&1
    if ($LASTEXITCODE -ne 0) { throw "scp 失败：$scpOut" }

    $remote = "sudo mkdir -p $($cfg.remote_dir)/$Slug && sudo mv /tmp/$remoteName $($cfg.remote_dir)/$Slug/ && sudo chmod 644 $($cfg.remote_dir)/$Slug/$remoteName"
    $sshOut = & ssh -i $cfg.key -o BatchMode=yes -o StrictHostKeyChecking=accept-new "$($cfg.user)@$($cfg.host)" $remote 2>&1
    if ($LASTEXITCODE -ne 0) { throw "远程搬运失败：$sshOut" }

    $url = "$($cfg.public_base)/$Slug/$remoteName"
    $results += [pscustomobject]@{
        Source = $src
        Name   = $remoteName
        Url    = $url
        KB     = [math]::Round((Get-Item $prepared).Length / 1KB, 1)
    }
    Write-Output "OK  $remoteName  ($([math]::Round((Get-Item $prepared).Length/1KB,1)) KB)"
}

Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

if ($AsJson) {
    $results | ConvertTo-Json -Depth 4 -Compress
} else {
    Write-Output ""
    foreach ($r in $results) { Write-Output $r.Url }
}
