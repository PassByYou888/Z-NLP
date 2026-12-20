# uicheck.ps1 - capture a demo window from the real screen and measure it band by band.
#
# Why this exists: while porting, the only way to tell whether a caption actually painted
# was to look at a picture.  The agent session has no working image channel, so the picture
# is turned into numbers here: how many distinct colours a band holds, how much of it is
# ink (dark pixels), and whether the band is one flat colour (a band with no text at all).
#
# All measurements come from the screen, not from the program's own WM_PRINT capture, so a
# control that failed to paint shows up as an empty band instead of a clean picture.
#
# Usage:
#   pwsh -File uicheck.ps1 -Exe _589_NLP_PackDesk
#   pwsh -File uicheck.ps1 -Exe _589_NLP_PackDesk -Bands "0-56,56-102,102-186" -Out x.png
# Bands are "top-bottom" pairs in window client pixels; without -Bands the whole window is
# measured as one band.

param(
    [Parameter(Mandatory = $true)][string]$Exe,   # exe base name, without .exe
    [string]$BinaryDir = '..\binary',             # relative to this script
    [string]$Bands = '',                          # "0-56,56-102,..."
    [string]$Out = '',                            # png path; default <exe>_uicheck.png beside exe
    [int]$Step = 2,                               # sample step in pixels
    [switch]$KeepWindow                            # do not hide the window after the capture
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

Add-Type -Namespace UI -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr FindWindowEx(IntPtr p, IntPtr c, string cls, string title);
[DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
public delegate bool EnumProc(IntPtr h, IntPtr l);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
'@

function Get-WindowForExe {
    param([string]$ExePath)
    # MainWindowHandle is not trustworthy here: these demos open more than one top-level window
    # (a hidden Application window plus the real form) and MainWindowHandle often names the
    # empty one, which reports a 0x0 rect.  Enumerate the process's own top-level windows instead
    # and keep the biggest visible one.
    $procs = @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($ExePath)) -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return $null }
    $wanted = @{}
    foreach ($p in $procs) { $wanted[[int]$p.Id] = $true }

    $best = $null
    $bestArea = 0
    $cb = [UI.Win+EnumProc]{
        param([IntPtr]$h, [IntPtr]$l)
        $pid2 = 0
        [void][UI.Win]::GetWindowThreadProcessId($h, [ref]$pid2)
        if ($wanted.ContainsKey([int]$pid2) -and [UI.Win]::IsWindowVisible($h)) {
            $rc = New-Object UI.Win+RECT
            if ([UI.Win]::GetWindowRect($h, [ref]$rc)) {
                $area = ($rc.Right - $rc.Left) * ($rc.Bottom - $rc.Top)
                if ($area -gt $script:bestArea) { $script:bestArea = $area; $script:bestHwnd = $h; $script:bestPid = $pid2 }
            }
        }
        return $true
    }
    $script:bestArea = 0
    $script:bestHwnd = [IntPtr]::Zero
    $script:bestPid = 0
    [void][UI.Win]::EnumWindows($cb, [IntPtr]::Zero)
    if ($script:bestHwnd -eq [IntPtr]::Zero) { return $null }
    return [pscustomobject]@{
        Handle  = $script:bestHwnd
        Process = ($procs | Where-Object { [int]$_.Id -eq [int]$script:bestPid } | Select-Object -First 1)
    }
}

# Opens the exe if it is not running, waits for its main window, and returns the handle.
function Start-Demo {
    param([string]$ExePath, [string]$WorkDir)
    $found = Get-WindowForExe $ExePath
    if ($found) { return $found }
    # Launch through `cmd /c start` on purpose.  A GUI child started straight from this script
    # inherits the stdout pipe, so the caller never sees end-of-stream and the whole call looks
    # hung until the demo window is closed by hand.
    $name = [IO.Path]::GetFileNameWithoutExtension($ExePath)
    $p = Start-Process -FilePath $env:ComSpec -ArgumentList '/c', 'start', '""', "`"$ExePath`"" `
                       -WorkingDirectory $WorkDir -WindowStyle Hidden -PassThru
    $null = $p
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        $found = Get-WindowForExe $ExePath
        if ($found) { return $found }
    }
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        $found = Get-WindowForExe $ExePath
        if ($found) { return $found }
    }
    return $null
}

$root = Split-Path -Parent $PSScriptRoot
$exePath = Join-Path (Resolve-Path (Join-Path $PSScriptRoot $BinaryDir)).Path ($Exe + '.exe')
if (-not (Test-Path -LiteralPath $exePath)) { throw "exe not found: $exePath" }
$workDir = Split-Path -Parent $exePath

