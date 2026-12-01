Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ── 高分屏：声明 DPI 感知 + 按真实 DPI 等比缩放 ──


$Root      = Split-Path -Parent $MyInvocation.MyCommand.Path

. (Join-Path $Root "lib.ps1")
Enable-DpiAware
$GenPs1    = Join-Path $Root "gen-image.ps1"
$UploadPs1 = Join-Path $Root "upload.ps1"
$LayoutPs1 = Join-Path $Root "layout.ps1"

function Col([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }
$Bg = Col "#1B1E24"; $PanelBg = Col "#23262D"; $LogBg = Col "#14161A"
$Fg = Col "#E6E8EB"; $Muted = Col "#828A96"; $Accent = Col "#07C160"; $Danger = Col "#E05A4E"; $Line = Col "#3A3F49"

$script:dir  = $null
$script:sug  = $null
$script:busy = $false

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
    $b.FlatAppearance.MouseOverBackColor = (Col "#2C323A")
    return $b
}

# ── 窗体 ──
# 无控制台启动另一个脚本：CreateNoWindow 不会先弹出黑框
$form = New-Object System.Windows.Forms.Form
$form.Text = "配图工作台"
$form.ClientSize = New-Object System.Drawing.Size(780, 610)
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox = $false
$form.StartPosition = "CenterScreen"
$form.BackColor = $Bg; $form.ForeColor = $Fg
$form.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$ico = Join-Path $Root "icon.ico"
if (Test-Path $ico) { try { $form.Icon = New-Object System.Drawing.Icon($ico) } catch {} }

$form.Controls.Add((New-UiLabel "配图工作台" 20 12 300 28 16 $Fg -Bold))
$form.Controls.Add((New-UiLabel "勾选要生成的条目 → 改提示词 → 生成后自动插到对应小节" 22 42 560 18 8 $Muted))

$form.Controls.Add((New-UiLabel "稿件" 20 70 40 20 9 $Muted))
$cboDir = New-Object System.Windows.Forms.ComboBox
$cboDir.DropDownStyle = "DropDownList"; $cboDir.FlatStyle = "Flat"
$cboDir.BackColor = $PanelBg; $cboDir.ForeColor = $Fg
$cboDir.Location = New-Object System.Drawing.Point(62, 66); $cboDir.Size = New-Object System.Drawing.Size(400, 28)
$form.Controls.Add($cboDir)

$btnReload = New-UiButton "刷新" 472 66 88 28
$btnApi = New-UiButton "API 设置" 568 66 92 28
$gt = Join-Path $Root "API设置.ps1"
$btnApi.Add_Click({
    if (Test-Path $gt) { Start-Hidden $gt | Out-Null }
})
$form.Controls.Add($btnReload)
$form.Controls.Add($btnApi)

$lv = New-Object System.Windows.Forms.ListView
$lv.Location = New-Object System.Drawing.Point(20, 106)
$lv.Size = New-Object System.Drawing.Size(740, 210)
$lv.View = "Details"; $lv.CheckBoxes = $true
$lv.FullRowSelect = $true; $lv.GridLines = $false
$lv.BackColor = $LogBg; $lv.ForeColor = $Fg
$lv.BorderStyle = "FixedSingle"
$lv.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
[void]$lv.Columns.Add("状态", 74)
[void]$lv.Columns.Add("类型", 62)
[void]$lv.Columns.Add("位置", 176)
[void]$lv.Columns.Add("图注", 168)
[void]$lv.Columns.Add("提示词（截断）", 250)
$form.Controls.Add($lv)

$form.Controls.Add((New-UiLabel "选中行的提示词（英文，直接改）" 20 324 400 18 8 $Muted))
$txtPrompt = New-Object System.Windows.Forms.TextBox
$txtPrompt.Multiline = $true; $txtPrompt.ScrollBars = "Vertical"; $txtPrompt.WordWrap = $true
$txtPrompt.BackColor = $LogBg; $txtPrompt.ForeColor = $Fg; $txtPrompt.BorderStyle = "FixedSingle"
$txtPrompt.Font = New-Object System.Drawing.Font("Consolas", 9)
$txtPrompt.Location = New-Object System.Drawing.Point(20, 346); $txtPrompt.Size = New-Object System.Drawing.Size(740, 92)
$form.Controls.Add($txtPrompt)

$btnSavePrompt = New-UiButton "保存到该条" 20 444 140 32
$btnRestore = New-UiButton "恢复原提示词" 172 444 140 32
$form.Controls.AddRange(@($btnSavePrompt, $btnRestore))

