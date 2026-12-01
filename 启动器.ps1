Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# 声明 DPI 感知：否则 Windows 会把窗口当位图拉伸，高分屏上字会发虚

# 高分屏下按真实 DPI 等比放大窗口与控件（放在 ShowDialog 之前调用）

[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$ErrorActionPreference = "Stop"

$Root         = Split-Path -Parent $MyInvocation.MyCommand.Path

. (Join-Path $Root "lib.ps1")
Enable-DpiAware
$LayoutScript = Join-Path $Root "layout.ps1"

function Col([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }

$Bg      = Col "#1B1E24"
$PanelBg = Col "#23262D"
$LogBg   = Col "#14161A"
$Fg      = Col "#E6E8EB"
$Muted   = Col "#828A96"
$Accent  = Col "#07C160"
$Danger  = Col "#E05A4E"
$Line    = Col "#3A3F49"

$themes = [ordered]@{
    '亲和' = @('黛紫', '松绿', '靛蓝')
    '资讯' = @('墨绿', '绛红', '藏青')
    '书卷' = @('朱砂', '黛蓝', '苍绿')
    '杂志' = @('石青', '驼褐', '铁锈')
}
$themeNames = @($themes.Keys)

$script:selectedPath = $null
$script:lastPreview  = $null
$script:lastDir      = $null
$script:themeIndex   = 0
$script:schemeIndex  = 0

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

function New-UiButton([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text      = $Text
    $b.Location  = New-Object System.Drawing.Point($X, $Y)
    $b.Size      = New-Object System.Drawing.Size($W, $H)
    $b.FlatStyle = "Flat"
    $b.FlatAppearance.BorderColor = $Line
    $b.FlatAppearance.BorderSize  = 1
    $b.BackColor = $PanelBg
    $b.ForeColor = $Fg
    $b.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    $b.Cursor    = "Hand"
    $b.FlatAppearance.MouseOverBackColor = (Col "#2C323A")
    $b.FlatAppearance.MouseDownBackColor = (Col "#39404A")
    return $b
}

# ── 窗体 ──
# 无控制台启动另一个脚本：CreateNoWindow 不会先弹出黑框
$form = New-Object System.Windows.Forms.Form
$form.Text            = "公众号排版"
$form.ClientSize      = New-Object System.Drawing.Size(600, 540)
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox     = $false
$form.StartPosition   = "CenterScreen"
$form.BackColor       = $Bg
$form.ForeColor       = $Fg
$form.Font            = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$form.AllowDrop       = $true
$icoPath = Join-Path $Root "icon.ico"
if (Test-Path $icoPath) { try { $form.Icon = New-Object System.Drawing.Icon($icoPath) } catch {} }

$form.Controls.Add((New-UiLabel "公众号排版" 24 16 400 30 17 $Fg -Bold))
$form.Controls.Add((New-UiLabel "纯本地运行 · 不联网 · 无需任何密钥" 26 48 400 20 9 $Muted))

$btnApiCfg = New-Object System.Windows.Forms.Button
$btnApiCfg.Text      = "API 设置"
$btnApiCfg.Location  = New-Object System.Drawing.Point(492, 16)
$btnApiCfg.Size      = New-Object System.Drawing.Size(84, 28)
$btnApiCfg.FlatStyle = "Flat"
$btnApiCfg.FlatAppearance.BorderColor = $Line
$btnApiCfg.FlatAppearance.BorderSize  = 1
$btnApiCfg.BackColor = $PanelBg
$btnApiCfg.ForeColor = $Fg
$btnApiCfg.Cursor    = "Hand"
$btnApiCfg.Add_Click({
    $s = Join-Path $Root "API设置.ps1"
    if (Test-Path $s) { Start-Hidden $s | Out-Null }
})
$form.Controls.Add($btnApiCfg)

# ── 拖放区 ──
$drop = New-Object System.Windows.Forms.Panel
$drop.Location  = New-Object System.Drawing.Point(24, 80)
$drop.Size      = New-Object System.Drawing.Size(552, 92)
$drop.BackColor = $PanelBg
$drop.AllowDrop = $true
$drop.Cursor    = "Hand"
$drop.Add_Paint({
    param($s, $e)
    $pen = New-Object System.Drawing.Pen($Line, 1)
    $pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
    $e.Graphics.DrawRectangle($pen, 1, 1, $s.Width - 2, $s.Height - 2)
    $pen.Dispose()
})

$dropText = New-Object System.Windows.Forms.Label
$dropText.Text      = "把 article.md 或稿件文件夹拖到这里`r`n或者点一下选择文件"
$dropText.Dock      = "Fill"
$dropText.TextAlign = "MiddleCenter"
$dropText.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", 10)
$dropText.ForeColor = $Muted
$dropText.BackColor = [System.Drawing.Color]::Transparent
$dropText.Cursor    = "Hand"
$drop.Controls.Add($dropText)
$form.Controls.Add($drop)

$pathLabel = New-UiLabel "尚未选择稿件" 24 182 552 22 9 $Muted
$form.Controls.Add($pathLabel)

# ── 选项块 ──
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

function Set-Chip([array]$chips, [int]$index, [array]$texts = $null) {
    for ($i = 0; $i -lt $chips.Count; $i++) {
        $panel = $chips[$i][0]
        $label = $chips[$i][1]
        if ($texts) { $label.Text = $texts[$i] }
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

$form.Controls.Add((New-UiLabel "模版" 24 212 46 24 9 $Muted))
$themeChips = @()
for ($i = 0; $i -lt 4; $i++) {
    $chip = New-Chip $themeNames[$i] (76 + $i * 127) 206 119 32
    $chip[0].Tag = $i
    $themeChips += , $chip
    $form.Controls.Add($chip[0])
}

$form.Controls.Add((New-UiLabel "配色" 24 256 46 24 9 $Muted))
$schemeChips = @()
for ($i = 0; $i -lt 3; $i++) {
    $chip = New-Chip "" (76 + $i * 169) 250 161 32
    $chip[0].Tag = $i
    $schemeChips += , $chip
    $form.Controls.Add($chip[0])
}

$onThemeClick = {
    param($s, $e)
    $idx = if ($s -is [System.Windows.Forms.Panel]) { [int]$s.Tag } else { [int]$s.Parent.Tag }
    $script:themeIndex = $idx
    Set-Chip $themeChips $idx
    Set-Chip $schemeChips 0 @($themes[$themeNames[$idx]])
    $script:schemeIndex = 0
}
$onSchemeClick = {
    param($s, $e)
    $idx = if ($s -is [System.Windows.Forms.Panel]) { [int]$s.Tag } else { [int]$s.Parent.Tag }
    $script:schemeIndex = $idx
    Set-Chip $schemeChips $idx
}

foreach ($c in $themeChips) {
    $c[0].Add_Click($onThemeClick)
    $c[1].Add_Click($onThemeClick)
}
foreach ($c in $schemeChips) {
    $c[0].Add_Click($onSchemeClick)
    $c[1].Add_Click($onSchemeClick)
}

Set-Chip $themeChips 0
Set-Chip $schemeChips 0 @($themes[$themeNames[0]])

# ── 开始按钮 ──
$btnRun = New-Object System.Windows.Forms.Button
$btnRun.Text      = "开 始 排 版"
$btnRun.Location  = New-Object System.Drawing.Point(24, 300)
$btnRun.Size      = New-Object System.Drawing.Size(300, 52)
$btnRun.FlatStyle = "Flat"
$btnRun.FlatAppearance.BorderSize = 0
$btnRun.BackColor = $Accent
$btnRun.ForeColor = [System.Drawing.Color]::White
$btnRun.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", 14, [System.Drawing.FontStyle]::Bold)
$btnRun.Cursor    = "Hand"
$btnRun.Add_MouseEnter({ if ($btnRun.Enabled) { $btnRun.BackColor = (Col "#09D96C") } })
$btnRun.Add_MouseLeave({ $btnRun.BackColor = $Accent })
$form.Controls.Add($btnRun)

$btnAILayout = New-Object System.Windows.Forms.Button
$btnAILayout.Text      = "✦ AI 调版"
$btnAILayout.Location  = New-Object System.Drawing.Point(332, 300)
$btnAILayout.Size      = New-Object System.Drawing.Size(130, 52)
$btnAILayout.FlatStyle = "Flat"
$btnAILayout.FlatAppearance.BorderColor = $Line
$btnAILayout.FlatAppearance.BorderSize  = 1
$btnAILayout.BackColor = $PanelBg
$btnAILayout.ForeColor = $Fg
$btnAILayout.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", 11, [System.Drawing.FontStyle]::Bold)
$btnAILayout.Cursor    = "Hand"
$form.Controls.Add($btnAILayout)

$btnAssets = New-Object System.Windows.Forms.Button
$btnAssets.Text      = "＋ 素材"
$btnAssets.Location  = New-Object System.Drawing.Point(470, 300)
$btnAssets.Size      = New-Object System.Drawing.Size(106, 52)
$btnAssets.FlatStyle = "Flat"
$btnAssets.FlatAppearance.BorderColor = $Line
$btnAssets.FlatAppearance.BorderSize  = 1
$btnAssets.BackColor = $PanelBg
$btnAssets.ForeColor = $Fg
$btnAssets.Cursor    = "Hand"
$form.Controls.Add($btnAssets)

$btnAssets.Add_Click({
    $s = Join-Path $Root "素材.ps1"
    if (Test-Path $s) {
        Start-Hidden $s | Out-Null
    }
})

# ── 日志 ──
$log = New-Object System.Windows.Forms.TextBox
$log.Multiline   = $true
$log.ReadOnly    = $true
$log.ScrollBars  = "Vertical"
$log.WordWrap    = $true
$log.BackColor   = $LogBg
$log.ForeColor   = (Col "#A7AEB8")
$log.BorderStyle = "None"
$log.Font        = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$log.Location    = New-Object System.Drawing.Point(24, 364)
$log.Size        = New-Object System.Drawing.Size(552, 92)
$log.Text        = "等待稿件…"
$form.Controls.Add($log)

# ── 底部按钮 ──
$btnOpenPreview = New-UiButton "打开预览" 16 466 108 38
$btnOpenFolder  = New-UiButton "打开文件夹" 132 466 108 38
$btnNew         = New-UiButton "＋ 新建文章" 248 466 108 38
$btnAI          = New-UiButton "✦ AI 写一篇" 364 466 116 38

$btnMimic = New-UiButton "◇ 仿写策划" 488 466 96 38
$form.Controls.Add($btnMimic)
$btnMimic.Add_Click({
    Start-Hidden (Join-Path $Root "仿写.ps1") | Out-Null
})
$form.Controls.AddRange(@($btnOpenPreview, $btnOpenFolder, $btnNew, $btnAI))

# ── 交互逻辑 ──
function Show-Path {
    if (-not $script:selectedPath) {
        $pathLabel.Text = "尚未选择稿件"
        $pathLabel.ForeColor = $Muted
        return
    }
    $p = $script:selectedPath
    $show = if (Test-Path $p -PathType Container) { Join-Path $p "article.md" } else { $p }
    $rel = $show
    if ($show.StartsWith($Root, [System.StringComparison]::OrdinalIgnoreCase)) {
        $rel = $show.Substring($Root.Length).TrimStart('\')
    }
    $pathLabel.Text = "稿件   " + $rel
    $pathLabel.ForeColor = $Accent
}

$pick = {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "Markdown 稿件 (*.md)|*.md|所有文件 (*.*)|*.*"
    $dlg.InitialDirectory = $Root
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $script:selectedPath = $dlg.FileName
        Show-Path
    }
}
$drop.Add_Click($pick)
$dropText.Add_Click($pick)

$onDragEnter = {
    param($s, $e)
    if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
        $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy
    } else {
        $e.Effect = [System.Windows.Forms.DragDropEffects]::None
    }
}
$onDragDrop = {
    param($s, $e)
    $files = $e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
    if ($files -and $files.Count -gt 0) {
        $script:selectedPath = $files[0]
        Show-Path
    }
}
$form.Add_DragEnter($onDragEnter)
$form.Add_DragDrop($onDragDrop)
$drop.Add_DragEnter($onDragEnter)
$drop.Add_DragDrop($onDragDrop)

$btnRun.Add_Click({
    if (-not $script:selectedPath) {
        [System.Windows.Forms.MessageBox]::Show("请先拖入或选择一个 article.md", "还没选稿件")
        return
    }
    $dir = if (Test-Path $script:selectedPath -PathType Container) { $script:selectedPath } else { Split-Path -Parent $script:selectedPath }
    if (-not (Test-Path (Join-Path $dir "article.md"))) {
        [System.Windows.Forms.MessageBox]::Show("这个目录里没有 article.md", "找不到稿件")
        return
    }

    $theme  = $themeNames[$script:themeIndex]
    $scheme = @($themes[$theme])[$script:schemeIndex]

    $btnRun.Enabled = $false
    $btnRun.Text    = "排 版 中 …"
    $log.ForeColor  = (Col "#A7AEB8")
    $log.Text       = "正在排版…`r`n模版：$theme / $scheme"
    $form.Cursor    = [System.Windows.Forms.Cursors]::WaitCursor
    [System.Windows.Forms.Application]::DoEvents()

    $t0   = Get-Date
    $prev = $ErrorActionPreference
    $out  = ""
    try {
        $ErrorActionPreference = "Continue"
        $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $LayoutScript -Article $dir -Theme $theme -Scheme $scheme -NoOpen 2>&1 | Out-String
    } catch {
        $out = "调用排版脚本失败：" + $_.Exception.Message
    } finally {
        $ErrorActionPreference = $prev
    }
    $secs = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)

    $form.Cursor    = [System.Windows.Forms.Cursors]::Default
    $btnRun.Enabled = $true
    $btnRun.Text    = "开 始 排 版"
    $preview = Join-Path $dir "预览.html"
    $fresh = $false
    if (Test-Path $preview) { $fresh = (Get-Item $preview).LastWriteTime -ge $t0.AddSeconds(-2) }
    if ($fresh) {
        $script:lastPreview = $preview
        $script:lastDir     = $dir
        $log.ForeColor = (Col "#8FD9A8")
        $log.Text = "完成 · $secs 秒 · $theme / $scheme`r`n已生成 article.html + 预览.html`r`n下一步：预览页点「复制全文」，后台正文区 Ctrl+V"
        Start-Process $preview
    } else {
        $log.ForeColor = $Danger
        $log.Text = "排版失败`r`n`r`n" + $out
        [System.Windows.Forms.MessageBox]::Show("排版失败，日志里是引擎输出。", "出错了")
    }
})

$btnOpenPreview.Add_Click({
    if ($script:lastPreview -and (Test-Path $script:lastPreview)) { Start-Process $script:lastPreview }
    else { [System.Windows.Forms.MessageBox]::Show("还没有生成过预览。", "提示") }
})

$btnOpenFolder.Add_Click({
    $dir = $script:lastDir
    if (-not $dir -and $script:selectedPath) {
        $dir = if (Test-Path $script:selectedPath -PathType Container) { $script:selectedPath } else { Split-Path -Parent $script:selectedPath }
    }
    if ($dir -and (Test-Path $dir)) { Start-Process explorer.exe $dir }
    else { Start-Process explorer.exe $Root }
})

$btnNew.Add_Click({
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $dir = Join-Path $Root ("新文章-" + $stamp)
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $tpl = "# 这里写标题（不会进正文，公众号后台单独填）`r`n`r`n`r`n第一段导语。`r`n`r`n`r`n## 小标题`r`n`r`n`r`n正文段落。`r`n`r`n`r`n## 小标题`r`n`r`n`r`n正文段落。`r`n"
    [System.IO.File]::WriteAllText((Join-Path $dir "article.md"), $tpl, (New-Object System.Text.UTF8Encoding($false)))
    $script:selectedPath = $dir
    Show-Path
    $log.ForeColor = (Col "#A7AEB8")
    $log.Text = "已新建：$dir`r`n`r`n用记事本写完保存，回到这个窗口点「开始排版」。"
    Start-Process notepad.exe (Join-Path $dir "article.md")
})

$btnAI.Add_Click({
    $ai = Join-Path $Root "ai-writer.ps1"
    if (Test-Path $ai) {
        Start-Hidden $ai | Out-Null
    } else {
        [System.Windows.Forms.MessageBox]::Show("找不到 ai-writer.ps1", "提示")
    }
})
$btnAILayout.Add_Click({
    $s = Join-Path $Root "ai-layout.ps1"
    if (Test-Path $s) {
        Start-Hidden $s | Out-Null
    } else {
        [System.Windows.Forms.MessageBox]::Show("找不到 ai-layout.ps1", "提示")
    }
})
# 首次打开：有示例就自动选中
$demo = Join-Path $Root "示例文章"
if (Test-Path (Join-Path $demo "article.md")) {
    $script:selectedPath = $demo
    Show-Path
    $log.Text = "已载入示例稿件。直接点「开始排版」看效果，或拖入你自己的 article.md。"
}

$form.Opacity = 0
$script:fadeTimer = New-Object System.Windows.Forms.Timer
$script:fadeTimer.Interval = 16
$script:fadeTimer.Add_Tick({
    try {
        if ($form.Opacity -lt 0.99) {
            $form.Opacity = [Math]::Min(1.0, $form.Opacity + 0.14)
        } else {
            $form.Opacity = 1.0
            $script:fadeTimer.Stop()
        }
    } catch {
        try { $script:fadeTimer.Stop() } catch {}
    }
})
$form.Add_Shown({
    Set-DpiScale $form
    $form.Activate()
    $script:fadeTimer.Start()
})
[void]$form.ShowDialog()
