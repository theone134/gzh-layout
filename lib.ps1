# lib.ps1 —— 公共能力，供各窗口 dot-source 使用
#
# 约定：
#   - 调用方先定义 $Root（本目录），再执行  . (Join-Path $Root "lib.ps1")
#   - 本文件不创建任何窗口，也不弹任何对话框（由调用方决定怎么提示）
#   - 所有函数都能在无界面环境下调用，便于将来做 CLI 或换前端

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ── 高分屏：声明 DPI 感知 ──
try {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public class DpiSetup {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern int GetDpiForWindow(IntPtr h);
}
"@
} catch {}

function Enable-DpiAware {
    try { [void][DpiSetup]::SetProcessDPIAware() } catch {}
}

# 按窗口真实 DPI 等比放大控件（要在窗口 Show 之后调用）
function Set-DpiScale($Form) {
    try {
        $null = $Form.Handle
        $dpi = [DpiSetup]::GetDpiForWindow($Form.Handle)
        if ($dpi -gt 0 -and $dpi -ne 96) {
            $s = $dpi / 96.0
            $Form.Scale((New-Object System.Drawing.SizeF($s, $s)))
        }
    } catch {}
}

# ── 无控制台启动另一个 PowerShell 脚本 ──
# 用 CreateNoWindow，不会先弹黑框再隐藏
function Start-Hidden([string]$ScriptPath, [string]$ExtraArgs = "") {
    if (-not (Test-Path $ScriptPath)) { return $null }
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName  = "powershell.exe"
        $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$ScriptPath`" $ExtraArgs"
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow  = $true
        $psi.WindowStyle     = [System.Diagnostics.ProcessWindowStyle]::Hidden
        return [System.Diagnostics.Process]::Start($psi)
    } catch { return $null }
}

# ── 稿件目录（含 article.md 的子目录，按修改时间倒序）──
function Get-ArticleDirs([string]$RootDir) {
    $list = @()
    foreach ($d in (Get-ChildItem $RootDir -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        if (Test-Path (Join-Path $d.FullName "article.md")) { $list += $d.FullName }
    }
    return $list
}

# ── 预览文件路径：优先读 render.json，回退到旧固定名 ──
function Get-PreviewPath([string]$Dir) {
    $rj = Join-Path $Dir "render.json"
    if (Test-Path $rj) {
        try {
            $pv = (Get-Content $rj -Raw -Encoding UTF8 | ConvertFrom-Json).preview
            if ($pv -and (Test-Path $pv)) { return $pv }
        } catch {}
    }
    return (Join-Path $Dir "预览.html")
}

# 版面 HTML 路径（同 render.json）
function Get-RenderHtmlPath([string]$Dir) {
    $rj = Join-Path $Dir "render.json"
    if (Test-Path $rj) {
        try {
            $h = (Get-Content $rj -Raw -Encoding UTF8 | ConvertFrom-Json).html
            if ($h -and (Test-Path $h)) { return $h }
        } catch {}
    }
    return (Join-Path $Dir "article.html")
}

<#
  往 article.md 插入一段 Markdown。

  -Anchor 取值：
      ""      插在导语之后（第一个 ## 之前）
      "end"   追加到文末
      其它    当作小标题原文，插到该小节最后一个非空行之后（下一个 ## 之前）

  失败时抛异常（找不到小标题等），由调用方决定怎么提示。
#>
function Insert-IntoArticle {
    param(
        [Parameter(Mandatory = $true)][string]$Dir,
        [string]$Anchor = "end",
        [Parameter(Mandatory = $true)][string[]]$Lines
    )

    $md = Join-Path $Dir "article.md"
    if (-not (Test-Path $md)) { throw "找不到 article.md：$Dir" }

    $text = [System.IO.File]::ReadAllText($md)
    $eol  = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $buf = [System.Collections.Generic.List[string]]($text -split "\r?\n")

    if ($Anchor -eq "end") {
        $buf.Add("")
        foreach ($l in $Lines) { $buf.Add($l) }
        $buf.Add("")
    }
    elseif ([string]::IsNullOrWhiteSpace($Anchor)) {
        $pos = 1
        for ($i = 0; $i -lt $buf.Count; $i++) {
            if ($buf[$i] -match '^##\s+') { $pos = $i; break }
        }
        $buf.Insert($pos, "")
        $i = $pos + 1
        foreach ($l in $Lines) { $buf.Insert($i, $l); $i++ }
        $buf.Insert($i, "")
    }
    else {
        $hi = -1
        for ($i = 0; $i -lt $buf.Count; $i++) {
            if ($buf[$i] -match '^##\s+' + [regex]::Escape($Anchor) + '\s*$') { $hi = $i; break }
        }
        if ($hi -lt 0) { throw "找不到小标题：$Anchor" }

        $ins = $hi + 1
        for ($j = $hi + 1; $j -lt $buf.Count; $j++) {
            if ($buf[$j] -match '^##\s+') { break }
            if ($buf[$j].Trim()) { $ins = $j + 1 }
        }
        $buf.Insert($ins, "")
        $i = $ins + 1
        foreach ($l in $Lines) { $buf.Insert($i, $l); $i++ }
        $buf.Insert($i, "")
    }

    [System.IO.File]::WriteAllText($md, ($buf -join $eol), (New-Object System.Text.UTF8Encoding($false)))
    return $md
}

# ── 读配置里的 API Key（DPAPI 解密）──
function Get-StoredApiKey([string]$EncB64) {
    if (-not $EncB64) { return "" }
    try {
        Add-Type -AssemblyName System.Security
        $b = [Convert]::FromBase64String($EncB64)
        $p = [System.Security.Cryptography.ProtectedData]::Unprotect($b, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        return [System.Text.Encoding]::UTF8.GetString($p)
    } catch { return "" }
}

function Protect-ApiKey([string]$Key) {
    Add-Type -AssemblyName System.Security
    $b = [System.Text.Encoding]::UTF8.GetBytes($Key)
    $e = [System.Security.Cryptography.ProtectedData]::Protect($b, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    return [Convert]::ToBase64String($e)
}

# ── 最近一篇稿件 ──
function Get-LatestArticleDir([string]$RootDir) {
    $dirs = Get-ArticleDirs $RootDir
    if ($dirs.Count -gt 0) { return $dirs[0] }
    return $null
}