$btnGenSel = New-Object System.Windows.Forms.Button
$btnGenSel.Text = "生 成 勾 选 项"
$btnGenSel.Location = New-Object System.Drawing.Point(20, 486); $btnGenSel.Size = New-Object System.Drawing.Size(520, 44)
$btnGenSel.FlatStyle = "Flat"; $btnGenSel.FlatAppearance.BorderSize = 0
$btnGenSel.BackColor = $Accent; $btnGenSel.ForeColor = [System.Drawing.Color]::White
$btnGenSel.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 12, [System.Drawing.FontStyle]::Bold)
$btnGenSel.Cursor = "Hand"
$form.Controls.Add($btnGenSel)

$btnPreview = New-UiButton "打开预览" 556 486 100 44
$btnOpenFolder = New-UiButton "打开目录" 664 486 96 44
$form.Controls.AddRange(@($btnPreview, $btnOpenFolder))

$status = New-Object System.Windows.Forms.Label
$status.Location = New-Object System.Drawing.Point(20, 540); $status.Size = New-Object System.Drawing.Size(740, 48)
$status.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$status.ForeColor = $Muted; $status.BackColor = $LogBg
$status.Text = "就绪"
$form.Controls.Add($status)

# ── 数据 ──
function Get-SugPath([string]$dir) { return (Join-Path $dir "配图建议.json") }

