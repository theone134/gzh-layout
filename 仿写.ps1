param(
    [switch]$Headless,
    [ValidateSet("analyze", "write", "both")][string]$Stage = "both",
    [string]$RefUrl = "",
    [string]$RefFile = "",
    [string]$BriefFile = "",
    [string]$ExtraFile = "",
    [string]$WorkDir = ""
)

# 仿写策划（两段式）
#   ① 分析：参考稿 → 结构拆解 + 素材清单（停住）
#   ② 写稿：结构 + 你的补充素材 → 初稿
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $Root "lib.ps1")

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Read-Utf8Body($Response) {
    $ms = New-Object System.IO.MemoryStream
    $Response.RawContentStream.Position = 0
    $Response.RawContentStream.CopyTo($ms)
    return [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
}

function Get-TextApi {
    $p = Join-Path $Root "ai-config.json"
    if (-not (Test-Path $p)) { throw "没有 ai-config.json，请先在「API 设置」里配置文本模型" }
    $c = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
    $key = Get-StoredApiKey $c.api_key_enc
    if (-not $key) { throw "文本模型 Key 解不出来，请重新在「API 设置」里填一次" }
    return @{ url = "$($c.base_url)".TrimEnd('/'); model = $c.model; key = $key }
}

function Invoke-Chat([string]$Prompt, [double]$Temp = 0.7, [int]$MaxTokens = 4000) {
    $api = Get-TextApi
    $payload = @{
        model       = $api.model
        messages    = @(@{ role = "user"; content = $Prompt })
        temperature = $Temp
        max_tokens  = $MaxTokens
    } | ConvertTo-Json -Depth 8 -Compress
    $r = Invoke-WebRequest -Uri "$($api.url)/chat/completions" -Method Post `
        -Headers @{ Authorization = "Bearer $($api.key)" } `
        -ContentType "application/json; charset=utf-8" `
        -Body ([System.Text.Encoding]::UTF8.GetBytes($payload)) `
        -TimeoutSec 300 -UseBasicParsing
    $j = (Read-Utf8Body $r) | ConvertFrom-Json
    $c = $j.choices[0].message.content
    if ($c -is [System.Array]) { $c = ($c | ForEach-Object { if ($_.text) { $_.text } else { "$_" } }) -join "" }
    return "$c"
}

function Get-ArticleText([string]$Url) {
    $ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add('User-Agent', $ua)
    $wc.Headers.Add('Accept-Language', 'zh-CN,zh;q=0.9')
    $bytes = $wc.DownloadData($Url)
    $html = [System.Text.Encoding]::UTF8.GetString($bytes)
    if ($html -match '环境异常') { throw "微信返回了验证页，换个时间再试，或把正文直接粘进来" }
    $s = $html.IndexOf('id="js_content"')
    if ($s -lt 0) { throw "没找到正文区，可能不是文章页" }
    $body = $html.Substring($s, [Math]::Min(400000, $html.Length - $s))
    $t = [regex]::Replace($body, '<(script|style)[\s\S]*?</\1>', '')
    $t = [regex]::Replace($t, '<[^>]+>', "`n")
    $t = [System.Net.WebUtility]::HtmlDecode($t)
    $lines = @()
    foreach ($l in ($t -split "`n")) {
        $l = $l.Trim()
        if ($l -and $lines -notcontains $l) { $lines += $l }
    }
    return ($lines -join "`n")
}

# ── ① 只做分析 ──
function Invoke-Analyze([string]$RefText, [string]$Brief, [string]$Out) {
    New-Item -ItemType Directory -Force -Path $Out | Out-Null
    $p1 = @"
你是公众号内容策划。下面是【参考文章】和【我的业务信息】。

请输出两部分，用 Markdown：

## 一、结构拆解
把参考文章拆成可以复用的模板。逐块写清楚：这一块的作用、写法、大概字数、用了什么视觉元素（标题样式 / 截图 / 卡片 / 分隔符）。最后给出一份「段落顺序清单」。

## 二、我还需要准备的素材
列出要写一篇同类文章还缺什么，分三档：
- 必须提供（没有就写不出来）
- 最好提供（有会更可信）
- 可选

每条要具体，比如「公众号菜单栏截图 1 张，要能看清'老师选课'入口」，不要写"相关截图"这种废话。每条前面加 [ ] 方便我勾选。

【参考文章】
$RefText

【我的业务信息】
$Brief
"@
    $analysis = Invoke-Chat $p1 0.4 3500
    $path = Join-Path $Out "结构分析与素材清单.md"
    [System.IO.File]::WriteAllText($path, $analysis, (New-Object System.Text.UTF8Encoding($false)))
    return $path
}

# ── ② 按清单写稿 ──
function Invoke-Write([string]$AnalysisPath, [string]$Brief, [string]$Extra, [string]$Out) {
    $analysis = [System.IO.File]::ReadAllText($AnalysisPath)
    $p2 = @"
下面是【结构模板与素材清单】和【我的业务信息】，以及我后来【补充的素材】。
请按这个结构写一篇属于我自己的完整公众号文章。

要求：
1. 严格套用结构的段落顺序，但不要抄袭参考文章的任何句子，只借结构。
2. 我补充素材里仍然没有的部分，用【待补：具体说明】标注，绝对不要编造事实、数字、截图。
3. 用 Markdown，## 作小标题，段落短，口语化但不油腻。
4. 开头要有能留住人的钩子，结尾要有行动引导。
5. 只输出文章本身。

【结构模板与素材清单】
$analysis

【我的业务信息】
$Brief

【我补充的素材】
$Extra
"@
    $article = Invoke-Chat $p2 0.75 4000
    $article = [regex]::Replace("$article", '^\s*```[a-zA-Z]*\s*\r?\n', '')
    $article = [regex]::Replace($article, '\r?\n```\s*$', '')
    $path = Join-Path $Out "article.md"
    [System.IO.File]::WriteAllText($path, $article.Trim() + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    return $path
}

# ── 无界面 ──
if ($Headless) {
    $ref = ""
    if ($RefFile -and (Test-Path $RefFile)) { $ref = [System.IO.File]::ReadAllText($RefFile) }
    elseif ($RefUrl) { $ref = Get-ArticleText $RefUrl }
    $brief = if ($BriefFile -and (Test-Path $BriefFile)) { [System.IO.File]::ReadAllText($BriefFile) } else { "" }
    $extra = if ($ExtraFile -and (Test-Path $ExtraFile)) { [System.IO.File]::ReadAllText($ExtraFile) } else { "" }
    if (-not $WorkDir) { $WorkDir = Join-Path $Root ("仿写-" + (Get-Date -Format "yyyyMMdd-HHmmss")) }
    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
    if ($Stage -in @("analyze", "both")) {
        $ap = Invoke-Analyze $ref $brief $WorkDir
        Write-Output "分析: $ap"
    }
    if ($Stage -in @("write", "both")) {
        $ap = Join-Path $WorkDir "结构分析与素材清单.md"
        if (-not (Test-Path $ap)) { throw "还没有分析结果，先跑 -Stage analyze" }
        $wp = Invoke-Write $ap $brief $extra $WorkDir
        Write-Output "初稿: $wp"
    }
    exit 0
}

# ── 界面 ──
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
Enable-DpiAware

function Col([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }
$Bg = Col "#1B1E24"; $PanelBg = Col "#23262D"; $LogBg = Col "#14161A"
$Fg = Col "#E6E8EB"; $Muted = Col "#828A96"; $Accent = Col "#07C160"; $Line = Col "#3A3F49"

$form = New-Object System.Windows.Forms.Form
$form.Text = "仿写策划"
$form.ClientSize = New-Object System.Drawing.Size(700, 700)
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox = $false
$form.StartPosition = "CenterScreen"
$form.BackColor = $Bg; $form.ForeColor = $Fg
$form.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$ico = Join-Path $Root "icon.ico"
if (Test-Path $ico) { try { $form.Icon = New-Object System.Drawing.Icon($ico) } catch {} }

function L($t, $x, $y, $w, $h, $sz, $c) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $t; $l.Location = New-Object System.Drawing.Point($x, $y); $l.Size = New-Object System.Drawing.Size($w, $h)
    $l.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", $sz); $l.ForeColor = $c
    $l.BackColor = [System.Drawing.Color]::Transparent
    return $l
}
function B($t, $x, $y, $w, $h) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $t; $b.Location = New-Object System.Drawing.Point($x, $y); $b.Size = New-Object System.Drawing.Size($w, $h)
    $b.FlatStyle = "Flat"; $b.Cursor = "Hand"
    $b.FlatAppearance.BorderColor = $Line; $b.FlatAppearance.BorderSize = 1
    $b.BackColor = $PanelBg; $b.ForeColor = $Fg
    $b.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
    return $b
}
function TB($x, $y, $w, $h, $multi, $sz) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point($x, $y); $t.Size = New-Object System.Drawing.Size($w, $h)
    $t.BackColor = $LogBg; $t.ForeColor = $Fg; $t.BorderStyle = "FixedSingle"
    $t.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", $sz)
    if ($multi) { $t.Multiline = $true; $t.ScrollBars = "Vertical" }
    return $t
}

