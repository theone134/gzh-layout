Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$ErrorActionPreference = "Stop"
# ── 高分屏：声明 DPI 感知 + 按真实 DPI 等比缩放 ──


$Root       = Split-Path -Parent $MyInvocation.MyCommand.Path

. (Join-Path $Root "lib.ps1")
Enable-DpiAware
$UploadPs1  = Join-Path $Root "upload.ps1"
$CardsPs1   = Join-Path $Root "make-cards.ps1"
$LayoutPs1  = Join-Path $Root "layout.ps1"
$CfgPath    = Join-Path $Root "图床配置.json"

function Col([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }
$Bg = Col "#1B1E24"; $PanelBg = Col "#23262D"; $LogBg = Col "#14161A"
$Fg = Col "#E6E8EB"; $Muted = Col "#828A96"; $Accent = Col "#07C160"; $Danger = Col "#E05A4E"; $Line = Col "#3A3F49"

$script:files = New-Object System.Collections.ArrayList
$script:lastUrl = ""

function New-UiLabel {
    param([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [double]$Size = 9, $Color = $Fg, [switch]$Bold)
    $st = if ($Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text; $l.Location = New-Object System.Drawing.Point($X, $Y); $l.Size = New-Object System.Drawing.Size($W, $H)
    $l.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", $Size, $st)
    $l.ForeColor = $Color; $l.BackColor = [System.Drawing.Color]::Transparent
    return $l
}
function New-UiButton([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text; $b.Location = New-Object System.Drawing.Point($X, $Y); $b.Size = New-Object System.Drawing.Size($W, $H)
    $b.FlatStyle = "Flat"; $b.FlatAppearance.BorderColor = $Line; $b.FlatAppearance.BorderSize = 1
    $b.BackColor = $PanelBg; $b.ForeColor = $Fg; $b.Cursor = "Hand"
    $b.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    return $b
}
function New-UiBox([int]$X, [int]$Y, [int]$W, [int]$H, [switch]$Multi) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point($X, $Y); $t.Size = New-Object System.Drawing.Size($W, $H)
    $t.BackColor = $LogBg; $t.ForeColor = $Fg; $t.BorderStyle = "FixedSingle"
    $t.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10)
    if ($Multi) { $t.Multiline = $true; $t.ScrollBars = "Vertical" }
    return $t
}

function Get-ArticleDirs {
    $list = @()
    foreach ($d in Get-ChildItem $Root -Directory | Sort-Object LastWriteTime -Descending) {
        if (Test-Path (Join-Path $d.FullName "article.md")) { $list += $d.FullName }
    }
    return $list
}

# ── 窗体 ──
# 无控制台启动另一个脚本：CreateNoWindow 不会先弹出黑框
$form = New-Object System.Windows.Forms.Form
$form.Text = "图片素材"
$form.ClientSize = New-Object System.Drawing.Size(640, 560)
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox = $false
$form.StartPosition = "CenterScreen"
$form.BackColor = $Bg; $form.ForeColor = $Fg
$form.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$ico = Join-Path $Root "icon.ico"
if (Test-Path $ico) { try { $form.Icon = New-Object System.Drawing.Icon($ico) } catch {} }

$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Location = New-Object System.Drawing.Point(14, 12)
$tabs.Size = New-Object System.Drawing.Size(612, 500)
$tabs.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10)
$form.Controls.Add($tabs)

$log = New-Object System.Windows.Forms.TextBox
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = "Vertical"; $log.WordWrap = $true
$log.BackColor = $LogBg; $log.ForeColor = (Col "#A7AEB8"); $log.BorderStyle = "None"
$log.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$log.Location = New-Object System.Drawing.Point(14, 518); $log.Size = New-Object System.Drawing.Size(612, 32)
$form.Controls.Add($log)

# ── Tab1 上传照片 ──
$tab1 = New-Object System.Windows.Forms.TabPage
$tab1.Text = "上传照片"; $tab1.BackColor = $Bg; $tab1.ForeColor = $Fg
$tabs.TabPages.Add($tab1)

$tab1.Controls.Add((New-UiLabel "1. 选图片（可多选，自动压缩到 1080 宽 / 400KB 内）" 16 14 560 20 9 $Muted))
$lst = New-Object System.Windows.Forms.ListBox
$lst.Location = New-Object System.Drawing.Point(16, 38); $lst.Size = New-Object System.Drawing.Size(440, 170)
$lst.BackColor = $LogBg; $lst.ForeColor = $Fg; $lst.BorderStyle = "FixedSingle"
$lst.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$tab1.Controls.Add($lst)

$btnAdd = New-UiButton "添加图片" 468 38 128 34
$btnClear = New-UiButton "清空" 468 78 128 34
$btnOpenLast = New-UiButton "查看已上传" 468 118 128 34
$tab1.Controls.AddRange(@($btnAdd, $btnClear, $btnOpenLast))

$tab1.Controls.Add((New-UiLabel "2. 插到哪篇稿子" 16 220 200 20 9 $Muted))
$cboArticle = New-Object System.Windows.Forms.ComboBox
$cboArticle.DropDownStyle = "DropDownList"; $cboArticle.FlatStyle = "Flat"
$cboArticle.BackColor = $PanelBg; $cboArticle.ForeColor = $Fg
$cboArticle.Location = New-Object System.Drawing.Point(16, 242); $cboArticle.Size = New-Object System.Drawing.Size(440, 28)
$tab1.Controls.Add($cboArticle)

$tab1.Controls.Add((New-UiLabel "3. 插入位置" 16 282 200 20 9 $Muted))
$cboPos = New-Object System.Windows.Forms.ComboBox
$cboPos.DropDownStyle = "DropDownList"; $cboPos.FlatStyle = "Flat"
$cboPos.BackColor = $PanelBg; $cboPos.ForeColor = $Fg
$cboPos.Location = New-Object System.Drawing.Point(16, 304); $cboPos.Size = New-Object System.Drawing.Size(440, 28)
$tab1.Controls.Add($cboPos)

$tab1.Controls.Add((New-UiLabel "图注（可留空）" 16 344 200 20 9 $Muted))
$txtCap = New-UiBox 16 366 440 30
$tab1.Controls.Add($txtCap)

$btnUpload = New-Object System.Windows.Forms.Button
$btnUpload.Text = "上 传 并 插 入"
$btnUpload.Location = New-Object System.Drawing.Point(16, 410); $btnUpload.Size = New-Object System.Drawing.Size(580, 46)
$btnUpload.FlatStyle = "Flat"; $btnUpload.FlatAppearance.BorderSize = 0
$btnUpload.BackColor = $Accent; $btnUpload.ForeColor = [System.Drawing.Color]::White
$btnUpload.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 13, [System.Drawing.FontStyle]::Bold)
$btnUpload.Cursor = "Hand"
$tab1.Controls.Add($btnUpload)

