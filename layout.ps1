<#
  公众号排版 —— 一条命令把 Markdown 稿子排成「可直接粘进公众号后台」的 HTML
  纯本地运行：不联网、不需要 AppID/AppSecret、不上传任何内容。

  用法：
    .\排版.ps1                          # 排「示例文章」目录
    .\排版.ps1 -Article .\我的稿子       # 排指定目录（目录里要有 article.md）
    .\排版.ps1 -Article .\我的稿子\article.md -Theme 资讯 -Scheme 墨绿
    .\排版.ps1 -Article .\我的稿子 -NoOpen   # 不自动打开预览
#>
param(
    [Parameter(Position = 0)][string]$Article = "",
    [string]$Theme = "",
    [string]$Scheme = "",
    [switch]$NoOpen
)

$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$Root   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Engine = Join-Path $Root "_tools\wechat-article-skills\skills\aws-wechat-article-formatting\scripts\format.py"

if (-not (Test-Path $Engine)) {
    Write-Host "找不到排版引擎：$Engine" -ForegroundColor Red
    Write-Host "请先执行：git clone https://github.com/aiworkskills/wechat-article-skills.git `"$Root\_tools\wechat-article-skills`"" -ForegroundColor Yellow
    exit 1
}

# ── 定位稿件 ──
if ([string]::IsNullOrWhiteSpace($Article)) { $Article = Join-Path $Root "示例文章" }

if (Test-Path $Article -PathType Container) {
    $md = Join-Path (Resolve-Path $Article).Path "article.md"
    $dir = (Resolve-Path $Article).Path
} elseif (Test-Path $Article -PathType Leaf) {
    $md = (Resolve-Path $Article).Path
    $dir = Split-Path -Parent $md
} else {
    Write-Host "找不到：$Article" -ForegroundColor Red; exit 1
}

if (-not (Test-Path $md)) {
    Write-Host "目录里没有 article.md：$dir" -ForegroundColor Red; exit 1
}

$outHtml    = Join-Path $dir "article.html"
$outPreview = Join-Path $dir "预览.html"

# ── 调用引擎（工作目录固定在根，方便读到 .aws-article/config.yaml）──
# format.py 不读全局配置里的配色默认值，只认 --scheme 或单篇 article.yaml。
# 这里补一层：没显式传配色、且用的是内置模版时，读 .aws-article/config.yaml 的默认配色。
$builtinThemes = @('亲和', '资讯', '书卷', '杂志')
if ([string]::IsNullOrWhiteSpace($Scheme) -and ($Theme -eq "" -or $builtinThemes -contains $Theme)) {
    $cfgPath = Join-Path $Root ".aws-article\config.yaml"
    if (Test-Path $cfgPath) {
        $cfgText = Get-Content $cfgPath -Raw -Encoding UTF8
        $m = [regex]::Match($cfgText, '(?m)^default_format_scheme:\s*\r?\n\s*-\s*(\S+)')
        if ($m.Success) { $Scheme = $m.Groups[1].Value.Trim() }
    }
}
# ── 小标题卡片：每个 ## 下面的正文包进圆角底色卡片 ──
$CardEnabled = $true
$CardStyle   = "background:#F7F8FA; border:1px solid #E8ECF1; border-radius:16px; padding:16px 18px 0; margin:0 0 26px;"
$cardCfg = Join-Path $Root ".aws-article\config.yaml"
if (Test-Path $cardCfg) {
    $ct = Get-Content $cardCfg -Raw -Encoding UTF8
    $mOn = [regex]::Match($ct, '(?m)^card_sections:\s*(\S+)')
    if ($mOn.Success -and $mOn.Groups[1].Value -match '^(false|no|off|0)$') { $CardEnabled = $false }

    $bg = "#F7F8FA"; $radius = "16"; $pad = "16px 18px 0"; $bd = "1px solid #E8ECF1"
    $mBg = [regex]::Match($ct, "(?m)^card_background:\s*['`"]?([^'`"\r\n]+)")
    if ($mBg.Success) { $bg = $mBg.Groups[1].Value.Trim() }
    $mR = [regex]::Match($ct, '(?m)^card_radius:\s*(\d+)')
    if ($mR.Success) { $radius = $mR.Groups[1].Value }
    $mP = [regex]::Match($ct, "(?m)^card_padding:\s*['`"]?([^'`"\r\n]+)")
    if ($mP.Success) { $pad = $mP.Groups[1].Value.Trim() }

    $mBd = [regex]::Match($ct, "(?m)^card_border:\s*['`"]?([^'`"\r\n]+)")
    if ($mBd.Success) { $bd = $mBd.Groups[1].Value.Trim() }
    $CardStyle = "background:$bg; border:$bd; border-radius:${radius}px; padding:$pad; margin:0 0 26px;"

    # 卡片点缀：顶边或左边加一条主题色
    $acc = "none"; $accColor = "#07C160"
    $mA = [regex]::Match($ct, '(?m)^card_accent:\s*(\S+)')
    if ($mA.Success) { $acc = $mA.Groups[1].Value.Trim() }
    $mAC = [regex]::Match($ct, "(?m)^card_accent_color:\s*['`"]?([^'`"\r\n]+)")
    if ($mAC.Success) { $accColor = $mAC.Groups[1].Value.Trim() }
    if ($acc -eq 'top')  { $CardStyle = "border-top:3px solid $accColor; " + $CardStyle }
    if ($acc -eq 'left') { $CardStyle = "border-left:3px solid $accColor; " + $CardStyle }
}
# ── 输出文件名：按「文章标题 + 排版主题」生成 ──
$title = "未命名"
$mTitle = [regex]::Match((Get-Content $md -Raw -Encoding UTF8), '(?m)^#\s+(.+?)\s*$')
if ($mTitle.Success) { $title = $mTitle.Groups[1].Value.Trim() }

$themeLabel = $Theme
if ([string]::IsNullOrWhiteSpace($themeLabel)) {
    $cfgT = Join-Path $Root ".aws-article\config.yaml"
    if (Test-Path $cfgT) {
        $mt = [regex]::Match((Get-Content $cfgT -Raw -Encoding UTF8), '(?m)^default_format_preset:\s*\r?\n\s*-\s*(\S+)')
        if ($mt.Success) { $themeLabel = $mt.Groups[1].Value.Trim() }
    }
}
if ([string]::IsNullOrWhiteSpace($themeLabel)) { $themeLabel = "默认" }

$safeTitle = ($title -replace '[\\/:*?"<>|]', ' ') -replace '\s+', ' '
$safeTitle = $safeTitle.Trim().TrimEnd('.')
if ($safeTitle.Length -gt 40) { $safeTitle = $safeTitle.Substring(0, 40).Trim() }
if ([string]::IsNullOrWhiteSpace($safeTitle)) { $safeTitle = "未命名" }

$safeTheme = ($themeLabel -replace '[\\/:*?"<>|]', ' ').Trim()
if ([string]::IsNullOrWhiteSpace($safeTheme)) { $safeTheme = "默认" }

$baseName   = "$safeTitle · $safeTheme"
$outHtml    = Join-Path $dir "$baseName.html"
$outPreview = Join-Path $dir "$baseName 预览.html"
$pyArgs = @($md, "-o", $outHtml)
if (-not [string]::IsNullOrWhiteSpace($Theme))  { $pyArgs += @("--theme",  $Theme) }
if (-not [string]::IsNullOrWhiteSpace($Scheme)) { $pyArgs += @("--scheme", $Scheme) }

Push-Location $Root
try {
    & py -3 -X utf8 $Engine @pyArgs
    $code = $LASTEXITCODE
} finally {
    Pop-Location
}

if ($code -ne 0 -or -not (Test-Path $outHtml)) {
    Write-Host "排版失败（退出码 $code）" -ForegroundColor Red; exit 1
}

# ── 取标题（正文首个 # 不参与排版，单独在后台填）──
$title = "未命名"
$m = [regex]::Match((Get-Content $md -Raw -Encoding UTF8), '(?m)^#\s+(.+?)\s*$')
if ($m.Success) { $title = $m.Groups[1].Value.Trim() }

# 把每个 <h2> 之后的兄弟内容包进一个圆角底色卡片。
# 只按标签层级扫描，不依赖字符串截断，组件里的嵌套 <section> 也不会被误伤。
function Add-H2Cards {
    param([string]$Html, [string]$CardStyle, [string]$DividerHtml = "")

    $openIdx = $Html.IndexOf('<section')
    if ($openIdx -lt 0) { return $Html }
    $innerStart = $Html.IndexOf('>', $openIdx)
    if ($innerStart -lt 0) { return $Html }
    $innerStart++
    $closeIdx = $Html.LastIndexOf('</section>')
    if ($closeIdx -le $innerStart) { return $Html }

    $head  = $Html.Substring(0, $innerStart)
    $inner = $Html.Substring($innerStart, $closeIdx - $innerStart)
    $tail  = $Html.Substring($closeIdx)

    $void = @('img', 'br', 'hr', 'input', 'meta', 'link', 'source')
    $rx   = [regex]'<(/)?([a-zA-Z0-9]+)[^>]*?(/)?>'

    $h2s = New-Object System.Collections.ArrayList
    $depth = 0
    $pos = 0
    $h2Start = -1
    while ($true) {
        $m = $rx.Match($inner, $pos)
        if (-not $m.Success) { break }
        $closing = $m.Groups[1].Value -eq '/'
        $tag = $m.Groups[2].Value.ToLower()
        $self = $m.Groups[3].Value -eq '/' -or ($void -contains $tag)
        if (-not $closing -and -not $self) {
            if ($depth -eq 0 -and $tag -eq 'h2') { $h2Start = $m.Index }
            $depth++
        } elseif ($closing) {
            if ($depth -gt 0) { $depth-- }
            if ($depth -eq 0 -and $tag -eq 'h2' -and $h2Start -ge 0) {
                [void]$h2s.Add(@($h2Start, ($m.Index + $m.Length)))
                $h2Start = -1
            }
        }
        $pos = $m.Index + $m.Length
    }
    if ($h2s.Count -eq 0) { return $Html }

    # 段内第一个顶层 <hr：它和后面的内容留在卡片外（分隔线不适合塞在卡片里）
    function Find-TopHr {
        param([string]$Text)
        $d = 0; $q = 0
        while ($true) {
            $mm = $rx.Match($Text, $q)
            if (-not $mm.Success) { return -1 }
            $closing = $mm.Groups[1].Value -eq '/'
            $tag = $mm.Groups[2].Value.ToLower()
            $self = $mm.Groups[3].Value -eq '/' -or ($void -contains $tag)
            if (-not $closing -and -not $self) {
                if ($d -eq 0 -and $tag -eq 'hr') { return $mm.Index }
                $d++
            } elseif ($closing) {
                if ($d -gt 0) { $d-- }
            }
            $q = $mm.Index + $mm.Length
        }
        return -1
    }

    $sb = New-Object System.Text.StringBuilder
    $cursor = 0
    for ($i = 0; $i -lt $h2s.Count; $i++) {
        $start = $h2s[$i][0]
        $end   = $h2s[$i][1]
        if ($i -gt 0 -and $DividerHtml) { [void]$sb.Append($DividerHtml) }
        [void]$sb.Append($inner.Substring($cursor, $end - $cursor))

        $segEnd = if ($i + 1 -lt $h2s.Count) { $h2s[$i + 1][0] } else { $inner.Length }
        $seg = $inner.Substring($end, $segEnd - $end)

        if ($seg.Trim().Length -gt 0) {
            $hr = Find-TopHr $seg
            if ($hr -ge 0) {
                $inside  = $seg.Substring(0, $hr)
                $outside = $seg.Substring($hr)
                if ($inside.Trim().Length -gt 0) {
                    [void]$sb.Append('<section style="').Append($CardStyle).Append('">').Append($inside).Append('</section>')
                }
                [void]$sb.Append($outside)
            } else {
                [void]$sb.Append('<section style="').Append($CardStyle).Append('">').Append($seg).Append('</section>')
            }
        }
        $cursor = $segEnd
    }
    [void]$sb.Append($inner.Substring($cursor))
    return $head + $sb.ToString() + $tail
}
# ── 包一层预览页：375px 手机宽度 + 一键复制 ──
$fragment = Get-Content $outHtml -Raw -Encoding UTF8

# ── 去掉主题写死的 16:9 裁切 ──
# 引擎主题给 img 加了 aspect-ratio:16/9 + object-fit:cover，宽图（信息卡、长图）
# 会被裁掉左右两侧。这里统一改回按原比例显示。
if ($fragment -match 'aspect-ratio:16/9') {
    $fixed = [regex]::Replace($fragment, 'aspect-ratio:\s*16/9;\s*object-fit:\s*cover;\s*', '')
    if ($fixed -ne $fragment) {
        [System.IO.File]::WriteAllText($outHtml, $fixed, (New-Object System.Text.UTF8Encoding($false)))
        $fragment = $fixed
    }
}

# ── 小标题卡片化 ──
if ($CardEnabled) {
    $carded = Add-H2Cards $fragment $CardStyle
    if ($carded -ne $fragment) {
        [System.IO.File]::WriteAllText($outHtml, $carded, (New-Object System.Text.UTF8Encoding($false)))
        $fragment = $carded
    }
}
$tpl = @'
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>预览 · {{TITLE}}</title>
<style>
  *{box-sizing:border-box}
  body{margin:0;background:#e9ebee;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif;}
  .bar{position:sticky;top:0;z-index:10;background:#1f2329;color:#fff;padding:10px 16px;display:flex;align-items:center;gap:14px;font-size:13px;}
  .bar .t{font-weight:600;}
  .bar .h{opacity:.55;font-size:12px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}
  .bar button{margin-left:auto;background:#07c160;color:#fff;border:0;border-radius:6px;padding:8px 18px;font-size:13px;font-weight:600;cursor:pointer;}
  .bar button:hover{filter:brightness(1.06);}
  .tip{font-size:12px;opacity:.8;min-width:132px;text-align:right;}
  .stage{padding:22px 10px 70px;}
  .phone{width:375px;max-width:100%;margin:0 auto;background:#fff;border-radius:8px;box-shadow:0 3px 20px rgba(0,0,0,.13);overflow:hidden;}
</style>
</head>
<body>
<div class="bar">
  <span class="t">排版预览</span>
  <span class="h">{{TITLE}}</span>
  <button onclick="copyAll()">复制全文</button>
  <span class="tip" id="tip">粘到公众号后台</span>
</div>
<div class="stage"><div class="phone"><div id="article">{{BODY}}</div></div></div>
<script>
async function copyAll(){
  var el = document.getElementById('article');
  var tip = document.getElementById('tip');
  try {
    if (navigator.clipboard && window.ClipboardItem) {
      await navigator.clipboard.write([new ClipboardItem({
        'text/html': new Blob([el.innerHTML], {type:'text/html'}),
        'text/plain': new Blob([el.innerText], {type:'text/plain'})
      })]);
      tip.textContent = '已复制 ✓ 去后台 Ctrl+V';
      return;
    }
  } catch(e) {}
  var r = document.createRange(); r.selectNodeContents(el);
  var s = window.getSelection(); s.removeAllRanges(); s.addRange(r);
  var ok = false;
  try { ok = document.execCommand('copy'); } catch(e) {}
  s.removeAllRanges();
  tip.textContent = ok ? '已复制 ✓ 去后台 Ctrl+V' : '请手动选中正文复制';
}</script>
</body>
</html>
'@

$page = $tpl.Replace('{{TITLE}}', [System.Net.WebUtility]::HtmlEncode($title)).Replace('{{BODY}}', $fragment)
[System.IO.File]::WriteAllText($outPreview, $page, (New-Object System.Text.UTF8Encoding($false)))

# 记录本次产物路径，供其它窗口读取，避免写死文件名
$renderInfo = [ordered]@{
    html    = $outHtml
    preview = $outPreview
    theme   = $themeLabel
    title   = $title
    updated = (Get-Date).ToString("s")
}
[System.IO.File]::WriteAllText((Join-Path $dir "render.json"),
    ($renderInfo | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))

# 清掉旧版本遗留下来的固定文件名（article.html / 预览.html），避免和新文件混用
foreach ($legacy in @("article.html", "预览.html")) {
    $lp = Join-Path $dir $legacy
    if ((Test-Path $lp) -and ($lp -ne $outHtml) -and ($lp -ne $outPreview)) {
        Remove-Item $lp -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ""
Write-Host "排版完成" -ForegroundColor Green
Write-Host "  标题：$title"
Write-Host "  HTML：$outHtml"
Write-Host "  预览：$outPreview"
Write-Host "  下一步：打开预览 → 点「复制全文」→ 公众号后台正文区 Ctrl+V" -ForegroundColor Cyan

if (-not $NoOpen) { Start-Process $outPreview }
