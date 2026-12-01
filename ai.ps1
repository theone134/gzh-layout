param(
    [Parameter(Mandatory = $true)][string]$PromptFile,
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$Style = "干货",
    [int]$Length = 1500,
    [string]$ConfigPath = ""
)

# 一句话 → 公众号 Markdown。由 ai-writer.ps1 以子进程方式调用，也可单独命令行跑。
# 成功：写出 <OutDir>\article.md，退出码 0
# 失败：写出 <OutDir>\_error.txt，退出码 1

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Security

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = Join-Path $ScriptDir "ai-config.json" }

function Fail([string]$msg) {
    try {
        [System.IO.File]::WriteAllText((Join-Path $OutDir "_error.txt"), $msg, (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
    Write-Output $msg
    exit 1
}

# 把响应体按 UTF-8 读出来。DeepSeek 等接口的 Content-Type 不带 charset，
# 直接让 Invoke-RestMethod 解析会把中文按 ISO-8859-1 解成乱码。
function Read-Utf8Body($Response) {
    $ms = New-Object System.IO.MemoryStream
    $Response.RawContentStream.Position = 0
    $Response.RawContentStream.CopyTo($ms)
    return [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
}

# ── 读配置 ──
if (-not (Test-Path $ConfigPath)) { Fail "还没有配置 API。请先在「API 设置」里填地址、模型和 Key。" }
try {
    $cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
} catch {
    Fail "配置文件读不了：$($_.Exception.Message)"
}

$baseUrl = "$($cfg.base_url)".Trim()
$model   = "$($cfg.model)".Trim()
if ([string]::IsNullOrWhiteSpace($baseUrl)) { Fail "API 地址是空的。" }
if ([string]::IsNullOrWhiteSpace($model))   { Fail "模型名是空的。" }

$apiKey = ""
if ($cfg.api_key_enc) {
    try {
        $enc   = [Convert]::FromBase64String($cfg.api_key_enc)
        $plain = [System.Security.Cryptography.ProtectedData]::Unprotect(
            $enc, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        $apiKey = [System.Text.Encoding]::UTF8.GetString($plain)
    } catch { $apiKey = "" }
}
if ([string]::IsNullOrWhiteSpace($apiKey)) { Fail "API Key 是空的，或者解密失败（换了电脑/用户需要重新填一次）。" }

# ── 读选题 ──
if (-not (Test-Path $PromptFile)) { Fail "找不到选题文件：$PromptFile" }
$topic = (Get-Content $PromptFile -Raw -Encoding UTF8).Trim()
if ([string]::IsNullOrWhiteSpace($topic)) { Fail "选题是空的。" }

# ── 组装提示词 ──
$styleHint = switch ($Style) {
    "故事" { "文体是叙事：从一个具体的人或场景切入，用故事推进，观点藏在情节里。少讲道理，多给画面和对话。" }
    "观点" { "文体是评论：开头就亮明立场，用一个反常识的判断立住，然后用理由和例子把对手的反驳也接住，结尾收在一句可以被引用的话上。" }
    default { "文体是干货：讲清一件事怎么做。多用步骤、清单、对比，每个方法后面跟一个上手就能用的动作。" }
}

$systemPrompt = @"
你是一位资深微信公众号作者，擅长把一句话选题写成读者愿意读完的文章。

硬性要求：
1. 只输出 Markdown 正文。不要解释，不要前言，不要用 ``` 代码块围栏包裹全文。
2. 第一行必须是 "# 标题"，标题不超过 25 个汉字，要有具体信息量。禁止"震惊""必看""揭秘""看完我沉默了"这类标题党。
3. 结构按下面写：
   - 开头一段导语（2-3 句），直接给一个具体场景或反常识的结论，不要"随着……的发展"这种开场。
   - 3-5 个 "## " 二级小标题，每个小标题下 2-4 段。
   - 至少 1 处金句，写成 "> 句子 —— 出处"（出处可以是"某位产品经理"这类泛指，不要伪造具体名人名言）。
   - 至少 1 处列表，写成 "- **标签**：说明"。
   - 加粗用于关键词，每段最多 2 处。
   - 结尾一段收束，不要写"点赞关注""转发给需要的人"。
4. 语言口语化，长短句交替，多用具体例子和数字。禁用"首先/其次/最后""综上所述""赋能""抓手""闭环""底层逻辑"。
5. 不要编造统计数字、机构名、研究结论。需要举例就用可验证的常识，或写成"我见过一个……"的经验叙述。
6. 全文控制在目标字数 ±15%。
"@

$userPrompt = @"
选题：$topic

$styleHint

目标字数：$Length 字
"@

# ── 调用 ──
$uri = $baseUrl.TrimEnd('/')
if ($uri -notmatch '/chat/completions$') { $uri = "$uri/chat/completions" }

$payload = @{
    model       = $model
    messages    = @(
        @{ role = "system"; content = $systemPrompt },
        @{ role = "user";   content = $userPrompt }
    )
    temperature = 0.7
    max_tokens  = [Math]::Max(2048, [int]($Length * 2))
} | ConvertTo-Json -Depth 10 -Compress

try {
    $webResp = Invoke-WebRequest -Uri $uri -Method Post `
        -Headers @{ Authorization = "Bearer $apiKey" } `
        -ContentType "application/json; charset=utf-8" `
        -Body ([System.Text.Encoding]::UTF8.GetBytes($payload)) `
        -TimeoutSec 240 -UseBasicParsing
    $jsonText = Read-Utf8Body $webResp
} catch {
    $detail = ""
    try {
        if ($_.Exception.Response) {
            $sr = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $detail = $sr.ReadToEnd()
            $sr.Dispose()
        } elseif ($_.ErrorDetails -and $_.ErrorDetails.Message) {
            $detail = $_.ErrorDetails.Message
        }
    } catch {}
    Fail "调用失败（$uri）`r`n$($_.Exception.Message)`r`n$detail"
}

try {
    $resp = $jsonText | ConvertFrom-Json
} catch {
    Fail "接口返回的不是合法 JSON：`r`n$($jsonText.Substring(0, [Math]::Min(500, $jsonText.Length)))"
}

$content = $null
try { $content = $resp.choices[0].message.content } catch {}
if (-not $content) { Fail "返回里没有内容。原始响应：`r`n$jsonText" }

# 有些兼容接口把 content 返回成分段数组
if ($content -is [System.Array]) {
    $content = ($content | ForEach-Object { if ($_.text) { $_.text } else { "$_" } }) -join ""
}

$text = "$content".Trim()

# 去掉可能的代码块围栏
$text = [regex]::Replace($text, '^\s*```[a-zA-Z]*\s*\r?\n', '')
$text = [regex]::Replace($text, '\r?\n```\s*$', '')

# 去掉正文前的解释性废话，从第一个 # 标题开始
$idx = $text.IndexOf("# ")
if ($idx -gt 0) { $text = $text.Substring($idx) }

# 没有标题就补一个
if ($text -notmatch '^#\s+\S') {
    $firstLine = ($text -split "\r?\n" | Where-Object { $_.Trim() } | Select-Object -First 1)
    if ($firstLine) { $text = "# " + $firstLine.TrimStart('#', ' ') + "`r`n`r`n" + $text }
}

$text = $text.Trim() + "`r`n"

Remove-Item (Join-Path $OutDir "_error.txt") -Force -ErrorAction SilentlyContinue
[System.IO.File]::WriteAllText((Join-Path $OutDir "article.md"), $text, (New-Object System.Text.UTF8Encoding($false)))

$meta = [ordered]@{
    style      = $Style
    length     = $Length
    model      = $model
    base_url   = $baseUrl
    created_at = (Get-Date).ToString("s")
    topic      = $topic
}
[System.IO.File]::WriteAllText((Join-Path $OutDir "meta.json"), ($meta | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))

# ── 配图建议：再调一次模型，产出 3-5 条（失败不影响正文）──
try {
    $sugPrompt = @"
你是公众号视觉编辑。下面是文章全文，请规划整套配图。

输出 5-8 个对象，必须包含：
- 恰好 1 个 type="cover"（头图，anchor 必须是空字符串）
- 3-6 个 type="photo"（正文配图，anchor 填所在小标题原文，不要带 ## 号）
- 1-2 个 type="divider"（分隔符，anchor 填它要插在哪个小标题之前，不要带 ## 号）

每个对象的字段固定为：
- type: cover / photo / divider
- anchor: 见上
- caption: 中文图注，不超过 12 个字
- prompt: 英文生图提示词，一句话写清画面主体、环境、光线、氛围。禁止要求画面里出现文字、水印、logo。

构图要求（很重要，图会被裁切）：
- cover：宽幅海报构图，主体放在画面中央偏右，左侧留出干净区域给标题。
- photo：单主体、居中，不要贴边。
- divider：单独的极简图形，放在画面正中，四周留大片空白。

每个 prompt 结尾统一追加：cinematic photography, soft natural light, keep the main subject within the central 70 percent of the frame, no text, no letters, no watermark

只输出 JSON 数组，不要任何解释，不要代码块围栏。

文章：
$text
"@

    $payload2 = @{
        model       = $model
        messages    = @(@{ role = "user"; content = $sugPrompt })
        temperature = 0.5
        max_tokens  = 1500
    } | ConvertTo-Json -Depth 8 -Compress

    $r2 = Invoke-WebRequest -Uri $uri -Method Post `
        -Headers @{ Authorization = "Bearer $apiKey" } `
        -ContentType "application/json; charset=utf-8" `
        -Body ([System.Text.Encoding]::UTF8.GetBytes($payload2)) `
        -TimeoutSec 180 -UseBasicParsing
    $j2 = (Read-Utf8Body $r2) | ConvertFrom-Json
    $c2 = $j2.choices[0].message.content
    if ($c2 -is [System.Array]) { $c2 = ($c2 | ForEach-Object { if ($_.text) { $_.text } else { "$_" } }) -join "" }
    $c2 = "$c2"
    $lb = $c2.IndexOf("[")
    $rb = $c2.LastIndexOf("]")
    if ($lb -ge 0 -and $rb -gt $lb) { $c2 = $c2.Substring($lb, $rb - $lb + 1) }

    $list = $c2 | ConvertFrom-Json
    $out = @()
    $n = 0
    foreach ($it in $list) {
        $n++
        $out += [ordered]@{
            id      = $n
            anchor  = "$($it.anchor)".Trim()
            type    = $(if ($it.type) { "$($it.type)".Trim().ToLower() } else { "photo" })
            caption = "$($it.caption)".Trim()
            prompt  = "$($it.prompt)".Trim()
            status  = "pending"
            url     = ""
            file    = ""
        }
    }
    if ($out.Count -gt 0) {
        $sug = [ordered]@{
            generated_at = (Get-Date).ToString("s")
            model        = $model
            suggestions  = $out
        }
        [System.IO.File]::WriteAllText((Join-Path $OutDir "配图建议.json"),
            ($sug | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))

        $sb = New-Object System.Text.StringBuilder
        [void]$sb.AppendLine("# 配图建议")
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("共 $($out.Count) 张。英文提示词可以直接改，改完在「配图工作台」里生成。")
        foreach ($o in $out) {
            $pos = if ($o.anchor) { "放在「$($o.anchor)」小节末尾" } else { "放在导语之后" }
            [void]$sb.AppendLine("")
            [void]$sb.AppendLine("## $($o.id). $($o.caption)")
            [void]$sb.AppendLine("")
            [void]$sb.AppendLine("- 位置：$pos")
            [void]$sb.AppendLine("- 提示词：$($o.prompt)")
        }
        [System.IO.File]::WriteAllText((Join-Path $OutDir "配图建议.md"),
            $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
        Write-Output "suggestions:$($out.Count)"
    } else {
        Write-Output "suggestions:0"
    }
} catch {
    Write-Output "suggestions:0"
}
Write-Output "ok"
exit 0