# ── Tab2 做配图 ──
$tab2 = New-Object System.Windows.Forms.TabPage
$tab2.Text = "做配图"; $tab2.BackColor = $Bg; $tab2.ForeColor = $Fg
$tabs.TabPages.Add($tab2)

$tab2.Controls.Add((New-UiLabel "标题" 16 14 200 20 9 $Muted))
$txtTitle = New-UiBox 16 36 580 30
$tab2.Controls.Add($txtTitle)

$lblLines = New-UiLabel "要点（一行一条）" 16 76 400 20 9 $Muted
$tab2.Controls.Add($lblLines)
$txtLines = New-UiBox 16 98 580 130 -Multi
$tab2.Controls.Add($txtLines)

$tab2.Controls.Add((New-UiLabel "样式" 16 240 60 20 9 $Muted))
$cboKind = New-Object System.Windows.Forms.ComboBox
$cboKind.DropDownStyle = "DropDownList"; $cboKind.FlatStyle = "Flat"
$cboKind.BackColor = $PanelBg; $cboKind.ForeColor = $Fg
$cboKind.Location = New-Object System.Drawing.Point(66, 236); $cboKind.Size = New-Object System.Drawing.Size(160, 28)
[void]$cboKind.Items.Add("信息卡 1080 宽")
[void]$cboKind.Items.Add("封面 900×383")
$cboKind.SelectedIndex = 0
$tab2.Controls.Add($cboKind)