$form.Controls.Add((L "仿写策划" 20 12 300 30 16 $Fg))
$form.Controls.Add((L "① 先分析  →  ② 你补素材  →  ③ 再写稿" 22 42 420 18 8 $Muted))

$form.Controls.Add((L "参考文章链接（可选）" 20 68 300 18 8 $Muted))
$txtUrl = TB 22 88 656 28 $false 10
$form.Controls.Add($txtUrl)

$form.Controls.Add((L "或者直接粘参考正文（可选）" 20 122 300 18 8 $Muted))
$txtRef = TB 22 142 656 74 $true 9
$form.Controls.Add($txtRef)

$form.Controls.Add((L "① 我的初步想法 / 业务信息（必填）" 20 222 400 18 8 $Muted))
$txtBrief = TB 22 242 656 110 $true 9
$form.Controls.Add($txtBrief)

$btnAnalyze = New-Object System.Windows.Forms.Button
$btnAnalyze.Text = "① 只做分析"
$btnAnalyze.Location = New-Object System.Drawing.Point(22, 360)
$btnAnalyze.Size = New-Object System.Drawing.Size(210, 40)
$btnAnalyze.FlatStyle = "Flat"; $btnAnalyze.FlatAppearance.BorderSize = 0
$btnAnalyze.BackColor = $Accent; $btnAnalyze.ForeColor = [System.Drawing.Color]::White
$btnAnalyze.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
$btnAnalyze.Cursor = "Hand"
$form.Controls.Add($btnAnalyze)

