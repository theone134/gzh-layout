param(
    [Parameter(Mandatory = $true)][string]$SpecFile
)

# 公众号配图生成器：读一份 JSON 规格，用 GDI+ 画出封面 / 信息卡。
# 不依赖网络、不需要图库授权，出来的图可直接上传到图床给文章用。
#
# 规格格式：
# {
#   "out": "images",
#   "theme": { "primary": "#2F5D50", "accent": "#7FB069", "bg": "#F5F8F6" },
#   "cards": [
#     { "file": "cover.png", "type": "cover", "width": 900, "height": 383,
#       "kicker": "长沙 · 秋", "title": "长沙秋游：半天的秋天", "sub": "五条能当天执行的路线" },
#     { "file": "timeline.png", "type": "card", "width": 1080, "height": 420,
#       "title": "长沙的秋天只有七周", "lines": ["…", "…"], "note": "…" }
#   ]
# }

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$spec = Get-Content $SpecFile -Raw -Encoding UTF8 | ConvertFrom-Json
$baseDir = Split-Path -Parent $SpecFile
$outDir = if ([System.IO.Path]::IsPathRooted($spec.out)) { $spec.out } else { Join-Path $baseDir $spec.out }
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

function Col([string]$hex, [int]$alpha = 255) {
    $c = [System.Drawing.ColorTranslator]::FromHtml($hex)
    return [System.Drawing.Color]::FromArgb($alpha, $c.R, $c.G, $c.B)
}

$primary = if ($spec.theme.primary) { $spec.theme.primary } else { "#2F5D50" }
$accent  = if ($spec.theme.accent)  { $spec.theme.accent }  else { "#7FB069" }
$bgSoft  = if ($spec.theme.bg)      { $spec.theme.bg }      else { "#F5F8F6" }
$ink     = "#1F1F1F"
$muted   = "#6B7A73"

function New-RoundedPath([single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $p.AddArc(0, 0, $d, $d, 180, 90)
    $p.AddArc($w - $d, 0, $d, $d, 270, 90)
    $p.AddArc($w - $d, $h - $d, $d, $d, 0, 90)
    $p.AddArc(0, $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function Add-Text($g, [string]$text, $font, $brush, [single]$x, [single]$y, [single]$w, [single]$h, [string]$align = "Near") {
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = $align
    $sf.LineAlignment = "Near"
    $sf.Trimming = [System.Drawing.StringTrimming]::Word
    $rect = New-Object System.Drawing.RectangleF($x, $y, $w, $h)
    $g.DrawString($text, $font, $brush, $rect, $sf)
    $sf.Dispose()
}

$made = @()

foreach ($c in $spec.cards) {
    $w = [int]$c.width
    $h = [int]$c.height
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

    if ($c.type -eq 'cover') {
        # 渐变底
        $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
        $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, (Col $primary), (Col $accent), 35)
        $g.FillRectangle($lg, $rect)
        $lg.Dispose()

        # 装饰：右下角半透明圆
        $circle = New-Object System.Drawing.SolidBrush((Col "#FFFFFF" 18))
        $g.FillEllipse($circle, ($w - 320), ($h - 220), 460, 460)
        $circle.Dispose()

        $fKick = New-Object System.Drawing.Font("Microsoft YaHei UI", 26, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
        $fTitle = New-Object System.Drawing.Font("Microsoft YaHei UI", 62, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
        $fSub = New-Object System.Drawing.Font("Microsoft YaHei UI", 28, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
        $white = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
        $whiteSoft = New-Object System.Drawing.SolidBrush((Col "#FFFFFF" 210))

        if ($c.kicker) { Add-Text $g $c.kicker $fKick $whiteSoft 72 62 ($w - 144) 40 }
        Add-Text $g $c.title $fTitle $white 72 122 ($w - 144) 160
        if ($c.sub) { Add-Text $g $c.sub $fSub $whiteSoft 74 296 ($w - 148) 50 }

        # 底部细线
        $penLine = New-Object System.Drawing.Pen((Col "#FFFFFF" 120), 2)
        $g.DrawLine($penLine, 74, ($h - 42), ($w - 74), ($h - 42))
        $penLine.Dispose()

        $fKick.Dispose(); $fTitle.Dispose(); $fSub.Dispose()
        $white.Dispose(); $whiteSoft.Dispose()
    }
    else {
        # 卡片：浅底 + 白卡 + 左侧强调条
        $g.Clear((Col $bgSoft))
        $pad = 40
        $cardW = $w - $pad * 2
        $cardH = $h - $pad * 2
        $path = New-RoundedPath $cardW $cardH 30
        $g.TranslateTransform($pad, $pad)
        $whiteBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
        $g.FillPath($whiteBrush, $path)
        $penBorder = New-Object System.Drawing.Pen((Col "#E4EBE6"), 2)
        $g.DrawPath($penBorder, $path)
        $penBorder.Dispose()
        $whiteBrush.Dispose()

        # 强调条
        $bar = New-Object System.Drawing.SolidBrush((Col $primary))
        $barPath = New-RoundedPath 10 62 5
        $g.TranslateTransform(40, 52)
        $g.FillPath($bar, $barPath)
        $g.TranslateTransform(-44, -40)
        $bar.Dispose(); $barPath.Dispose()

        $fTitle = New-Object System.Drawing.Font("Microsoft YaHei UI", 64, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
        $fBody = New-Object System.Drawing.Font("Microsoft YaHei UI", 42, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
        $fNote = New-Object System.Drawing.Font("Microsoft YaHei UI", 30, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
        $bTitle = New-Object System.Drawing.SolidBrush((Col $primary))
        $bBody = New-Object System.Drawing.SolidBrush((Col $ink))
        $bNote = New-Object System.Drawing.SolidBrush((Col $muted))

        Add-Text $g $c.title $fTitle $bTitle 80 40 ($cardW - 160) 96

        $y = 156
        foreach ($line in $c.lines) {
            Add-Text $g ("· " + $line) $fBody $bBody 80 $y ($cardW - 160) 90
            $y += 78
            if ($y -gt ($cardH - 90)) { break }
        }
        if ($c.note) {
            Add-Text $g $c.note $fNote $bNote 80 ($cardH - 66) ($cardW - 160) 48
        }

        $g.TranslateTransform(-$pad, -$pad)
        $fTitle.Dispose(); $fBody.Dispose(); $fNote.Dispose()
        $bTitle.Dispose(); $bBody.Dispose(); $bNote.Dispose()
    }

    $g.Dispose()
    $file = Join-Path $outDir $c.file
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $made += [pscustomobject]@{ File = $file; KB = [math]::Round((Get-Item $file).Length / 1KB, 1) }
}

$made | Format-Table -AutoSize
Write-Output "共生成 $($made.Count) 张图 → $outDir"