$tab2.Controls.Add((New-UiLabel "方式" 238 240 40 20 9 $Muted))
$cboMode = New-Object System.Windows.Forms.ComboBox
$cboMode.DropDownStyle = "DropDownList"; $cboMode.FlatStyle = "Flat"
$cboMode.BackColor = $PanelBg; $cboMode.ForeColor = $Fg
$cboMode.Location = New-Object System.Drawing.Point(280, 236); $cboMode.Size = New-Object System.Drawing.Size(150, 28)
[void]$cboMode.Items.Add("本地卡片")
[void]$cboMode.Items.Add("AI 生图")
$cboMode.SelectedIndex = 0
$tab2.Controls.Add($cboMode)

$tab2.Controls.Add((New-UiLabel "素材" 442 240 40 20 9 $Muted))
$cboAsset = New-Object System.Windows.Forms.ComboBox
$cboAsset.DropDownStyle = "DropDownList"; $cboAsset.FlatStyle = "Flat"
$cboAsset.BackColor = $PanelBg; $cboAsset.ForeColor = $Fg
$cboAsset.Location = New-Object System.Drawing.Point(484, 236); $cboAsset.Size = New-Object System.Drawing.Size(100, 28)
[void]$cboAsset.Items.Add("配图")
[void]$cboAsset.Items.Add("头图")
[void]$cboAsset.Items.Add("分隔符")
[void]$cboAsset.Items.Add("小装饰")
$cboAsset.SelectedIndex = 0
$tab2.Controls.Add($cboAsset)

$tab2.Controls.Add((New-UiLabel "说明：本地生成，不依赖任何 API。要点建议 3-5 条、每条不超过 14 字。" 16 274 580 36 8 $Muted))

$btnMake = New-Object System.Windows.Forms.Button
$btnMake.Text = "生 成 · 上 传 · 插 入"
$btnMake.Location = New-Object System.Drawing.Point(16, 316); $btnMake.Size = New-Object System.Drawing.Size(580, 46)
$btnMake.FlatStyle = "Flat"; $btnMake.FlatAppearance.BorderSize = 0
$btnMake.BackColor = $Accent; $btnMake.ForeColor = [System.Drawing.Color]::White
$btnMake.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 13, [System.Drawing.FontStyle]::Bold)
$btnMake.Cursor = "Hand"
$tab2.Controls.Add($btnMake)

$btnWorkbench = New-UiButton "配图工作台（批量）" 16 372 200 32
$tab2.Controls.Add($btnWorkbench)
$btnWorkbench.Add_Click({
    $w = Join-Path $Root "配图工作台.ps1"
    if (Test-Path $w) {
        Start-Hidden $w | Out-Null
    }
})

$btnPreview = New-UiButton "打开生成的图" 228 372 160 32
$tab2.Controls.Add($btnPreview)