$lblState = L "还没分析" 244 368 434 24 9 $Muted
$form.Controls.Add($lblState)

$form.Controls.Add((L "③ 补充的素材（分析完把缺的东西填这里）" 20 410 500 18 8 $Muted))
$txtExtra = TB 22 430 656 96 $true 9
$form.Controls.Add($txtExtra)

$btnWrite = New-Object System.Windows.Forms.Button
$btnWrite.Text = "③ 按清单写稿"
$btnWrite.Location = New-Object System.Drawing.Point(22, 534)
$btnWrite.Size = New-Object System.Drawing.Size(210, 40)
$btnWrite.FlatStyle = "Flat"; $btnWrite.FlatAppearance.BorderSize = 0
$btnWrite.BackColor = (Col "#2C323A"); $btnWrite.ForeColor = $Muted
$btnWrite.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 10, [System.Drawing.FontStyle]::Bold)
$btnWrite.Cursor = "Hand"
$btnWrite.Enabled = $false
$form.Controls.Add($btnWrite)

$btnOpen = B "打开草稿目录" 244 534 130 40
$btnOpen.Enabled = $false
$form.Controls.Add($btnOpen)

$btnApi = B "API 设置" 548 534 130 40
$form.Controls.Add($btnApi)

$log = New-Object System.Windows.Forms.RichTextBox
$log.Location = New-Object System.Drawing.Point(22, 586)
$log.Size = New-Object System.Drawing.Size(656, 96)
$log.BackColor = $LogBg; $log.ForeColor = $Muted; $log.BorderStyle = "FixedSingle"
$log.ReadOnly = $true; $log.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
$log.Text = "第一步：填链接或正文 + 你的想法，点「① 只做分析」。"
$form.Controls.Add($log)

