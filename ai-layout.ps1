Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$ErrorActionPreference = "Stop"
# ── 高分屏：声明 DPI 感知 + 按真实 DPI 等比缩放 ──


$Root         = Split-Path -Parent $MyInvocation.MyCommand.Path

. (Join-Path $Root "lib.ps1")
Enable-DpiAware
$CallScript   = Join-Path $Root "ai-layout-call.ps1"
$LayoutScript = Join-Path $Root "layout.ps1"
$PresetDir    = Join-Path $Root ".aws-article\presets\formatting"
$AiThemeName  = "AI自定义"
$AiThemePath  = Join-Path $PresetDir "$AiThemeName.yaml"
$HistoryDir   = Join-Path $PresetDir "_history"

function Col([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }

$Bg      = Col "#1B1E24"
$PanelBg = Col "#23262D"
$LogBg   = Col "#14161A"
$Fg      = Col "#E6E8EB"
$Muted   = Col "#828A96"
$Accent  = Col "#07C160"
$Danger  = Col "#E05A4E"
$Warn    = Col "#E0B44E"
$Line    = Col "#3A3F49"

New-Item -ItemType Directory -Force -Path $PresetDir, $HistoryDir | Out-Null

$script:articleDir = $null
$script:version    = 0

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
    return $b
}

# ── 读默认主题名 ──
function Get-DefaultThemeName {
    $cfg = Join-Path $Root ".aws-article\config.yaml"
    if (Test-Path $cfg) {
        $txt = Get-Content $cfg -Raw -Encoding UTF8
        $m = [regex]::Match($txt, '(?m)^default_format_preset:\s*\r?\n\s*-\s*(\S+)')
        if ($m.Success) { return $m.Groups[1].Value.Trim() }
    }
    return "亲和"
}

function Get-ThemeSourcePath([string]$name) {
    $p = Join-Path $Root ("_tools\wechat-article-skills\skills\aws-wechat-article-formatting\references\presets\themes\$name.yaml")
    if (Test-Path $p) { return $p }
    return $null
}

# 去掉 schemes 段：自定义主题不需要它，顶层 variables 就直接生效
# 自定义主题要清掉两样东西：
#   1) schemes 段 —— 渲染时会覆盖顶层 variables
#   2) default_scheme 行 —— 同上
# 不能用字符串截断：亲和.yaml 里 schemes 排在 styles 前面，截断会把整个样式段切掉。
function Remove-Schemes([string]$yaml) {
    $out  = New-Object System.Collections.Generic.List[string]
    $skip = $false
    foreach ($line in ($yaml -split "\r?\n")) {
        if ($line -match '^schemes:\s*$') { $skip = $true; continue }
        if ($skip -and $line -match '^[A-Za-z_]') { $skip = $false }
        if ($skip) { continue }
        if ($line -match '^default_scheme:') { continue }
        [void]$out.Add($line)
    }
    return (($out -join "`r`n").TrimEnd() + "`r`n")
}
function Get-BaselineTheme {
    if (Test-Path $AiThemePath) {
        return (Get-Content $AiThemePath -Raw -Encoding UTF8)
    }
    $defaultName = Get-DefaultThemeName
    $src = Get-ThemeSourcePath $defaultName
    if (-not $src) { $src = Get-ThemeSourcePath "亲和" }
    if (-not $src) { return $null }
    $y = Get-Content $src -Raw -Encoding UTF8
    $y = Remove-Schemes $y
    $y = [regex]::Replace($y, '(?m)^name:.*$', "name: $AiThemeName")
    return $y
}

function Get-FolderCandidates {
    $list = @()
    foreach ($d in Get-ChildItem $Root -Directory | Sort-Object LastWriteTime -Descending) {
        if (Test-Path (Join-Path $d.FullName "article.md")) { $list += $d.FullName }
    }
    return $list
}

# ── 窗体 ──
$form = New-Object System.Windows.Forms.Form
$form.Text            = "AI 调版"
$form.ClientSize      = New-Object System.Drawing.Size(620, 560)
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox     = $false
$form.StartPosition   = "CenterScreen"
$form.BackColor       = $Bg
$form.ForeColor       = $Fg
$form.Font            = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$icoPath = Join-Path $Root "icon.ico"
if (Test-Path $icoPath) { try { $form.Icon = New-Object System.Drawing.Icon($icoPath) } catch {} }