# ── 逻辑 ──
function Refresh-Articles {
    $cboArticle.Items.Clear()
    foreach ($d in (Get-ArticleDirs)) { [void]$cboArticle.Items.Add((Split-Path $d -Leaf)) }
    if ($cboArticle.Items.Count -gt 0) { $cboArticle.SelectedIndex = 0 }
}
function Get-SelectedDir {
    if ($cboArticle.SelectedIndex -lt 0) { return $null }
    $name = $cboArticle.SelectedItem.ToString()
    return (Join-Path $Root $name)
}
function Refresh-Positions {
    $cboPos.Items.Clear()
    $dir = Get-SelectedDir
    [void]$cboPos.Items.Add("文末")
    if ($dir) {
        $md = Join-Path $dir "article.md"
        if (Test-Path $md) {
            foreach ($line in (Get-Content $md -Encoding UTF8)) {
                if ($line -match '^##\s+(.+)$') { [void]$cboPos.Items.Add("「" + $Matches[1].Trim() + "」之后") }
            }
        }
    }
    $cboPos.SelectedIndex = 0
}

$btnAdd.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Multiselect = $true
    $dlg.Filter = "图片 (*.jpg;*.jpeg;*.png;*.webp)|*.jpg;*.jpeg;*.png;*.webp|所有文件 (*.*)|*.*"
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        foreach ($f in $dlg.FileNames) {
            if (-not $script:files.Contains($f)) {
                [void]$script:files.Add($f)
                [void]$lst.Items.Add((Split-Path $f -Leaf))
            }
        }
    }
})
$btnClear.Add_Click({ $script:files.Clear(); $lst.Items.Clear() })
$btnOpenLast.Add_Click({
    if ($script:lastUrl) { Start-Process $script:lastUrl } else { [void][System.Windows.Forms.MessageBox]::Show("还没有上传过。") }
})
$cboArticle.Add_SelectedIndexChanged({ Refresh-Positions })

function Insert-IntoArticle([string[]]$markdownLines) {
    $dir = Get-SelectedDir
    if (-not $dir) { throw "没有选中稿件" }
    $md = Join-Path $dir "article.md"
    $text = [System.IO.File]::ReadAllText($md)
    $eol = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $block = ($markdownLines -join $eol) + $eol

    $pos = $cboPos.SelectedItem.ToString()
    if ($pos -eq "文末") {
        $text = $text.TrimEnd() + $eol + $eol + $block
    } else {
        $heading = $pos.Substring(1, $pos.Length - 4)
        $lines = $text -split "\r?\n"
        $idx = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^##\s+' + [regex]::Escape($heading) + '\s*$') { $idx = $i; break }
        }
        if ($idx -lt 0) { throw "找不到小标题：$heading" }
        # 插到该小节最后一个段落之后（下一个 ## 之前）
        $ins = $idx + 1
        for ($j = $idx + 1; $j -lt $lines.Count; $j++) {
            if ($lines[$j] -match '^##\s+') { break }
            if ($lines[$j].Trim()) { $ins = $j + 1 }
        }
        $before = $lines[0..($ins - 1)]
        $after = if ($ins -lt $lines.Count) { $lines[$ins..($lines.Count - 1)] } else { @() }
        $text = (($before + @("") + $markdownLines + @("") + $after) -join $eol)
    }

    [System.IO.File]::WriteAllText($md, $text, (New-Object System.Text.UTF8Encoding($false)))
    return $dir
}