$script:workDir = ""
$script:analyzed = $false

$btnApi.Add_Click({ Start-Hidden (Join-Path $Root "API设置.ps1") | Out-Null })
$btnOpen.Add_Click({ if ($script:workDir -and (Test-Path $script:workDir)) { Start-Process explorer.exe $script:workDir } })

$btnAnalyze.Add_Click({
    if (-not $txtBrief.Text.Trim()) {
        [void][System.Windows.Forms.MessageBox]::Show("先写几句你的想法：做什么、给谁看、大概流程是什么。")
        return
    }
    $btnAnalyze.Enabled = $false; $btnAnalyze.Text = "分 析 中 …"
    try {
        $ref = ""
        if ($txtRef.Text.Trim()) { $ref = $txtRef.Text.Trim() }
        elseif ($txtUrl.Text.Trim()) {
            $log.Text = "正在抓取参考文章…"
            [System.Windows.Forms.Application]::DoEvents()
            $ref = Get-ArticleText $txtUrl.Text.Trim()
        }
        if (-not $ref) { $ref = "（没有参考文章，请自行判断这类内容的最佳结构）" }

        $script:workDir = Join-Path $Root ("仿写-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
        New-Item -ItemType Directory -Force -Path $script:workDir | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $script:workDir "brief.txt"), $txtBrief.Text, (New-Object System.Text.UTF8Encoding($false)))

        $log.Text = "正在拆解结构、列素材清单…"
        [System.Windows.Forms.Application]::DoEvents()
        $ap = Invoke-Analyze $ref $txtBrief.Text.Trim() $script:workDir

        $script:analyzed = $true
        $btnWrite.Enabled = $true
        $btnWrite.BackColor = $Accent; $btnWrite.ForeColor = [System.Drawing.Color]::White
        $btnOpen.Enabled = $true
        $lblState.Text = "分析完成  下一步：补素材后点 ③"
        $lblState.ForeColor = $Accent

        $md = [System.IO.File]::ReadAllText($ap)
        $need = [regex]::Matches($md, '\[ \]').Count
        $log.Text = "结构已拆好，清单里有 $need 条待准备项。`r`n文档已打开：结构分析与素材清单.md`r`n`r`n照着准备素材,准备好填进下面的「③ 补充的素材」。"
        Start-Process $ap
        Start-Process explorer.exe $script:workDir
    } catch {
        $log.Text = "分析失败：" + $_.Exception.Message
    }
    $btnAnalyze.Enabled = $true; $btnAnalyze.Text = "① 只做分析"
})

$btnWrite.Add_Click({
    if (-not $script:analyzed) { return }
    if (-not $txtExtra.Text.Trim()) {
        $r = [System.Windows.Forms.MessageBox]::Show("补充素材还是空的,现在写会留下很多【待补】标记。要继续吗？", "确认", "YesNo", "Question")
        if ($r -ne "Yes") { return }
    }
    $btnWrite.Enabled = $false; $btnWrite.Text = "写 稿 中 …"
    try {
        [System.IO.File]::WriteAllText((Join-Path $script:workDir "补充素材.txt"), $txtExtra.Text, (New-Object System.Text.UTF8Encoding($false)))
        $log.Text = "正在按结构写初稿…"
        [System.Windows.Forms.Application]::DoEvents()
        $ap = Join-Path $script:workDir "结构分析与素材清单.md"
        $wp = Invoke-Write $ap $txtBrief.Text.Trim() $txtExtra.Text.Trim() $script:workDir

        $log.Text = "初稿写好了：article.md，正在排版…"
        [System.Windows.Forms.Application]::DoEvents()
        Start-Hidden (Join-Path $Root "layout.ps1") ("-Article `"$($script:workDir)`" -NoOpen") | Out-Null
        Start-Sleep -Seconds 2
        $log.Text = "完成。`r`n$($script:workDir)`r`n`r`n剩下的【待补：…】是还没提供的素材，补上再点一次 ③ 就会重写整篇。"
        Start-Process $wp
    } catch {
        $log.Text = "写稿失败：" + $_.Exception.Message
    }
    $btnWrite.Enabled = $true; $btnWrite.Text = "③ 按清单写稿"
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