$form.Controls.Add((New-UiLabel "AI 调版" 24 14 300 30 17 $Fg -Bold))
$form.Controls.Add((New-UiLabel "说人话改排版：AI 改写主题配置，本地引擎负责渲染" 26 46 460 20 9 $Muted))

$pathLabel = New-UiLabel "（未选择稿件）" 24 76 460 22 9 $Muted
$form.Controls.Add($pathLabel)

$btnPick = New-UiButton "选择稿件" 504 72 92 28
$form.Controls.Add($btnPick)

$themeLabel = New-UiLabel "" 24 104 572 20 8 $Muted
$form.Controls.Add($themeLabel)

$chat = New-Object System.Windows.Forms.RichTextBox
$chat.ReadOnly    = $true
$chat.ScrollBars  = "Vertical"
$chat.WordWrap    = $true
$chat.DetectUrls  = $false
$chat.BackColor   = $LogBg
$chat.ForeColor   = (Col "#A7AEB8")
$chat.BorderStyle = "FixedSingle"
$chat.Font        = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$chat.Location    = New-Object System.Drawing.Point(24, 128)
$chat.Size        = New-Object System.Drawing.Size(572, 208)
$form.Controls.Add($chat)

$form.Controls.Add((New-UiLabel "说说你想要什么样的排版（越具体越好）" 24 344 500 20 9 $Muted))

$txtIn = New-Object System.Windows.Forms.TextBox
$txtIn.Multiline   = $true
$txtIn.ScrollBars  = "Vertical"
$txtIn.BackColor   = $LogBg
$txtIn.ForeColor   = $Fg
$txtIn.BorderStyle = "FixedSingle"
$txtIn.Font        = New-Object System.Drawing.Font("Microsoft YaHei UI", 10)
$txtIn.Location    = New-Object System.Drawing.Point(24, 366)
$txtIn.Size        = New-Object System.Drawing.Size(572, 62)
$form.Controls.Add($txtIn)

$form.Controls.Add((New-UiLabel "例：标题别用胶囊块，配色改成墨绿，正文行距再松一点，引用做成左边竖线的样式" 26 432 570 18 8 $Muted))

$btnSend = New-Object System.Windows.Forms.Button
$btnSend.Text      = "提 交 修 改"
$btnSend.Location  = New-Object System.Drawing.Point(24, 456)
$btnSend.Size      = New-Object System.Drawing.Size(572, 46)
$btnSend.FlatStyle = "Flat"
$btnSend.FlatAppearance.BorderSize = 0
$btnSend.BackColor = $Accent
$btnSend.ForeColor = [System.Drawing.Color]::White
$btnSend.Font      = New-Object System.Drawing.Font("Microsoft YaHei UI", 13, [System.Drawing.FontStyle]::Bold)
$btnSend.Cursor    = "Hand"
$form.Controls.Add($btnSend)

$btnPreview = New-UiButton "打开预览" 24 512 180 34
$btnUndo    = New-UiButton "撤销上一版" 216 512 150 34
$form.Controls.AddRange(@($btnPreview, $btnUndo))

function Write-Chat([string]$who, [string]$text, [System.Drawing.Color]$color) {
    $chat.SelectionStart = $chat.TextLength
    $chat.SelectionLength = 0
    $chat.SelectionColor = $color
    $chat.AppendText("$who $text`r`n`r`n")
    $chat.SelectionStart = $chat.TextLength
    $chat.ScrollToCaret()
}