$btnUpload.Add_Click({
    if ($script:files.Count -eq 0) { [void][System.Windows.Forms.MessageBox]::Show("先添加图片。", "提示"); return }
    $dir = Get-SelectedDir
    if (-not $dir) { [void][System.Windows.Forms.MessageBox]::Show("没有可插入的稿件。", "提示"); return }

    $btnUpload.Enabled = $false; $btnUpload.Text = "上 传 中 …"
    $log.Text = "正在压缩并上传 $($script:files.Count) 张…"
    [System.Windows.Forms.Application]::DoEvents()

    try {
        # 逐张上传（-File 传数组会被拆成多个位置参数，必须单张调用）
        $items = @()
        $done = 0
        foreach ($f in $script:files) {
            $done++
            $log.Text = "正在上传第 $done / $($script:files.Count) 张…"
            [System.Windows.Forms.Application]::DoEvents()
            $one = & powershell -NoProfile -ExecutionPolicy Bypass -File $UploadPs1 -Paths $f -Slug (Split-Path $dir -Leaf) -AsJson 2>&1
            $jt = ($one | Where-Object { $_ -match '^\s*[\{\[]' }) -join "`n"
            if (-not $jt) { throw "上传失败：$($one -join ' ')" }
            $items += ($jt | ConvertFrom-Json)
        }
        if ($items.Count -eq 0) { throw "上传没有返回结果" }

        $cap = $txtCap.Text.Trim()
        $lines = @()
        foreach ($it in $items) {
            $c = if ($cap) { $cap } else { [System.IO.Path]::GetFileNameWithoutExtension($it.Name) }
            $lines += "![$c]($($it.Url))"
            $script:lastUrl = $it.Url
        }
        $target = Insert-IntoArticle $lines

        $log.Text = "已上传 $($items.Count) 张并写入稿子，正在重排…"
        [System.Windows.Forms.Application]::DoEvents()
        & powershell -NoProfile -ExecutionPolicy Bypass -File $LayoutPs1 -Article $target -NoOpen 2>&1 | Out-Null
        $log.Text = "完成：$($items.Count) 张已插入，预览已更新。"
        $pv = Get-PreviewPath $target
        if (Test-Path $pv) { Start-Process $pv }
    } catch {
        $log.Text = "失败：" + $_.Exception.Message
    } finally {
        $btnUpload.Enabled = $true; $btnUpload.Text = "上 传 并 插 入"
    }
})

