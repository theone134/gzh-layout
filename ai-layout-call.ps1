param(
    [Parameter(Mandatory = $true)][string]$PromptFile,
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$ConfigPath = ""
)

# 排版助手的模型调用层：把「当前主题 + 文章 + 用户要求」发给模型，拿回一版新主题 YAML。
# 成功：写 <OutDir>\reply.txt，退出码 0
# 失败：写 <OutDir>\_error.txt，退出码 1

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

function Read-Utf8Body($Response) {
    $ms = New-Object System.IO.MemoryStream
    $Response.RawContentStream.Position = 0
    $Response.RawContentStream.CopyTo($ms)
    return [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
}

if (-not (Test-Path $ConfigPath)) { Fail "还没有配置 API。" }
$cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$baseUrl = "$($cfg.base_url)".Trim()
$model   = "$($cfg.model)".Trim()

$apiKey = ""
if ($cfg.api_key_enc) {
    try {
        $enc = [Convert]::FromBase64String($cfg.api_key_enc)
        $plain = [System.Security.Cryptography.ProtectedData]::Unprotect(
            $enc, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        $apiKey = [System.Text.Encoding]::UTF8.GetString($plain)
    } catch { $apiKey = "" }
}
if ([string]::IsNullOrWhiteSpace($apiKey)) { Fail "API Key 是空的或解密失败。" }

if (-not (Test-Path $PromptFile)) { Fail "找不到要求文件：$PromptFile" }
$userPrompt = (Get-Content $PromptFile -Raw -Encoding UTF8).Trim()
if ([string]::IsNullOrWhiteSpace($userPrompt)) { Fail "要求是空的。" }

$systemPrompt = @"
你是微信公众号视觉设计师，工作对象是「排版主题」的 YAML 配置，不是写文章。

你会收到三块内容：当前主题的 YAML、文章正文、用户的修改要求。

输出规则（必须严格遵守）：
1. 只输出「要改的部分」，不要输出整份主题。格式固定为下面这种小 YAML：
   description: 一句话说明这版改了什么
   variables:
     primary-color: '#2F5D50'
   styles:
     h2: 'font-size:19px; color:{primary-color};'
2. 顶层可以有 description、variables、styles 三个块，都可以省略；用户没提到的块就别写。
3. 不要输出 name、skeleton、sort_order、when_to_use 这些字段，它们由程序保留。
4. variables 里优先修改已存在的键；确实需要新键时，必须同时出现在 styles 的 {引用} 里。
5. styles 的键只能是这些之一：h1 h2 h3 h4 p strong em a blockquote ul ol li hr img figcaption code pre table th td；值是一段 CSS 声明，用分号分隔，可用 {变量名} 引用 variables。
6. 微信正文只支持内联样式。禁止出现：@media、@import、@font-face、外链字体、position:fixed、position:absolute、z-index、动画。
7. 颜色统一用 #RRGGBB 形式。
8. 改动要克制：只动用户明确提到的维度。用户说「整体换风格」时才同时调整配色和字体。
9. 所有值都要用单引号包起来，YAML 缩进两个空格，不要用 Tab。
10. 不要输出任何解释文字，不要用 ``` 代码块围栏。
"@

$uri = $baseUrl.TrimEnd('/')
if ($uri -notmatch '/chat/completions$') { $uri = "$uri/chat/completions" }

$payload = @{
    model       = $model
    messages    = @(
        @{ role = "system"; content = $systemPrompt },
        @{ role = "user";   content = $userPrompt }
    )
    temperature = 0.4
    max_tokens  = 4000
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
            $detail = $sr.ReadToEnd(); $sr.Dispose()
        }
    } catch {}
    Fail "调用失败（$uri）`r`n$($_.Exception.Message)`r`n$detail"
}

try { $resp = $jsonText | ConvertFrom-Json } catch { Fail "返回不是合法 JSON。`r`n$jsonText" }

$content = $null
try { $content = $resp.choices[0].message.content } catch {}
if (-not $content) { Fail "返回里没有内容。`r`n$jsonText" }
if ($content -is [System.Array]) {
    $content = ($content | ForEach-Object { if ($_.text) { $_.text } else { "$_" } }) -join ""
}

[System.IO.File]::WriteAllText((Join-Path $OutDir "reply.txt"), "$content", (New-Object System.Text.UTF8Encoding($false)))
Remove-Item (Join-Path $OutDir "_error.txt") -Force -ErrorAction SilentlyContinue
Write-Output "ok"
exit 0