function Show-Article {
    if (-not $script:articleDir) {
        $pathLabel.Text = "（未选择稿件）"
        $pathLabel.ForeColor = $Muted
        return
    }
    $rel = $script:articleDir
    if ($rel.StartsWith($Root)) { $rel = $rel.Substring($Root.Length).TrimStart('\') }
    $pathLabel.Text = "稿件：" + $rel
    $pathLabel.ForeColor = $Accent
    if (Test-Path $AiThemePath) {
        $themeLabel.Text = "当前主题：$AiThemeName（AI 生成）"
        $themeLabel.ForeColor = $Accent
    } else {
        $themeLabel.Text = "当前主题：$(Get-DefaultThemeName)（引擎内置，第一次提交后会被 AI 版本替换）"
        $themeLabel.ForeColor = $Muted
    }
}

# ── 主题增量合并 ──
# 模型只返回要改的 description / variables / styles，这里合并进基线，
# 保证引擎需要的键一个都不丢。
function Parse-ThemeOverrides([string]$text) {
    $vars   = [ordered]@{}
    $styles = [ordered]@{}
    $desc   = $null
    $section = $null
    foreach ($line in ($text -split "\r?\n")) {
        if ($line -match '^\s*$') { continue }
        if ($line -match '^(variables|styles):\s*$') { $section = $Matches[1]; continue }
        if ($line -match '^([A-Za-z_][\w-]*):\s*(.*)$') {
            $k = $Matches[1]
            if ($k -eq 'description') { $desc = $Matches[2].Trim() }
            $section = $null
            continue
        }
        if ($section -and $line -match '^\s+([A-Za-z0-9_-]+):\s*(.*)$') {
            $k = $Matches[1]
            $v = $Matches[2].Trim()
            if ($section -eq 'variables') { $vars[$k] = $v } else { $styles[$k] = $v }
        }
    }
    return @{ Vars = $vars; Styles = $styles; Desc = $desc }
}

function Flush-Section {
    param($sec, $out, $ov, $usedVars, $usedStyles)
    if ($sec -eq 'variables') {
        foreach ($k in $ov.Vars.Keys) {
            if (-not $usedVars.ContainsKey($k)) { [void]$out.Add("  ${k}: $($ov.Vars[$k])") }
        }
    } elseif ($sec -eq 'styles') {
        foreach ($k in $ov.Styles.Keys) {
            if (-not $usedStyles.ContainsKey($k)) { [void]$out.Add("  ${k}: $($ov.Styles[$k])") }
        }
    }
}

function Merge-ThemeYaml([string]$baseline, [string]$overrideText) {
    $ov = Parse-ThemeOverrides $overrideText
    if ($ov.Vars.Count -eq 0 -and $ov.Styles.Count -eq 0 -and -not $ov.Desc) { return $null }

    $out = New-Object System.Collections.Generic.List[string]
    $usedVars = @{}
    $usedStyles = @{}
    $section = $null

    foreach ($line in ($baseline -split "\r?\n")) {
        if ($line -match '^(variables|styles):\s*$') {
            if ($section) { Flush-Section $section $out $ov $usedVars $usedStyles }
            $section = $Matches[1]
            [void]$out.Add($line)
            continue
        }
        if ($line -match '^[A-Za-z_][\w-]*:') {
            if ($section) { Flush-Section $section $out $ov $usedVars $usedStyles; $section = $null }
            [void]$out.Add($line)
            continue
        }
        if ($section -and $line -match '^\s{2}([A-Za-z0-9_-]+):\s*(.*)$') {
            $k = $Matches[1]
            $src = if ($section -eq 'variables') { $ov.Vars } else { $ov.Styles }
            if ($src.Contains($k)) {
                [void]$out.Add("  ${k}: $($src[$k])")
                if ($section -eq 'variables') { $usedVars[$k] = $true } else { $usedStyles[$k] = $true }
            } else {
                [void]$out.Add($line)
            }
            continue
        }
        [void]$out.Add($line)
    }
    if ($section) { Flush-Section $section $out $ov $usedVars $usedStyles }

    $result = ($out -join "`r`n")
    if ($ov.Desc) { $result = [regex]::Replace($result, '(?m)^description:.*$', "description: $($ov.Desc)") }
    if ($result -notmatch '(?m)^variables:') { return $null }
    if ($result -notmatch '(?m)^styles:') { return $null }
    return $result.TrimEnd() + "`r`n"
}
# ── 子进程 ──
function Run-Child {
    param([string]$Exe, [string]$ArgLine, [int]$TimeoutSec, [string]$LogPrefix = "")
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
    return $true
}

# ── 选择稿件 ──
$btnPick.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "选一个包含 article.md 的稿件文件夹"
    $dlg.SelectedPath = $Root
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        if (-not (Test-Path (Join-Path $dlg.SelectedPath "article.md"))) {
            [System.Windows.Forms.MessageBox]::Show("这个文件夹里没有 article.md", "不对")
            return
        }
        $script:articleDir = $dlg.SelectedPath
        Show-Article
        Write-Chat "·" "已切换到：$(Split-Path $script:articleDir -Leaf)" $Muted
    }
})