$cboMode.Add_SelectedIndexChanged({
    if ($cboMode.SelectedIndex -eq 1) {
        $lblLines.Text = "生图提示词（描述画面，越具体越好）"
    } else {
        $lblLines.Text = "要点（一行一条）"
    }
})
$btnMake.Add_Click({
    $dir = Get-SelectedDir
    if (-not $dir) { [void][System.Windows.Forms.MessageBox]::Show("没有可插入的稿件。", "提示"); return }
    $title = $txtTitle.Text.Trim()
    if (-not $title) { [void][System.Windows.Forms.MessageBox]::Show("先写个标题。", "提示"); return }

    $btnMake.Enabled = $false; $btnMake.Text = "生 成 中 …"
    [System.Windows.Forms.Application]::DoEvents()

    try {
        $lines = @()
        foreach ($l in ($txtLines.Text -split "\r?\n")) { if ($l.Trim()) { $lines += $l.Trim() } }

        # ── AI 生图分支 ──
        if ($cboMode.SelectedIndex -eq 1) {
            $prompt = ($lines -join ", ")
            if (-not $prompt) { throw "先写一段画面描述" }
            $imgDir2 = Join-Path $dir "images"
            $fname2 = "ai-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".png"
            $imgPath2 = Join-Path $imgDir2 $fname2
            $log.Text = "正在生成图片…（免费额度约 45 秒一张）"
            [System.Windows.Forms.Application]::DoEvents()

            $assetKinds = @("photo", "cover", "divider", "icon")
            $assetKind = $assetKinds[$cboAsset.SelectedIndex]
            $engine = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root "gen-image.ps1") -Prompt $prompt -OutFile $imgPath2 -Kind $assetKind 2>&1
            if (-not (Test-Path $imgPath2)) { throw "生成失败：$engine" }

            $json2 = & powershell -NoProfile -ExecutionPolicy Bypass -File $UploadPs1 -Paths $imgPath2 -Slug (Split-Path $dir -Leaf) -AsJson 2>&1
            $jt2 = ($json2 | Where-Object { $_ -match '^\s*[\{\[]' }) -join "`n"
            $items2 = $jt2 | ConvertFrom-Json
            if (-not $items2) { throw "上传失败" }

            $u = $items2[0].Url
            $cap2 = if ($title) { $title } else { "配图" }

            if ($assetKind -eq "cover") {
                # 头图不进正文，只上传；去后台设为封面
                $log.Text = "头图已生成并上传（2.35:1）。去公众号后台「封面」处上传本地文件：`r`n$imgPath2`r`n`r`n公网地址：$u"
                Start-Process $imgPath2
                return
            }

            if ($assetKind -eq "icon") {
                $line2 = "<img src=`"$u`" style=`"width:56px;height:56px;vertical-align:middle;margin-right:8px;`">"
                $log.Text = "小装饰已生成并上传。这是行内 HTML，建议粘到某个小标题前面：`r`n$line2"
                Start-Process $imgPath2
                return
            }

            if ($assetKind -eq "divider") {
                $line2 = "<img src=`"$u`" style=`"width:100%;display:block;margin:28px auto;`">"
            } else {
                $line2 = "![$cap2]($u)"
            }
            $target2 = Insert-IntoArticle @($line2)
            & powershell -NoProfile -ExecutionPolicy Bypass -File $LayoutPs1 -Article $target2 -NoOpen 2>&1 | Out-Null
            $log.Text = "已生成并插入（$engine）。本地图：$imgPath2"
            Start-Process $imgPath2
            return
        }
        $isCover = ($cboKind.SelectedIndex -eq 1)
        $imgDir = Join-Path $dir "images"
        $fname = "card-" + (Get-Date -Format "yyyyMMdd-HHmmss") + $(if ($isCover) { '-cover' } else { '' }) + ".png"

        $card = if ($isCover) {
            [ordered]@{ file = $fname; type = "cover"; width = 900; height = 383; kicker = "配图"; title = $title; sub = ($lines -join " · ") }
        } else {
            [ordered]@{ file = $fname; type = "card"; width = 1080; height = 480; title = $title; lines = $lines }
        }
        $spec = [ordered]@{ out = $imgDir; theme = [ordered]@{ primary = "#2F5D50"; accent = "#7FB069"; bg = "#F2F6F3" }; cards = @($card) }
        $specPath = Join-Path $dir "_card-spec.json"
        [System.IO.File]::WriteAllText($specPath, ($spec | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
        & powershell -NoProfile -ExecutionPolicy Bypass -File $CardsPs1 -SpecFile $specPath 2>&1 | Out-Null

        $imgPath = Join-Path $imgDir $fname
        if (-not (Test-Path $imgPath)) { throw "生成失败，没找到图片文件" }
        $script:lastUrl = $imgPath

        $json = & powershell -NoProfile -ExecutionPolicy Bypass -File $UploadPs1 -Paths $imgPath -Slug (Split-Path $dir -Leaf) -AsJson 2>&1
        $jsonText = ($json | Where-Object { $_ -match '^\s*[\{\[]' }) -join "`n"
        $items = $jsonText | ConvertFrom-Json
        if (-not $items) { throw "上传失败" }

        $mdLine = "![$title]($($items[0].Url))"
        $target = Insert-IntoArticle @($mdLine)
        & powershell -NoProfile -ExecutionPolicy Bypass -File $LayoutPs1 -Article $target -NoOpen 2>&1 | Out-Null

        $log.Text = "已生成并插入。本地图：$imgPath"
        Start-Process $imgPath
    } catch {
        $log.Text = "失败：" + $_.Exception.Message
    } finally {
        $btnMake.Enabled = $true; $btnMake.Text = "生 成 · 上 传 · 插 入"
    }
})

$btnPreview.Add_Click({
    if ($script:lastUrl -and $script:lastUrl -like "*") {
        if (Test-Path $script:lastUrl) { Start-Process $script:lastUrl }
        elseif ($script:lastUrl -match '^https?') { Start-Process $script:lastUrl }
        else { [void][System.Windows.Forms.MessageBox]::Show("还没有生成。") }
    } else { [void][System.Windows.Forms.MessageBox]::Show("还没有生成。") }
})

Refresh-Articles
Refresh-Positions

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
