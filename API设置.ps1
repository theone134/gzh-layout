Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Security
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ── 高分屏 ──

$Root       = Split-Path -Parent $MyInvocation.MyCommand.Path

. (Join-Path $Root "lib.ps1")
Enable-DpiAware
$TextCfg    = Join-Path $Root "ai-config.json"
$ImageCfg   = Join-Path $Root "生图配置.json"
$GenPs1     = Join-Path $Root "gen-image.ps1"

function Col([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }
$Bg = Col "#1B1E24"; $PanelBg = Col "#23262D"; $LogBg = Col "#14161A"
$Fg = Col "#E6E8EB"; $Muted = Col "#828A96"; $Accent = Col "#07C160"; $Danger = Col "#E05A4E"; $Line = Col "#3A3F49"

function New-UiLabel {
    param([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [double]$Size = 9, $Color = $Fg, [switch]$Bold)
    $st = if ($Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text; $l.Location = New-Object System.Drawing.Point($X, $Y); $l.Size = New-Object System.Drawing.Size($W, $H)
    $l.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", $Size, $st)
    $l.ForeColor = $Color; $l.BackColor = [System.Drawing.Color]::Transparent
    return $l
}
function New-UiBox([int]$X, [int]$Y, [int]$W, [int]$H, [switch]$Password) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point($X, $Y); $t.Size = New-Object System.Drawing.Size($W, $H)
    $t.BackColor = $LogBg; $t.ForeColor = $Fg; $t.BorderStyle = "FixedSingle"
    $t.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10)
    if ($Password) { $t.UseSystemPasswordChar = $true }
    return $t
}
function New-UiButton([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [switch]$Primary) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text; $b.Location = New-Object System.Drawing.Point($X, $Y); $b.Size = New-Object System.Drawing.Size($W, $H)
    $b.FlatStyle = "Flat"; $b.Cursor = "Hand"
    $b.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    if ($Primary) {
        $b.FlatAppearance.BorderSize = 0
        $b.BackColor = $Accent; $b.ForeColor = [System.Drawing.Color]::White
    } else {
        $b.FlatAppearance.BorderColor = $Line; $b.FlatAppearance.BorderSize = 1
        $b.BackColor = $PanelBg; $b.ForeColor = $Fg
        $b.FlatAppearance.MouseOverBackColor = (Col "#2C323A")
    }
    return $b
}

function Get-Key([string]$EncB64) {
    if (-not $EncB64) { return "" }
    try {
        $b = [Convert]::FromBase64String($EncB64)
        $p = [System.Security.Cryptography.ProtectedData]::Unprotect($b, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        return [System.Text.Encoding]::UTF8.GetString($p)
    } catch { return "" }
}
function Protect-Key([string]$Key) {
    $b = [System.Text.Encoding]::UTF8.GetBytes($Key)
    $e = [System.Security.Cryptography.ProtectedData]::Protect($b, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    return [Convert]::ToBase64String($e)
}
function Get-Hint([string]$Key) {
    if (-not $Key) { return "未配置" }
    if ($Key.Length -gt 10) { return $Key.Substring(0, 5) + "…" + $Key.Substring($Key.Length - 4) }
    return "已保存"
}

$textCfgObj  = if (Test-Path $TextCfg)  { try { Get-Content $TextCfg  -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null } } else { $null }
$imageCfgObj = if (Test-Path $ImageCfg) { try { Get-Content $ImageCfg -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null } } else { $null }

# ── 窗体 ──
$form = New-Object System.Windows.Forms.Form
$form.Text = "API 设置"
$form.ClientSize = New-Object System.Drawing.Size(660, 620)
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox = $false
$form.StartPosition = "CenterScreen"
$form.BackColor = $Bg; $form.ForeColor = $Fg
$form.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$ico = Join-Path $Root "icon.ico"
if (Test-Path $ico) { try { $form.Icon = New-Object System.Drawing.Icon($ico) } catch {} }

$form.Controls.Add((New-UiLabel "API 设置" 22 14 300 30 17 $Fg -Bold))
$form.Controls.Add((New-UiLabel "所有模型接入都在这一页配置，其它窗口不再单独要求填 Key" 24 46 600 20 9 $Muted))

# ── 文本模型 ──
$y = 82
$form.Controls.Add((New-UiLabel "① 文本模型（写稿、调版）" 22 $y 400 22 10 $Accent -Bold))
$y += 30
$form.Controls.Add((New-UiLabel "接口地址（OpenAI 兼容，到 /v1 为止）" 22 $y 400 18 8 $Muted))
$y += 22
$tUrl = New-UiBox 22 $y 612 28
$tUrl.Text = if ($textCfgObj -and $textCfgObj.base_url) { $textCfgObj.base_url } else { "https://api.deepseek.com/v1" }
$form.Controls.Add($tUrl)
$y += 38
$form.Controls.Add((New-UiLabel "模型名" 22 $y 200 18 8 $Muted))
$tModel = New-UiBox 22 ($y + 20) 300 28
$tModel.Text = if ($textCfgObj -and $textCfgObj.model) { $textCfgObj.model } else { "deepseek-chat" }
$form.Controls.Add($tModel)

$textKeyHint = Get-Hint (Get-Key ($(if ($textCfgObj) { $textCfgObj.api_key_enc } else { "" })))
$lblTextKey = New-UiLabel "Key（$textKeyHint）—— 留空不修改" 340 ($y + 20) 300 28 8 $Muted
$form.Controls.Add($lblTextKey)
$tKey = New-UiBox 22 ($y + 54) 612 28 -Password
$form.Controls.Add($tKey)
$y += 92

# ── 图片模型 ──
$form.Controls.Add((New-UiLabel "② 图片模型（生图）" 22 $y 400 22 10 $Accent -Bold))
$y += 30
$form.Controls.Add((New-UiLabel "接口地址（OpenAI 兼容 /v1/images/generations）" 22 $y 460 18 8 $Muted))
$y += 22
$iUrl = New-UiBox 22 $y 612 28
$iUrl.Text = if ($imageCfgObj -and $imageCfgObj.base_url) { $imageCfgObj.base_url } else { "" }
$form.Controls.Add($iUrl)
$y += 38
$form.Controls.Add((New-UiLabel "模型名" 22 $y 200 18 8 $Muted))
$iModel = New-UiBox 22 ($y + 20) 300 28
$iModel.Text = if ($imageCfgObj -and $imageCfgObj.model) { $imageCfgObj.model } else { "" }
$form.Controls.Add($iModel)

$imageKeyHint = Get-Hint (Get-Key ($(if ($imageCfgObj) { $imageCfgObj.key_enc } else { "" })))
$lblImageKey = New-UiLabel "Key（$imageKeyHint）—— 留空不修改" 340 ($y + 20) 300 28 8 $Muted
$form.Controls.Add($lblImageKey)

$iKey = New-UiBox 22 ($y + 54) 460 28 -Password
$form.Controls.Add($iKey)

$iSize = New-UiBox 492 ($y + 54) 142 28
$iSize.Text = if ($imageCfgObj -and $imageCfgObj.size) { $imageCfgObj.size } else { "1024x576" }
$form.Controls.Add($iSize)
$form.Controls.Add((New-UiLabel "尺寸" 492 ($y + 84) 142 16 8 $Muted))
$y += 116

$form.Controls.Add((New-UiLabel "留空图片接口 = 用免费的 pollinations flux 兜底（有 45 秒/张限制）" 22 $y 600 18 8 $Muted))
$y += 30

# ── 按钮 ──
$btnSave  = New-UiButton "保存全部" 22 $y 160 40 -Primary
$btnTestT = New-UiButton "测试文本" 194 $y 120 40
$btnTestI = New-UiButton "测试生图" 326 $y 120 40
$btnClose = New-UiButton "关闭" 514 $y 120 40
$form.Controls.AddRange(@($btnSave, $btnTestT, $btnTestI, $btnClose))
$y += 52

$status = New-Object System.Windows.Forms.Label
$status.Location = New-Object System.Drawing.Point(22, $y)
$status.Size = New-Object System.Drawing.Size(612, 60)
$status.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$status.ForeColor = $Muted; $status.BackColor = $LogBg
$status.Text = "就绪"
$form.Controls.Add($status)

# ── 逻辑 ──
function Get-TextKey { if ($textCfgObj -and $textCfgObj.api_key_enc) { return (Get-Key $textCfgObj.api_key_enc) } return "" }
function Get-ImageKey { if ($imageCfgObj -and $imageCfgObj.key_enc) { return (Get-Key $imageCfgObj.key_enc) } return "" }

$btnSave.Add_Click({
    try {
        # 文本模型
        $k = $tKey.Text.Trim()
        $enc = if ($k) { Protect-Key $k } elseif ($textCfgObj -and $textCfgObj.api_key_enc) { $textCfgObj.api_key_enc } else { "" }
        $obj = [ordered]@{ base_url = $tUrl.Text.Trim(); model = $tModel.Text.Trim(); api_key_enc = $enc }
        [System.IO.File]::WriteAllText($TextCfg, ($obj | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))

        # 图片模型
        $k2 = $iKey.Text.Trim()
        $enc2 = if ($k2) { Protect-Key $k2 } elseif ($imageCfgObj -and $imageCfgObj.key_enc) { $imageCfgObj.key_enc } else { "" }
        $obj2 = [ordered]@{
            _说明    = "填了 base_url/model/key 就走你的图片接口；留空用 pollinations 兜底"
            base_url = $iUrl.Text.Trim()
            model    = $iModel.Text.Trim()
            key_enc  = $enc2
            size     = $iSize.Text.Trim()
        }
        [System.IO.File]::WriteAllText($ImageCfg, ($obj2 | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))

        $status.ForeColor = $Accent
        $status.Text = "已保存。文本模型：$($tModel.Text.Trim())`r`n图片模型：$(if ($iUrl.Text.Trim()) { $iModel.Text.Trim() } else { '未配置（走免费兜底）' })"
    } catch {
        $status.ForeColor = $Danger
        $status.Text = "保存失败：" + $_.Exception.Message
    }
})

$btnTestT.Add_Click({
    $status.ForeColor = $Muted
    $status.Text = "正在测试文本模型…"
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $url = $tUrl.Text.Trim().TrimEnd('/')
        if ($url -notmatch '/chat/completions$') { $url = "$url/chat/completions" }
        $key = if ($tKey.Text.Trim()) { $tKey.Text.Trim() } else { Get-TextKey }
        if (-not $key) { throw "还没有填 Key" }
        $body = @{ model = $tModel.Text.Trim(); messages = @(@{ role = "user"; content = "回复两个字：可用" }); max_tokens = 12 } | ConvertTo-Json -Depth 6 -Compress
        $r = Invoke-WebRequest -Uri $url -Method Post -Headers @{ Authorization = "Bearer $key" } -ContentType "application/json; charset=utf-8" -Body ([System.Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 40 -UseBasicParsing
        $ms = New-Object System.IO.MemoryStream
        $r.RawContentStream.Position = 0; $r.RawContentStream.CopyTo($ms)
        $txt = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
        $o = $txt | ConvertFrom-Json
        $status.ForeColor = $Accent
        $status.Text = "文本模型可用：" + $o.choices[0].message.content
    } catch {
        $status.ForeColor = $Danger
        $status.Text = "文本模型失败：" + $_.Exception.Message
    }
})

$btnTestI.Add_Click({
    $status.ForeColor = $Muted
    $status.Text = "正在测试生图…（可能要 10-60 秒）"
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $tmp = Join-Path $env:TEMP ("imgtest-" + (Get-Date -Format "HHmmss") + ".png")
        $engine = & powershell -NoProfile -ExecutionPolicy Bypass -File $GenPs1 -Prompt "a single red apple on a wooden table, soft light" -OutFile $tmp -Width 512 -Height 512 2>&1
        if (-not (Test-Path $tmp)) { throw "没有生成出图片：$($engine -join ' ')" }
        $kb = [math]::Round((Get-Item $tmp).Length / 1KB, 1)
        $status.ForeColor = $Accent
        $status.Text = "生图可用（引擎：$engine，$kb KB）`r`n临时文件：$tmp"
        Start-Process $tmp
    } catch {
        $status.ForeColor = $Danger
        $status.Text = "生图失败：" + $_.Exception.Message
    }
})

$btnClose.Add_Click({ $form.Close() })

$form.Opacity = 0
$script:fadeTimer = New-Object System.Windows.Forms.Timer
$script:fadeTimer.Interval = 16
$script:fadeTimer.Add_Tick({
    try {
        if ($form.Opacity -lt 0.99) { $form.Opacity = [Math]::Min(1.0, $form.Opacity + 0.14) }
        else { $form.Opacity = 1.0; $script:fadeTimer.Stop() }
    } catch { try { $script:fadeTimer.Stop() } catch {} }
})
$form.Add_Shown({
    Set-DpiScale $form
    $form.Activate()
    $script:fadeTimer.Start()
})
[void]$form.ShowDialog()