$btnPreview.Add_Click({
    if (-not $script:articleDir) { return }
    $p = Get-PreviewPath $script:articleDir
    if (Test-Path $p) { Start-Process $p }
    else { [System.Windows.Forms.MessageBox]::Show("还没有生成预览，先提交一次修改。", "提示") }
})

$btnUndo.Add_Click({
    $h = Get-ChildItem $HistoryDir -Filter "*.yaml" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $h) { Write-Chat "·" "没有可撤销的版本。" $Warn; return }
    Copy-Item $h.FullName $AiThemePath -Force
    Remove-Item $h.FullName -Force
    $script:version = [Math]::Max(1, $script:version - 1)
    Write-Chat "·" "已撤销到上一版（v$($script:version)）。" $Warn
    Show-Article
    if ($script:articleDir) {
        Run-Child -Exe "powershell" -ArgLine "-NoProfile -ExecutionPolicy Bypass -File `"$LayoutScript`" -Article `"$script:articleDir`" -Theme `"$AiThemeName`" -NoOpen" -TimeoutSec 120 -LogPrefix (Join-Path $script:articleDir "layout") | Out-Null
        $p = Get-PreviewPath $script:articleDir
        if (Test-Path $p) { Start-Process $p }
    }
})

# ── 提交修改 ──
$btnSend.Add_Click({
    if (-not $script:articleDir) {
        [System.Windows.Forms.MessageBox]::Show("先选一个稿件文件夹。", "还没选稿件")
        return
    }
    $req = $txtIn.Text.Trim()
    if ($req.Length -lt 4) {
        [System.Windows.Forms.MessageBox]::Show("说说你想改哪里，比如「标题别用胶囊块，配色换墨绿」。", "要求太短")
        return
    }

    $baseline = Get-BaselineTheme
    if (-not $baseline) {
        Write-Chat "·" "找不到可用的主题基线（引擎目录可能被移动了）。" $Danger
        return
    }

    $mdPath = Join-Path $script:articleDir "article.md"
    $md = Get-Content $mdPath -Raw -Encoding UTF8
    $title = ($md -split "\r?\n" | Where-Object { $_ -match '^#\s+' } | Select-Object -First 1)
    if (-not $title) { $title = "（无标题）" }
    $headings = ($md -split "\r?\n" | Where-Object { $_ -match '^##\s+' }) -join "`r`n"
    $bodyExcerpt = $md
    if ($bodyExcerpt.Length -gt 1400) { $bodyExcerpt = $bodyExcerpt.Substring(0, 1400) + "`r`n…（后略）" }

    $prompt = @"
【当前主题 YAML】
$baseline

【这篇文章】
$title
小标题：
$headings

正文节选：
$bodyExcerpt

【修改要求】
$req
"@

    $work = Join-Path $script:articleDir "_ailayout"
    New-Item -ItemType Directory -Force -Path $work | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $work "prompt.txt"), $prompt, (New-Object System.Text.UTF8Encoding($false)))
    Remove-Item (Join-Path $work "reply.txt"), (Join-Path $work "_error.txt") -Force -ErrorAction SilentlyContinue

    $btnSend.Enabled = $false
    $btnSend.Text    = "AI 正在改 …"
    Write-Chat "你：" $req $Fg
    Write-Chat "·" "正在生成新主题…（20-40 秒）" $Muted
    [System.Windows.Forms.Application]::DoEvents()

    $ok = Run-Child -Exe "powershell" `
        -ArgLine "-NoProfile -ExecutionPolicy Bypass -File `"$CallScript`" -PromptFile `"$(Join-Path $work 'prompt.txt')`" -OutDir `"$work`"" `
        -TimeoutSec 300 -LogPrefix (Join-Path $work "call")

    $btnSend.Enabled = $true
    $btnSend.Text    = "提 交 修 改"

    $replyPath = Join-Path $work "reply.txt"
    if (-not (Test-Path $replyPath)) {
        $errFile = Join-Path $work "_error.txt"
        $msg = if (Test-Path $errFile) { Get-Content $errFile -Raw -Encoding UTF8 } else { "没有拿到回复（超时或子进程失败）。" }
        Write-Chat "·" "失败：$msg" $Danger
        return
    }

    $raw = Get-Content $replyPath -Raw -Encoding UTF8
    $raw = [regex]::Replace($raw, '^\s*```[a-zA-Z]*\s*\r?\n', '')
    $raw = [regex]::Replace($raw, '\r?\n```\s*$', '')
    $raw = $raw.Trim()

    $yaml = Merge-ThemeYaml $baseline $raw
    if (-not $yaml) {
        Write-Chat "·" "AI 这次没给出可用的修改（返回内容里没有 description/variables/styles），没有应用。" $Danger
        return
    }
    # 备份旧版本
    if (Test-Path $AiThemePath) {
        Copy-Item $AiThemePath (Join-Path $HistoryDir ((Get-Date -Format "yyyyMMdd-HHmmss") + ".yaml")) -Force
    }
    $backup = if (Test-Path $AiThemePath) { Get-Content $AiThemePath -Raw -Encoding UTF8 } else { $null }

    [System.IO.File]::WriteAllText($AiThemePath, $yaml, (New-Object System.Text.UTF8Encoding($false)))

    Write-Chat "·" "新主题已写入，正在渲染…" $Muted
    [System.Windows.Forms.Application]::DoEvents()

    $mdBefore = (Get-Item $mdPath).LastWriteTime
    $ok2 = Run-Child -Exe "powershell" `
        -ArgLine "-NoProfile -ExecutionPolicy Bypass -File `"$LayoutScript`" -Article `"$script:articleDir`" -Theme `"$AiThemeName`" -NoOpen" `
        -TimeoutSec 120 -LogPrefix (Join-Path $work "render")

    $preview = Get-PreviewPath $script:articleDir
    $ok2 = (Test-Path $preview) -and ((Get-Item $preview).LastWriteTime -ge $mdBefore)

    if (-not $ok2) {
        if ($backup) { [System.IO.File]::WriteAllText($AiThemePath, $backup, (New-Object System.Text.UTF8Encoding($false))) }
        $perr = Join-Path $work "render.stderr.txt"
        $detail = if (Test-Path $perr) { (Get-Content $perr -Raw -Encoding UTF8).Trim() } else { "" }
        Write-Chat "·" "渲染失败，已回滚到上一版。$detail" $Danger
        return
    }

    $script:version++
    $desc = [regex]::Match($yaml, '(?m)^description:\s*(.+)$')
    $note = if ($desc.Success) { $desc.Groups[1].Value.Trim() } else { "已更新" }
    Write-Chat "AI：" "v$($script:version) 已应用 —— $note" $Accent
    Show-Article
    Start-Process $preview
})

# 首次打开：自动选中最近的稿件
$cands = Get-FolderCandidates
$pick = $null
$recent = Get-ChildItem $Root -Directory -Filter "AI文章-*" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($recent -and (Test-Path (Join-Path $recent.FullName "article.md"))) { $pick = $recent.FullName }
elseif ($cands.Count -gt 0) { $pick = $cands[0] }

if ($pick) {
    $script:articleDir = $pick
    Show-Article
    Write-Chat "·" "已选中：$(Split-Path $pick -Leaf)" $Muted
    Write-Chat "·" "直接说你想怎么改，比如「标题别用胶囊块，配色换墨绿，行距再松一点」。改坏了可以点「撤销上一版」。" $Muted
} else {
    Write-Chat "·" "还没有稿件。先用「AI 写一篇」生成，或者点「选择稿件」指定一个含 article.md 的文件夹。" $Warn
}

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