function Load-Suggestions([string]$dir) {
    $p = Get-SugPath $dir
    if (-not (Test-Path $p)) { return $null }
    try { return (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Save-Suggestions {
    if (-not $script:sug) { return }
    $p = Get-SugPath $script:dir
    $script:sug.generated_at = (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json).generated_at
    [System.IO.File]::WriteAllText($p, ($script:sug | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
}

function Refresh-List {
    $lv.Items.Clear()
    if (-not $script:sug) { return }
    foreach ($s in $script:sug.suggestions) {
        $stateText = switch ($s.status) {
            "done"    { "已生成" }
            "failed"  { "失败" }
            default   { "待生成" }
        }
        $posText = if ($s.anchor) { $s.anchor } else { "（导语之后）" }
        $trunc = "$($s.prompt)"
        if ($trunc.Length -gt 60) { $trunc = $trunc.Substring(0, 60) + "…" }
        $typeText = switch ("$($s.type)") {
            "cover"   { "头图" }
            "divider" { "分隔符" }
            "icon"    { "装饰" }
            default   { "配图" }
        }
        $it = New-Object System.Windows.Forms.ListViewItem($stateText)
        [void]$it.SubItems.Add($typeText)
        [void]$it.SubItems.Add($posText)
        [void]$it.SubItems.Add("$($s.caption)")
        [void]$it.SubItems.Add($trunc)
        $it.Tag = $s.id
        $it.Checked = ($s.status -ne "done")
        if ($s.status -eq "done") { $it.ForeColor = $Accent }
        else { $it.ForeColor = $Fg }
        [void]$lv.Items.Add($it)
    }
}

function Get-SelectedItem {
    if ($lv.SelectedItems.Count -eq 0) { return $null }
    $id = [int]$lv.SelectedItems[0].Tag
    return ($script:sug.suggestions | Where-Object { $_.id -eq $id } | Select-Object -First 1)
}


function Refresh-Articles {
    $cboDir.Items.Clear()
    foreach ($d in Get-ChildItem $Root -Directory | Sort-Object LastWriteTime -Descending) {
        if (Test-Path (Join-Path $d.FullName "article.md")) { [void]$cboDir.Items.Add($d.Name) }
    }
    if ($cboDir.Items.Count -gt 0) { $cboDir.SelectedIndex = 0 }
}

function Load-Current {
    if ($cboDir.SelectedIndex -lt 0) { return }
    $script:dir = Join-Path $Root $cboDir.SelectedItem.ToString()
    $script:sug = Load-Suggestions $script:dir
    if (-not $script:sug) {
        $status.Text = "这篇还没有配图建议。请在「AI 写一篇」里重新生成，或手动创建 配图建议.json。"
        $status.ForeColor = $Danger
        $lv.Items.Clear()
        return
    }
    $status.ForeColor = $Muted
    $status.Text = "共 $($script:sug.suggestions.Count) 条建议"
    Refresh-List
}

# ── 事件 ──
$cboDir.Add_SelectedIndexChanged({ Load-Current })
$btnReload.Add_Click({ Load-Current })

$lv.Add_SelectedIndexChanged({
    $s = Get-SelectedItem
    if ($s) { $txtPrompt.Text = "$($s.prompt)" }
})

$btnSavePrompt.Add_Click({
    $s = Get-SelectedItem
    if (-not $s) { [void][System.Windows.Forms.MessageBox]::Show("先在列表里选一行。"); return }
    $s.prompt = $txtPrompt.Text.Trim()
    Save-Suggestions
    Refresh-List
    $status.Text = "第 $($s.id) 条提示词已保存"
    $status.ForeColor = $Accent
})

$btnRestore.Add_Click({ Load-Current })

$btnPreview.Add_Click({
    if (-not $script:dir) { return }
    $p = Join-Path $script:dir "render.json"
    if (Test-Path $p) {
        try { $pv = (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json).preview; if ($pv -and (Test-Path $pv)) { Start-Process $pv; return } } catch {}
    }
    $fallback = Join-Path $script:dir "预览.html"
    if (Test-Path $fallback) { Start-Process $fallback }
    else { [void][System.Windows.Forms.MessageBox]::Show("还没有排版产物，先生成一张图。") }
})

$btnOpenFolder.Add_Click({
    if ($script:dir) { Start-Process explorer.exe $script:dir }
})

$btnGenSel.Add_Click({
    if ($script:busy) { return }
    if (-not $script:sug) { return }
    $targets = @()
    foreach ($it in $lv.CheckedItems) {
        $id = [int]$it.Tag
        $s = $script:sug.suggestions | Where-Object { $_.id -eq $id } | Select-Object -First 1
        if ($s) { $targets += $s }
    }
    if ($targets.Count -eq 0) { [void][System.Windows.Forms.MessageBox]::Show("先勾选要生成的条目。"); return }

    $script:busy = $true
    $btnGenSel.Enabled = $false
    $btnGenSel.Text = "生 成 中 …"

    $okCount = 0; $failCount = 0
    $idx = 0
    foreach ($s in $targets) {
        $idx++
        $status.ForeColor = $Muted
        $status.Text = "第 $idx / $($targets.Count) 张：正在生成…`r`n（免费额度约 45 秒一张，请耐心等）"
        [System.Windows.Forms.Application]::DoEvents()

        try {
            $imgDir = Join-Path $script:dir "images"
            New-Item -ItemType Directory -Force -Path $imgDir | Out-Null
            $fname = "sug-$($s.id)-" + (Get-Date -Format "HHmmss") + ".png"
            $imgPath = Join-Path $imgDir $fname

            $kind = if ($s.type) { "$($s.type)".ToLower() } else { "photo" }
            $engine = & powershell -NoProfile -ExecutionPolicy Bypass -File $GenPs1 -Prompt "$($s.prompt)" -OutFile $imgPath -Kind $kind 2>&1
            if (-not (Test-Path $imgPath)) { throw "生成失败：$($engine -join ' ')" }

            $status.Text = "第 $idx / $($targets.Count) 张：正在上传…"
            [System.Windows.Forms.Application]::DoEvents()

            $one = & powershell -NoProfile -ExecutionPolicy Bypass -File $UploadPs1 -Paths $imgPath -Slug (Split-Path $script:dir -Leaf) -AsJson 2>&1
            $jt = ($one | Where-Object { $_ -match '^\s*[\{\[]' }) -join "`n"
            if (-not $jt) { throw "上传失败：$($one -join ' ')" }
            $up = $jt | ConvertFrom-Json

            $anchorVal = if ($s.anchor) { $s.anchor } else { "" }
            if ($kind -eq "cover") {
                # 头图不进正文，只上传
            } elseif ($kind -eq "divider") {
                $line = "<img src=`"$($up.Url)`" style=`"width:100%;display:block;margin:28px auto;`">"
                Insert-IntoArticle -Dir $script:dir -Anchor $anchorVal -Lines @($line) | Out-Null
            } elseif ($kind -eq "icon") {
                $line = "<img src=`"$($up.Url)`" style=`"width:56px;height:56px;vertical-align:middle;margin-right:8px;`">"
                Insert-IntoArticle -Dir $script:dir -Anchor $anchorVal -Lines @($line) | Out-Null
            } else {
                $line = "![$($s.caption)]($($up.Url))"
                Insert-IntoArticle -Dir $script:dir -Anchor $anchorVal -Lines @($line) | Out-Null
            }

            $s.status = "done"
            $s.url = $up.Url
            $s.file = $imgPath
            Save-Suggestions
            $okCount++
        } catch {
            $s.status = "failed"
            Save-Suggestions
            $failCount++
            $status.Text = "第 $idx 张失败：$($_.Exception.Message)"
            [System.Windows.Forms.Application]::DoEvents()
        }
        Refresh-List
    }

    $status.Text = "完成：成功 $okCount 张，失败 $failCount 张。正在重新排版…"
    [System.Windows.Forms.Application]::DoEvents()

    if ($okCount -gt 0) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $LayoutPs1 -Article $script:dir -NoOpen 2>&1 | Out-Null
        $status.Text = "完成：成功 $okCount 张，失败 $failCount 张。已重新排版。"
        $status.ForeColor = $Accent
    } else {
        $status.ForeColor = $Danger
    }

    $btnGenSel.Enabled = $true
    $btnGenSel.Text = "生 成 勾 选 项"
    $script:busy = $false
})

# 关闭时如果跑过生成，打开预览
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

Refresh-Articles
Load-Current
[void]$form.ShowDialog()
