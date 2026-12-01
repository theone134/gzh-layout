param(
    [Parameter(Mandatory = $true)][string]$Prompt,
    [Parameter(Mandatory = $true)][string]$OutFile,
    [int]$Width = 1024,
    [int]$Height = 576,
    [ValidateSet('photo','cover','divider','icon')]
    [string]$Kind = 'photo',
    [string]$ConfigFile = ""
)

# 图片生成：优先用配置好的 OpenAI 兼容图片接口，没配就走免费的 pollinations(flux) 兜底。
# 成功：写出 $OutFile 并打印实际使用的引擎

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Security

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($ConfigFile)) { $ConfigFile = Join-Path $Root "生图配置.json" }

$cfg = $null
if (Test-Path $ConfigFile) {
    try { $cfg = Get-Content $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $cfg = $null }
}

function Read-Utf8Body($Response) {
    $ms = New-Object System.IO.MemoryStream
    $Response.RawContentStream.Position = 0
    $Response.RawContentStream.CopyTo($ms)
    return [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
}

function Get-StoredKey([string]$B64) {
    if (-not $B64) { return "" }
    try {
        $enc = [Convert]::FromBase64String($B64)
        $plain = [System.Security.Cryptography.ProtectedData]::Unprotect($enc, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        return [System.Text.Encoding]::UTF8.GetString($plain)
    } catch { return "" }
}

# 裁掉底部水印条
function Remove-BottomStrip([string]$Src, [string]$Dst, [double]$Ratio) {
    $img = [System.Drawing.Image]::FromFile($Src)
    $h = [int]($img.Height * (1 - $Ratio))
    $bmp = New-Object System.Drawing.Bitmap($img.Width, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $r = New-Object System.Drawing.Rectangle(0, 0, $img.Width, $h)
    $g.DrawImage($img, $r, $r, [System.Drawing.GraphicsUnit]::Pixel)
    $g.Dispose(); $img.Dispose()
    $bmp.Save($Dst, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}

# ── 按素材类型套用提示词模板与画幅 ──
switch ($Kind) {
    'cover' {
        $Prompt = "Wide horizontal poster background for a WeChat article cover. $Prompt. Keep the main subject in the central 70 percent of the frame, well away from all edges, and let the left third stay relatively clean for a title. Cinematic, high quality, no text, no letters, no logo, no watermark."
        $Width = 900; $Height = 383
    }
    'divider' {
        $Prompt = "Minimalist flat decorative divider motif: $Prompt. A single small continuous element, clean vector look, centered on a pure white background, the whole motif inside the central 50 percent of the frame with wide empty margins on every side, no text, no letters."
        $Width = 1024; $Height = 1024
    }
    'icon' {
        $Prompt = "Minimalist line icon: $Prompt. Single color stroke only, simple geometry, centered on a pure white background, the icon inside the central 50 percent of the frame with wide empty margins, no text, no letters, no shading."
        $Width = 1024; $Height = 1024
    }
    default {
        $Prompt = "$Prompt. Cinematic photography, soft natural light, shallow depth of field, main subject centered and away from the edges, 16:9."
        $Width = 1024; $Height = 576
    }
}
$dir = Split-Path -Parent $OutFile
if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }

$usedEngine = ""
$apiKey = ""
if ($cfg) { $apiKey = Get-StoredKey $cfg.key_enc }
$hasApi = ($apiKey -and $cfg.base_url -and $cfg.model)

if ($hasApi) {
    # ── 走用户配置的 OpenAI 兼容图片接口 ──
    $usedEngine = "api:$($cfg.model)"
    $uri = "$($cfg.base_url.TrimEnd('/'))"
    if ($uri -notmatch '/images/generations$') { $uri = "$uri/images/generations" }

    # 不同模型支持的尺寸和参数不一样，先归一化
    $modelName  = "$($cfg.model)"
    $isGptImage = $modelName -match 'gpt-image|gpt-4o-image|image-1'
    $isDallE3   = $modelName -match 'dall-e-3'
    $ratio      = [double]$Width / [double]$Height
    $sizeWanted = "$($Width)x$($Height)"
    $sizeFinal  = $sizeWanted

    if ($isGptImage) {
        $allowed = @("1024x1024", "1536x1024", "1024x1536", "auto")
        if ($allowed -notcontains $sizeWanted) {
            $sizeFinal = if ($ratio -gt 1.15) { "1536x1024" } elseif ($ratio -lt 0.87) { "1024x1536" } else { "1024x1024" }
        }
    } elseif ($isDallE3) {
        $allowed = @("1024x1024", "1792x1024", "1024x1792")
        if ($allowed -notcontains $sizeWanted) {
            $sizeFinal = if ($ratio -gt 1.15) { "1792x1024" } elseif ($ratio -lt 0.87) { "1024x1792" } else { "1024x1024" }
        }
    }

    function Invoke-ImageApi([hashtable]$Body, [string]$Uri, [string]$Key) {
        $jsonBody = $Body | ConvertTo-Json -Depth 6 -Compress
        $resp = Invoke-WebRequest -Uri $Uri -Method Post `
            -Headers @{ Authorization = "Bearer $Key" } `
            -ContentType "application/json; charset=utf-8" `
            -Body ([System.Text.Encoding]::UTF8.GetBytes($jsonBody)) `
            -TimeoutSec 240 -UseBasicParsing
        return ((Read-Utf8Body $resp) | ConvertFrom-Json)
    }

    $payload = @{ model = $modelName; prompt = $Prompt; n = 1; size = $sizeFinal }
    if (-not $isGptImage) { $payload["response_format"] = "b64_json" }
    if ($cfg.quality) { $payload["quality"] = "$($cfg.quality)" }

    $json = $null
    try {
        $json = Invoke-ImageApi $payload $uri $apiKey
    } catch {
        # 中转站行为不一，退一步用最保守的参数重试一次
        $simple = @{ model = $modelName; prompt = $Prompt; n = 1 }
        $json = Invoke-ImageApi $simple $uri $apiKey
    }

    $item = $json.data[0]
    if ($item.b64_json) {
        [System.IO.File]::WriteAllBytes($OutFile, [Convert]::FromBase64String($item.b64_json))
    } elseif ($item.url) {
        $img = Invoke-WebRequest -Uri $item.url -UseBasicParsing -TimeoutSec 120
        [System.IO.File]::WriteAllBytes($OutFile, $img.Content)
    } else {
        throw "接口没有返回图片数据"
    }
} else {
    # ── 免费兜底：pollinations flux（免费额度约 45 秒 1 张）──
    $usedEngine = "pollinations:flux"
    $enc = [uri]::EscapeDataString($Prompt)
    $u = "https://image.pollinations.ai/prompt/$enc`?width=$Width&height=$Height&model=flux&nologo=true&seed=$((Get-Random -Minimum 1 -Maximum 99999))"
    $tmpRaw = [System.IO.Path]::ChangeExtension($OutFile, ".raw.jpg")
    $done = $false
    for ($attempt = 1; $attempt -le 3 -and -not $done; $attempt++) {
        try {
            $img = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 120 -Headers @{ "User-Agent" = "Mozilla/5.0" }
            [System.IO.File]::WriteAllBytes($tmpRaw, $img.Content)
            $done = $true
        } catch {
            if ($_.Exception.Message -match "402|FREE_LIMIT") {
                if ($attempt -lt 3) { Start-Sleep -Seconds 46 }
                else { throw "pollinations 免费额度用完了（约每 45 秒 1 张）。想连续生成，在「生图配置.json」里填自己的图片 API。" }
            } else { throw }
        }
    }
    try {
        Remove-BottomStrip $tmpRaw $OutFile 0.07
        Remove-Item $tmpRaw -Force -ErrorAction SilentlyContinue
    } catch {
        Move-Item $tmpRaw $OutFile -Force
    }

}
# ── 后处理：模型不保证画幅，这里强制裁到目标比例 ──
if (Test-Path $OutFile) {
    try {
        $img = [System.Drawing.Image]::FromFile($OutFile)
        $targetRatio = 0.0
        if ($Kind -eq 'cover') { $targetRatio = 2.35 }        # 公众号首图
        elseif ($Kind -eq 'divider') { $targetRatio = 8.0 }   # 分隔符：细长条
        # icon 保持原样，由排版端控制显示尺寸

        if ($targetRatio -gt 0) {
            $cur = $img.Width / $img.Height
            if ($cur -gt $targetRatio) {
                $nh = $img.Height
                $nw = [int]($nh * $targetRatio)
                $sx = [int](($img.Width - $nw) / 2); $sy = 0
            } else {
                $nw = $img.Width
                $nh = [int]($nw / $targetRatio)
                $sx = 0; $sy = [int](($img.Height - $nh) / 2)
            }
            $bmp = New-Object System.Drawing.Bitmap($nw, $nh)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $g.InterpolationMode = 'HighQualityBicubic'
            $g.DrawImage($img, (New-Object System.Drawing.Rectangle(0, 0, $nw, $nh)), (New-Object System.Drawing.Rectangle($sx, $sy, $nw, $nh)), [System.Drawing.GraphicsUnit]::Pixel)
            $g.Dispose()
            $img.Dispose()
            $tmp2 = [System.IO.Path]::ChangeExtension($OutFile, ".post.png")
            $bmp.Save($tmp2, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            Move-Item $tmp2 $OutFile -Force
        } else { $img.Dispose() }
    } catch {}
}
Write-Output $usedEngine