$w = Start-Demo -ExePath $exePath -WorkDir $workDir
if (-not $w) { throw "no main window appeared for $Exe" }
[void][UI.Win]::SetForegroundWindow($w.Handle)
Start-Sleep -Milliseconds 700

$r = New-Object UI.Win+RECT
[void][UI.Win]::GetWindowRect($w.Handle, [ref]$r)
$width = $r.Right - $r.Left
$height = $r.Bottom - $r.Top
if ($width -le 0 -or $height -le 0) { throw "window rect is empty" }

$bmp = New-Object System.Drawing.Bitmap($width, $height)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size)
$g.Dispose()

if (-not $Out) {
    $Out = Join-Path $workDir ($Exe + '_uicheck.png')
}
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)

# One band = a horizontal strip of the window.  For each band the script reports how much of
# the area is ink, how many distinct colours it holds, and the single most common colour,
# which is what identifies the band background.
#
# Pixels are read out of a locked 32bpp copy, not through GetPixel: GetPixel costs about a
# tenth of a millisecond per call, so a full window took minutes and looked like a hang.
function Get-PixelBuffer {
    param([System.Drawing.Bitmap]$Bitmap)
    $rect = New-Object System.Drawing.Rectangle(0, 0, $Bitmap.Width, $Bitmap.Height)
    $data = $Bitmap.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
                             [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $bytes = New-Object byte[] ($data.Stride * $Bitmap.Height)
    [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
    $Bitmap.UnlockBits($data)
    return [pscustomobject]@{ Bytes = $bytes; Stride = $data.Stride; Width = $Bitmap.Width; Height = $Bitmap.Height }
}

function Measure-Band {
    param($Pixels, [int]$Top, [int]$Bottom, [int]$StepPx)
    $top = [Math]::Max(0, $Top)
    $bottom = [Math]::Min($Pixels.Height, $Bottom)
    if ($bottom -le $top) { return $null }
    $colours = New-Object 'System.Collections.Generic.Dictionary[int,int]'
    $ink = 0
    $total = 0
    $bytes = $Pixels.Bytes
    $stride = $Pixels.Stride
    for ($y = $top; $y -lt $bottom; $y += $StepPx) {
        $row = $y * $stride
        for ($x = 0; $x -lt $Pixels.Width; $x += $StepPx) {
            $i = $row + $x * 4
            # Keep the channels in plain integer maths.  PowerShell keeps the numeric type of the
            # operands, so a byte shifted left by 16 wraps back to 0 and every key collapses to
            # the blue channel -- that silently reported a white window as solid #0000F3.
            $rd = [int]$bytes[$i + 2]
            $gr = [int]$bytes[$i + 1]
            $bl = [int]$bytes[$i]
            $key = $rd * 65536 + $gr * 256 + $bl
            if ($colours.ContainsKey($key)) { $colours[$key] = $colours[$key] + 1 } else { $colours[$key] = 1 }
            if (($rd + $gr + $bl) -lt 400) { $ink++ }
            $total++
        }
    }
    $best = $colours.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1
    $bg = [System.Drawing.Color]::FromArgb([int]$best.Key)
    return [pscustomobject]@{
        Top         = $top
        Bottom      = $bottom
        Height      = $bottom - $top
        Samples     = $total
        Ink         = $ink
        InkPct      = if ($total -gt 0) { [Math]::Round(100.0 * $ink / $total, 2) } else { 0 }
        Colours     = $colours.Count
        Background  = ('#{0:X2}{1:X2}{2:X2}' -f $bg.R, $bg.G, $bg.B)
    }
}

$pixels = Get-PixelBuffer -Bitmap $bmp
$specs = @()
if ($Bands -ne '') {
    foreach ($part in $Bands.Split(',')) {
        $pair = $part.Trim().Split('-')
        $specs += , @([int]$pair[0], [int]$pair[1])
    }
} else {
    $specs += , @(0, $height)
}

Write-Output "window=$($w.Process.ProcessName) rect=${width}x${height} at ($($r.Left),$($r.Top)) png=$Out"
foreach ($s in $specs) {
    $m = Measure-Band -Pixels $pixels -Top $s[0] -Bottom $s[1] -StepPx $Step
    if ($m) {
        Write-Output ("band {0,4}-{1,-4} h={2,4}  ink={3,5} ({4,5}%)  colours={5,5}  bg={6}" -f `
            $m.Top, $m.Bottom, $m.Height, $m.Ink, $m.InkPct, $m.Colours, $m.Background)
    }
}
$bmp.Dispose()

if (-not $KeepWindow) {
    [void][UI.Win]::ShowWindow($w.Handle, 6)   # SW_MINIMIZE: leave the app alive, get it off screen
}
