Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Security
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$ErrorActionPreference = "Stop"
# ── 高分屏：声明 DPI 感知 + 按真实 DPI 等比缩放 ──

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Root         = Split-Path -Parent $MyInvocation.MyCommand.Path

. (Join-Path $Root "lib.ps1")
Enable-DpiAware
$AiScript     = Join-Path $Root "ai.ps1"
$LayoutScript = Join-Path $Root "layout.ps1"
$ConfigPath   = Join-Path $Root "ai-config.json"

function Col([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }

$Bg      = Col "#1B1E24"
$PanelBg = Col "#23262D"
$LogBg   = Col "#14161A"
$Fg      = Col "#E6E8EB"
$Muted   = Col "#828A96"
$Accent  = Col "#07C160"
$Danger  = Col "#E05A4E"
$Line    = Col "#3A3F49"

$script:styleIndex  = 0
$script:lengthIndex = 1
$styleNames   = @('干货', '故事', '观点')
$lengthNames  = @('800', '1500', '2500')
$lengthValues = @(800, 1500, 2500)

function New-UiLabel {
    param([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H,
          [double]$Size = 9, [System.Drawing.Color]$Color = $Fg, [switch]$Bold)
    $style = if ($Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    $l = New-Object System.Windows.Forms.Label
    $l.Text      = $Text
    $l.Location  = New-Object System.Drawing.Point($X, $Y)
    $l.Size      = New-Object System.Drawing.Size($W, $H)
    $l.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", $Size, $style)
    $l.ForeColor = $Color
    $l.BackColor = [System.Drawing.Color]::Transparent
    return $l
}

function New-Chip([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Location  = New-Object System.Drawing.Point($X, $Y)
    $p.Size      = New-Object System.Drawing.Size($W, $H)
    $p.BackColor = $PanelBg
    $p.Cursor    = "Hand"
    $p.Add_Paint({
        param($s, $e)
        $pen = New-Object System.Drawing.Pen($Line, 1)
        $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - 1, $s.Height - 1)
        $pen.Dispose()
    })
    $l = New-Object System.Windows.Forms.Label
    $l.Text      = $Text
    $l.Dock      = "Fill"
    $l.TextAlign = "MiddleCenter"
    $l.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", 10)
    $l.BackColor = [System.Drawing.Color]::Transparent
    $l.ForeColor = $Muted
    $l.Cursor    = "Hand"
    $p.Controls.Add($l)
    return , @($p, $l)
}

function Set-Chip([array]$chips, [int]$index) {
    for ($i = 0; $i -lt $chips.Count; $i++) {
        $panel = $chips[$i][0]
        $label = $chips[$i][1]
        if ($i -eq $index) {
            $panel.BackColor = $Accent
            $label.ForeColor = [System.Drawing.Color]::White
            $label.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
        } else {
            $panel.BackColor = $PanelBg
            $label.ForeColor = $Muted
            $label.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Regular)
        }
        $panel.Invalidate()
    }
}

function Read-AiConfig {
    if (-not (Test-Path $ConfigPath)) { return $null }
    try { return (Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Get-SavedKey {
    $c = Read-AiConfig
    if (-not $c -or -not $c.api_key_enc) { return "" }
    try {
        $enc = [Convert]::FromBase64String($c.api_key_enc)
        $plain = [System.Security.Cryptography.ProtectedData]::Unprotect(
            $enc, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        return [System.Text.Encoding]::UTF8.GetString($plain)
    } catch { return "" }
}

function Get-KeyHint {
    $k = Get-SavedKey
    if (-not $k) { return "" }
    if ($k.Length -gt 10) { return $k.Substring(0, 5) + "…" + $k.Substring($k.Length - 4) }
    return "已保存"
}

function Get-StatusText {
    $c = Read-AiConfig
    if (-not $c) { return "未配置 —— 点右边「API 设置」" }
    if (-not (Get-SavedKey)) { return "API Key 读不出来 —— 点右边「API 设置」重填" }
    return "已配置  ·  $($c.model)  ·  $($c.base_url)"
}

function Test-Ready {
    $c = Read-AiConfig
    return ($c -and $c.base_url -and $c.model -and (Get-SavedKey))
}

# 读响应体：接口不带 charset 时按 UTF-8 解，否则中文会变乱码
function Read-Utf8Body($Response) {
    $ms = New-Object System.IO.MemoryStream
    $Response.RawContentStream.Position = 0
    $Response.RawContentStream.CopyTo($ms)
    return [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
}

# 最小连通性测试
function Test-ApiCall([string]$Url, [string]$Model, [string]$Key) {
    $uri = $Url.TrimEnd('/')
    if ($uri -notmatch '/chat/completions$') { $uri = "$uri/chat/completions" }
    $body = @{
        model      = $Model
        messages   = @(@{ role = "user"; content = "hi" })
        max_tokens = 4
        stream     = $false
    } | ConvertTo-Json -Depth 6 -Compress
    $r = Invoke-WebRequest -Uri $uri -Method Post `
        -Headers @{ Authorization = "Bearer $Key" } `
        -ContentType "application/json; charset=utf-8" `
        -Body ([System.Text.Encoding]::UTF8.GetBytes($body)) `
        -TimeoutSec 30 -UseBasicParsing
    $txt = Read-Utf8Body $r
    $obj = $txt | ConvertFrom-Json
    if (-not $obj.choices) { throw "返回里没有 choices：$txt" }
    return $obj.choices[0].message.content
}

# ── 主窗体 ──
# 无控制台启动另一个脚本：CreateNoWindow 不会先弹出黑框
$form = New-Object System.Windows.Forms.Form
$form.Text            = "AI 写一篇"
$form.ClientSize      = New-Object System.Drawing.Size(580, 528)
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox     = $false
$form.StartPosition   = "CenterScreen"
$form.BackColor       = $Bg
$form.ForeColor       = $Fg
$form.Font            = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$icoPath = Join-Path $Root "icon.ico"
if (Test-Path $icoPath) { try { $form.Icon = New-Object System.Drawing.Icon($icoPath) } catch {} }

$form.Controls.Add((New-UiLabel "AI 写一篇" 24 16 300 30 17 $Fg -Bold))
$form.Controls.Add((New-UiLabel "一句话 → 成稿 → 排版。只把选题发给模型，稿子在本地生成。" 26 48 460 20 9 $Muted))

$statusLabel = New-UiLabel (Get-StatusText) 24 78 430 22 9 $Muted
if (Test-Ready) { $statusLabel.ForeColor = $Accent }
$form.Controls.Add($statusLabel)

$btnSettings = New-Object System.Windows.Forms.Button
$btnSettings.Text      = "API 设置"
$btnSettings.Location  = New-Object System.Drawing.Point(476, 74)
$btnSettings.Size      = New-Object System.Drawing.Size(80, 28)
$btnSettings.FlatStyle = "Flat"
$btnSettings.FlatAppearance.BorderColor = $Line
$btnSettings.FlatAppearance.BorderSize  = 1
$btnSettings.BackColor = $PanelBg
$btnSettings.ForeColor = $Fg
$btnSettings.Cursor    = "Hand"
$form.Controls.Add($btnSettings)

$form.Controls.Add((New-UiLabel "一句话说清这篇要写什么" 24 116 400 20 9 $Muted))

$txtPrompt = New-Object System.Windows.Forms.TextBox
$txtPrompt.Multiline   = $true
$txtPrompt.ScrollBars  = "Vertical"
$txtPrompt.BackColor   = $LogBg
$txtPrompt.ForeColor   = $Fg
$txtPrompt.BorderStyle = "FixedSingle"
$txtPrompt.Font        = New-Object System.Drawing.Font("Microsoft YaHei UI", 10)
$txtPrompt.Location    = New-Object System.Drawing.Point(24, 138)
$txtPrompt.Size        = New-Object System.Drawing.Size(532, 78)
$form.Controls.Add($txtPrompt)

$form.Controls.Add((New-UiLabel "例如：给刚工作三年的人讲讲，为什么存钱比涨薪更重要" 26 220 500 18 8 $Muted))

$form.Controls.Add((New-UiLabel "文体" 24 248 46 22 9 $Muted))
$styleChips = @()
for ($i = 0; $i -lt 3; $i++) {
    $chip = New-Chip $styleNames[$i] (76 + $i * 172) 244 164 30
    $chip[0].Tag = $i
    $styleChips += , $chip
    $form.Controls.Add($chip[0])
}

$form.Controls.Add((New-UiLabel "字数" 24 286 46 22 9 $Muted))
$lengthChips = @()
for ($i = 0; $i -lt 3; $i++) {
    $chip = New-Chip $lengthNames[$i] (76 + $i * 172) 282 164 30
    $chip[0].Tag = $i
    $lengthChips += , $chip
    $form.Controls.Add($chip[0])
}

$onStyleClick = {
    param($s, $e)
    $idx = if ($s -is [System.Windows.Forms.Panel]) { [int]$s.Tag } else { [int]$s.Parent.Tag }
    $script:styleIndex = $idx
    Set-Chip $styleChips $idx
}
$onLengthClick = {
    param($s, $e)
    $idx = if ($s -is [System.Windows.Forms.Panel]) { [int]$s.Tag } else { [int]$s.Parent.Tag }
    $script:lengthIndex = $idx
    Set-Chip $lengthChips $idx
}
foreach ($c in $styleChips)  { $c[0].Add_Click($onStyleClick);  $c[1].Add_Click($onStyleClick) }
foreach ($c in $lengthChips) { $c[0].Add_Click($onLengthClick); $c[1].Add_Click($onLengthClick) }
Set-Chip $styleChips 0
Set-Chip $lengthChips 1

$btnGen = New-Object System.Windows.Forms.Button
$btnGen.Text      = "生 成 并 排 版"
$btnGen.Location  = New-Object System.Drawing.Point(24, 330)
$btnGen.Size      = New-Object System.Drawing.Size(532, 50)
$btnGen.FlatStyle = "Flat"
$btnGen.FlatAppearance.BorderSize = 0
$btnGen.BackColor = $Accent
$btnGen.ForeColor = [System.Drawing.Color]::White
$btnGen.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", 14, [System.Drawing.FontStyle]::Bold)
$btnGen.Cursor    = "Hand"
$form.Controls.Add($btnGen)

$log = New-Object System.Windows.Forms.TextBox
$log.Multiline   = $true
$log.ReadOnly    = $true
$log.ScrollBars  = "Vertical"
$log.WordWrap    = $true
$log.BackColor   = $LogBg
$log.ForeColor   = (Col "#A7AEB8")
$log.BorderStyle = "None"
$log.Font        = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$log.Location    = New-Object System.Drawing.Point(24, 392)
$log.Size        = New-Object System.Drawing.Size(532, 112)
$log.Text        = "填一句话，点下面的按钮。`r`n`r`n第一次用请先点右上角「API 设置」填接口地址、模型和 Key。"
$form.Controls.Add($log)

# ── API 设置 ──
function Show-ApiSettings {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text            = "API 设置"
    $dlg.ClientSize      = New-Object System.Drawing.Size(520, 336)
    $dlg.FormBorderStyle = "FixedDialog"
    $dlg.MaximizeBox     = $false
    $dlg.MinimizeBox     = $false
    $dlg.StartPosition   = "CenterParent"
    $dlg.BackColor       = $Bg
    $dlg.ForeColor       = $Fg
    $dlg.Font            = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)

    $c = Read-AiConfig

    $dlg.Controls.Add((New-UiLabel "接口地址（OpenAI 兼容，写到 /v1 为止）" 24 18 460 20 9 $Muted))
    $tUrl = New-Object System.Windows.Forms.TextBox
    $tUrl.Location  = New-Object System.Drawing.Point(24, 40)
    $tUrl.Size      = New-Object System.Drawing.Size(472, 26)
    $tUrl.BackColor = $LogBg; $tUrl.ForeColor = $Fg; $tUrl.BorderStyle = "FixedSingle"
    $tUrl.Text = if ($c -and $c.base_url) { $c.base_url } else { "https://api.deepseek.com/v1" }
    $dlg.Controls.Add($tUrl)

    $dlg.Controls.Add((New-UiLabel "模型名" 24 82 460 20 9 $Muted))
    $tModel = New-Object System.Windows.Forms.TextBox
    $tModel.Location  = New-Object System.Drawing.Point(24, 104)
    $tModel.Size      = New-Object System.Drawing.Size(472, 26)
    $tModel.BackColor = $LogBg; $tModel.ForeColor = $Fg; $tModel.BorderStyle = "FixedSingle"
    $tModel.Text = if ($c -and $c.model) { $c.model } else { "deepseek-chat" }
    $dlg.Controls.Add($tModel)

    $hint = Get-KeyHint
    $keyLabel = if ($hint) { "API Key（当前已保存：$hint —— 留空表示不修改）" } else { "API Key（第一次配置必填）" }
    $dlg.Controls.Add((New-UiLabel $keyLabel 24 146 472 20 9 $Muted))

    $tKey = New-Object System.Windows.Forms.TextBox
    $tKey.Location  = New-Object System.Drawing.Point(24, 168)
    $tKey.Size      = New-Object System.Drawing.Size(472, 26)
    $tKey.BackColor = $LogBg; $tKey.ForeColor = $Fg; $tKey.BorderStyle = "FixedSingle"
    $tKey.UseSystemPasswordChar = $true
    $dlg.Controls.Add($tKey)

    $dlg.Controls.Add((New-UiLabel "Key 用 Windows 凭据加密后存在本机，换电脑或换用户要重填。" 24 206 472 20 8 $Muted))

    $errLabel = New-UiLabel "" 24 232 472 20 9 $Danger
    $dlg.Controls.Add($errLabel)

    $btnTest = New-Object System.Windows.Forms.Button
    $btnTest.Text      = "测试连接"
    $btnTest.Location  = New-Object System.Drawing.Point(196, 272)
    $btnTest.Size      = New-Object System.Drawing.Size(96, 34)
    $btnTest.FlatStyle = "Flat"
    $btnTest.FlatAppearance.BorderColor = $Line
    $btnTest.FlatAppearance.BorderSize  = 1
    $btnTest.BackColor = $PanelBg
    $btnTest.ForeColor = $Fg
    $btnTest.Cursor    = "Hand"
    $dlg.Controls.Add($btnTest)

    $btnSave = New-Object System.Windows.Forms.Button
    $btnSave.Text      = "保存"
    $btnSave.Location  = New-Object System.Drawing.Point(304, 272)
    $btnSave.Size      = New-Object System.Drawing.Size(92, 34)
    $btnSave.FlatStyle = "Flat"
    $btnSave.FlatAppearance.BorderSize = 0
    $btnSave.BackColor = $Accent
    $btnSave.ForeColor = [System.Drawing.Color]::White
    $btnSave.Cursor    = "Hand"
    $dlg.Controls.Add($btnSave)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text      = "取消"
    $btnCancel.Location  = New-Object System.Drawing.Point(404, 272)
    $btnCancel.Size      = New-Object System.Drawing.Size(92, 34)
    $btnCancel.FlatStyle = "Flat"
    $btnCancel.FlatAppearance.BorderColor = $Line
    $btnCancel.FlatAppearance.BorderSize  = 1
    $btnCancel.BackColor = $PanelBg
    $btnCancel.ForeColor = $Fg
    $btnCancel.Cursor    = "Hand"
    $dlg.Controls.Add($btnCancel)

    $btnTest.Add_Click({
        $url   = $tUrl.Text.Trim()
        $model = $tModel.Text.Trim()
        $key   = if ($tKey.Text.Trim()) { $tKey.Text.Trim() } else { Get-SavedKey }
        if (-not $url -or -not $model) { $errLabel.ForeColor = $Danger; $errLabel.Text = "地址和模型名都要填"; return }
        if (-not $key) { $errLabel.ForeColor = $Danger; $errLabel.Text = "还没有 Key，先填一个"; return }

        $errLabel.ForeColor = $Muted
        $errLabel.Text = "正在连接…"
        $dlg.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $reply = Test-ApiCall $url $model $key
            $errLabel.ForeColor = $Accent
            $errLabel.Text = "连接成功，模型回了：" + $reply
        } catch {
            $errLabel.ForeColor = $Danger
            $msg = $_.Exception.Message
            try {
                if ($_.Exception.Response) {
                    $sr = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream(), [System.Text.Encoding]::UTF8)
                    $body = $sr.ReadToEnd(); $sr.Dispose()
                    if ($body) { $msg = $body }
                }
            } catch {}
            $errLabel.Text = "失败：" + $msg
        } finally {
            $dlg.Cursor = [System.Windows.Forms.Cursors]::Default
        }
    })

    $btnSave.Add_Click({
        $url   = $tUrl.Text.Trim()
        $model = $tModel.Text.Trim()
        $key   = $tKey.Text.Trim()

        if ([string]::IsNullOrWhiteSpace($url))   { $errLabel.ForeColor = $Danger; $errLabel.Text = "接口地址不能为空"; return }
        if ([string]::IsNullOrWhiteSpace($model)) { $errLabel.ForeColor = $Danger; $errLabel.Text = "模型名不能为空"; return }

        $encB64 = $null
        if ($key) {
            try {
                $enc = [System.Security.Cryptography.ProtectedData]::Protect(
                    [System.Text.Encoding]::UTF8.GetBytes($key), $null,
                    [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
                $encB64 = [Convert]::ToBase64String($enc)
            } catch {
                $errLabel.ForeColor = $Danger
                $errLabel.Text = "加密失败：" + $_.Exception.Message
                return
            }
        } elseif ($c -and $c.api_key_enc) {
            $encB64 = $c.api_key_enc
        }

        if (-not $encB64) { $errLabel.ForeColor = $Danger; $errLabel.Text = "第一次配置必须填 API Key"; return }

        $obj = [ordered]@{ base_url = $url; model = $model; api_key_enc = $encB64 }
        try {
            [System.IO.File]::WriteAllText($ConfigPath, ($obj | ConvertTo-Json),
                (New-Object System.Text.UTF8Encoding($false)))
        } catch {
            $errLabel.ForeColor = $Danger
            $errLabel.Text = "写入失败：" + $_.Exception.Message
            return
        }
        $statusLabel.Text = Get-StatusText
        $statusLabel.ForeColor = if (Test-Ready) { $Accent } else { $Muted }
        $dlg.Close()
    })

    $btnCancel.Add_Click({ $dlg.Close() })
    [void]$dlg.ShowDialog($form)
}

$btnSettings.Add_Click({
    $s = Join-Path $Root "API设置.ps1"
    if (Test-Path $s) { Start-Hidden $s | Out-Null }
    $statusLabel.Text = "已打开 API 设置页，填好后回来"
})

# ── 生成流程 ──
function Run-Child {
    param(
        [string]$Exe,
        [string]$ArgLine,
        [int]$TimeoutSec,
        [string]$LogPrefix = ""
    )
    $sp = @{ FilePath = $Exe; ArgumentList = $ArgLine; PassThru = $true; WindowStyle = "Hidden" }
    if ($LogPrefix) {
        $sp.RedirectStandardOutput = "$LogPrefix.stdout.txt"
        $sp.RedirectStandardError  = "$LogPrefix.stderr.txt"
    }
    $proc = Start-Process @sp
    $t0 = Get-Date
    $timedOut = $false
    while (-not $proc.HasExited) {
        if (((Get-Date) - $t0).TotalSeconds -gt $TimeoutSec) {
            try { $proc.Kill() } catch {}
            $timedOut = $true
            break
        }
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 120
    }
    if ($timedOut) { return $false }
    try { $proc.WaitForExit() } catch {}
    try { $proc.Refresh() } catch {}
    $code = $null
    try { $code = $proc.ExitCode } catch {}
    if ($null -ne $code) { return ($code -eq 0) }
    return $true   # 进程正常结束但拿不到退出码，以产物文件为准
}
$btnGen.Add_Click({
    if (-not (Test-Ready)) {
        $log.ForeColor = $Danger
        $log.Text = "还没有配置好 API，先点右上角「API 设置」。"
        Show-ApiSettings
        return
    }

    $topic = $txtPrompt.Text.Trim()
    if ($topic.Length -lt 4) {
        [System.Windows.Forms.MessageBox]::Show("先用一句话说清要写什么。", "选题太短")
        return
    }

    $style  = $styleNames[$script:styleIndex]
    $length = $lengthValues[$script:lengthIndex]

    $dir = Join-Path $Root ("AI文章-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $dir "prompt.txt"), $topic, (New-Object System.Text.UTF8Encoding($false)))

    $btnGen.Enabled = $false
    $btnGen.Text    = "生 成 中 …"
    $log.ForeColor  = (Col "#A7AEB8")
    $log.Text       = "正在让模型写稿…`r`n选题：$topic`r`n文体：$style · 目标 $length 字`r`n`r`n生成一篇大约需要 20-60 秒，别关窗口。"
    [System.Windows.Forms.Application]::DoEvents()

    $aiArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$AiScript`" -PromptFile `"$(Join-Path $dir 'prompt.txt')`" -OutDir `"$dir`" -Style `"$style`" -Length $length"
    $ok = Run-Child -Exe "powershell" -ArgLine $aiArgs -TimeoutSec 300 -LogPrefix (Join-Path $dir "ai")

    $mdPath = Join-Path $dir "article.md"
    if (-not (Test-Path $mdPath)) {
        $btnGen.Enabled = $true
        $btnGen.Text    = "生 成 并 排 版"
        $log.ForeColor  = $Danger
        $errFile = Join-Path $dir "_error.txt"
        $msg = ""
        if (Test-Path $errFile) {
            $msg = Get-Content $errFile -Raw -Encoding UTF8
        } else {
            $errLog = Join-Path $dir "ai.stderr.txt"
            if (Test-Path $errLog) {
                $s = Get-Content $errLog -Raw -Encoding UTF8
                if ($s -and $s.Trim()) { $msg = "脚本报错：`r`n$s" }
            }
            if (-not $msg) { $msg = "没有拿到结果，可能是超时、网络中断，或者子进程没起来。" }
        }
        $log.Text = "生成失败`r`n`r`n$msg`r`n`r`n草稿目录：$dir"
        return
    }

    $mdText = Get-Content $mdPath -Raw -Encoding UTF8
    $title = "（无标题）"
    $m = [regex]::Match($mdText, '(?m)^#\s+(.+?)\s*$')
    if ($m.Success) { $title = $m.Groups[1].Value.Trim() }

    $btnGen.Text = "排 版 中 …"
    $log.Text = "稿子写好了：$title`r`n正在排版…"
    [System.Windows.Forms.Application]::DoEvents()

    $ok2 = Run-Child -Exe "powershell" -ArgLine "-NoProfile -ExecutionPolicy Bypass -File `"$LayoutScript`" -Article `"$dir`" -NoOpen" -TimeoutSec 120 -LogPrefix (Join-Path $dir "layout")

    $preview = Get-PreviewPath $dir
    $btnGen.Enabled = $true
    $btnGen.Text    = "生 成 并 排 版"

    if (Test-Path $preview) {
        $log.ForeColor = (Col "#8FD9A8")
        $chars = ($mdText -replace '\s', '').Length
        $log.Text = "完成`r`n`r`n标题：$title`r`n约 $chars 字`r`n`r`n目录：$dir`r`n已生成 article.md 和排版文件（按「标题 · 主题」命名）`r`n`r`n浏览器已打开预览，点「复制全文」→ 后台正文区 Ctrl+V"
        Start-Process $preview
    } else {
        $log.ForeColor = $Danger
        $log.Text = "稿子生成了，但排版失败。`r`n目录：$dir`r`n可以回主启动器手动排这篇。"
    }
})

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
