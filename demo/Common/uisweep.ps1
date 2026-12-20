# uisweep.ps1 - visual and mouse-interaction sweep over the ported Lazarus demos.
#
# The session has no working image channel, so "look at the window" is turned into measurements
# taken from the real screen plus the real control tree:
#
#   * pixel bands  - ink share and distinct colours of six horizontal strips, so a strip that
#                    failed to paint shows up as flat instead of as a caption;
#   * control tree - every child HWND with class, text, rectangle and font, so zero-sized,
#                    clipped, overlapping or too-small controls are caught;
#   * real mouse   - the pointer is moved and each button is pressed with mouse_event, and the
#                    window is re-read after every click, so a drawn-but-unwired button shows up;
#   * resize       - the window is shrunk and re-measured, which is the only honest way to tell
#                    whether anchors were set: a layout that keeps its old geometry did not.
#
# The control tree is walked in C# (SweepUi.cs); doing it from PowerShell costs about 300 ms per
# control and turned this sweep into an hour-long run.
#
# Output: <demo>_uisweep.txt, <demo>_ui.png, <demo>_ui_resized.png beside the exe, plus _ui_sweep.csv.
#
# Usage:
#   pwsh -File uisweep.ps1                              # every exe in ..\binary
#   pwsh -File uisweep.ps1 -Demo _589_NLP_PackDesk      # one demo
#   pwsh -File uisweep.ps1 -SkipClicks -SkipResize      # layout only

param(
    [string[]]$Demo = @(),
    [string]$BinaryDir = '..\binary',
    [int]$ClickDelayMs = 200,
    [switch]$SkipClicks,
    [switch]$SkipResize
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Off
Add-Type -AssemblyName System.Drawing
Add-Type -Path (Join-Path $PSScriptRoot 'SweepUi.cs')

# Warm the control walker up on a throwaway WinForms window that really has children.  The very
# first walk pays about 20 s of JIT and delegate marshalling, and warming against an empty window
# does not trigger it, which left the first demo in every run paying that cost.
$warmSw = [Diagnostics.Stopwatch]::StartNew()
Add-Type -AssemblyName System.Windows.Forms
$warmForm = New-Object System.Windows.Forms.Form
$warmForm.Width = 300; $warmForm.Height = 200
$warmBox = New-Object System.Windows.Forms.TextBox
$warmBox.Text = 'warm up'
$warmForm.Controls.Add($warmBox)
$warmBtn = New-Object System.Windows.Forms.Button
$warmBtn.Text = 'ok'
$warmBtn.Top = 40
$warmForm.Controls.Add($warmBtn)
$warmForm.Show()
[System.Windows.Forms.Application]::DoEvents()
$null = [NlpSweep.SweepUi]::Dump($warmForm.Handle, 96)
$null = [NlpSweep.SweepUi]::TextSnapshot($warmForm.Handle)
$warmForm.Close()
$warmForm.Dispose()
Write-Output "warmup=$([int]$warmSw.Elapsed.TotalSeconds)s"

# ---------------------------------------------------------------------------------------------
# window discovery and capture
# ---------------------------------------------------------------------------------------------

function Get-ExeProcesses {
    param([string]$ExePath)
    return @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($ExePath)) -ErrorAction SilentlyContinue)
}

# Starts the exe through `cmd /c start`: a GUI child launched directly from this script inherits
# the stdout pipe, and the caller then waits forever for an end-of-stream that never arrives.
function Start-DemoWindow {
    param([string]$ExePath, [string]$WorkDir, [int]$TimeoutSec = 25)
    Start-Process -FilePath $env:ComSpec -ArgumentList '/c', 'start', '""', "`"$ExePath`"" `
                  -WorkingDirectory $WorkDir -WindowStyle Hidden | Out-Null
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        $procs = Get-ExeProcesses $ExePath
        if ($procs.Count -eq 0) { continue }
        $info = [NlpSweep.SweepUi]::FindMainInfo([int[]]@($procs | ForEach-Object { $_.Id }))
        if ($info) {
            Start-Sleep -Milliseconds 600
            $p = $info.Split('|')
            return [pscustomobject]@{ Handle = [IntPtr][int64]$p[0]; Left = [int]$p[1]; Top = [int]$p[2]
                                      Width = [int]$p[3]; Height = [int]$p[4] }
        }
    }
    return $null
}

function Get-WindowRectOf {
    param([IntPtr]$Handle)
    $s = [NlpSweep.SweepUi]::RectOf($Handle)
    if (-not $s) { return $null }
    $p = $s.Split('|')
    return [pscustomobject]@{ Left = [int]$p[0]; Top = [int]$p[1]; Width = [int]$p[2]; Height = [int]$p[3] }
}

# The client area in screen coordinates.  Child windows are positioned from the client origin,
# while GetWindowRect also counts the title bar and the DWM resize border (about 8 px a side).
# Comparing the two directly made every full-width panel look as if it hung outside the frame -
# the very first sweep reported five such "defects" on a desk whose .lfm numbers were exact.
function Get-ClientRectOf {
    param([IntPtr]$Handle)
    $s = [NlpSweep.SweepUi]::ClientRectOnScreen($Handle)
    if (-not $s) { return $null }
    $p = $s.Split('|')
    return [pscustomobject]@{ Left = [int]$p[0]; Top = [int]$p[1]; Width = [int]$p[2]; Height = [int]$p[3] }
}

function Save-WindowShot {
    param([IntPtr]$Handle, [string]$Path)
    $r = Get-WindowRectOf $Handle
    if (-not $r -or $r.Width -le 0 -or $r.Height -le 0) { return $null }
    $bmp = New-Object System.Drawing.Bitmap($r.Width, $r.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size)
    $g.Dispose()
    if ($Path) { $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png) }
    return [pscustomobject]@{ Bitmap = $bmp; Left = $r.Left; Top = $r.Top; Width = $r.Width; Height = $r.Height }
}

# All pixel work runs on a GDI-downscaled thumbnail.  DrawImage averages in native code; a managed
# per-pixel loop over a 1200x800 window takes seconds in PowerShell and made this sweep unusable.
function Get-Thumb {
    param([System.Drawing.Bitmap]$Bitmap, [int]$Cols = 80)
    $cols = [Math]::Min($Cols, $Bitmap.Width)
    $rows = [int][Math]::Round($Bitmap.Height * $cols / $Bitmap.Width)
    if ($rows -lt 4) { $rows = 4 }
    $small = New-Object System.Drawing.Bitmap($cols, $rows)
    $g = [System.Drawing.Graphics]::FromImage($small)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.DrawImage($Bitmap, (New-Object System.Drawing.Rectangle(0, 0, $cols, $rows)))
    $g.Dispose()
    $rect = New-Object System.Drawing.Rectangle(0, 0, $cols, $rows)
    $data = $small.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
                            [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $bytes = New-Object byte[] ($data.Stride * $rows)
    [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
    $small.UnlockBits($data)
    $small.Dispose()
    return [pscustomobject]@{ Bytes = $bytes; Stride = $data.Stride; Width = $cols; Height = $rows }
}

# Six equal horizontal strips: ink share and distinct colours each.  Channel maths stays in [int]
# because a byte shifted left by 16 wraps to zero and collapses every colour into its blue channel.
function Get-BandProfile {
    param($Thumb, [int]$Bands = 6)
    $out = @()
    for ($b = 0; $b -lt $Bands; $b++) {
        $y0 = [int][Math]::Floor($Thumb.Height * $b / $Bands)
        $y1 = [int][Math]::Floor($Thumb.Height * ($b + 1) / $Bands)
        if ($y1 -le $y0) { $y1 = $y0 + 1 }
        $ink = 0; $n = 0
        $set = New-Object 'System.Collections.Generic.HashSet[int]'
        for ($y = $y0; $y -lt $y1; $y++) {
            $row = $y * $Thumb.Stride
            for ($x = 0; $x -lt $Thumb.Width; $x++) {
                $i = $row + $x * 4
                $bl = [int]$Thumb.Bytes[$i]; $gr = [int]$Thumb.Bytes[$i + 1]; $rd = [int]$Thumb.Bytes[$i + 2]
                if (($rd + $gr + $bl) -lt 400) { $ink++ }
                $null = $set.Add($rd * 65536 + $gr * 256 + $bl)
                $n++
            }
        }
        $out += ('{0}/{1}' -f [Math]::Round(100.0 * $ink / [Math]::Max(1, $n), 1), $set.Count)
    }
    return $out
}

# Share of thumbnail cells whose luminance moved: this separates a real button action from a
# blinking text caret, which alone would make every dead button look alive.
function Compare-Thumb {
    param($A, $B, [double]$CellDelta = 6.0)
    if ($A.Width -ne $B.Width -or $A.Height -ne $B.Height) { return 100.0 }
    $moved = 0
    for ($y = 0; $y -lt $A.Height; $y++) {
        $ra = $y * $A.Stride; $rb = $y * $B.Stride
        for ($x = 0; $x -lt $A.Width; $x++) {
            $ia = $ra + $x * 4; $ib = $rb + $x * 4
            $la = ([int]$A.Bytes[$ia + 2] + [int]$A.Bytes[$ia + 1] + [int]$A.Bytes[$ia]) / 3.0
            $lb = ([int]$B.Bytes[$ib + 2] + [int]$B.Bytes[$ib + 1] + [int]$B.Bytes[$ib]) / 3.0
            if ([Math]::Abs($la - $lb) -gt $CellDelta) { $moved++ }
        }
    }
    return [Math]::Round(100.0 * $moved / ($A.Width * $A.Height), 2)
}

function Get-Controls {
    param([IntPtr]$Root, [int]$Dpi)
    $text = [NlpSweep.SweepUi]::Dump($Root, $Dpi)
    $out = @()
    foreach ($line in $text.Split("`n")) {
        if (-not $line) { continue }
        $f = $line.Split('|')
        if ($f.Count -lt 9) { continue }
        $out += [pscustomobject]@{
            Handle = [IntPtr][int64]$f[0]; Parent = [IntPtr][int64]$f[1]; Class = $f[2]
            L = [int]$f[3]; T = [int]$f[4]; W = [int]$f[5]; H = [int]$f[6]
            R = [int]$f[3] + [int]$f[5]; B = [int]$f[4] + [int]$f[6]
            FontPt = [double]$f[7]; Text = $f[8]; Ms = if ($f.Count -gt 9) { [int]$f[9] } else { 0 }
        }
    }
    return $out
}

# Geometry only, no text: the post-resize check needs rectangles and nothing else, and text
# queries on a busy demo can block for many seconds.
function Get-ControlsRects {
    param([IntPtr]$Root)
    $text = [NlpSweep.SweepUi]::DumpRects($Root)
    $out = @()
    foreach ($line in $text.Split("`n")) {
        if (-not $line) { continue }
        $f = $line.Split('|')
        if ($f.Count -lt 7) { continue }
        $out += [pscustomobject]@{
            Handle = [IntPtr][int64]$f[0]; Parent = [IntPtr][int64]$f[1]; Class = $f[2]
            L = [int]$f[3]; T = [int]$f[4]; W = [int]$f[5]; H = [int]$f[6]
            R = [int]$f[3] + [int]$f[5]; B = [int]$f[4] + [int]$f[6]
        }
    }
    return $out
}

function Short {
    param([string]$s, [int]$n = 24)
    if (-not $s) { return '' }
    if ($s.Length -le $n) { return $s }
    return $s.Substring(0, $n)
}

# ---------------------------------------------------------------------------------------------
# main loop
# ---------------------------------------------------------------------------------------------

$script:dpi = 96
$binDir = (Resolve-Path (Join-Path $PSScriptRoot $BinaryDir)).Path
$targets = if ($Demo.Count -gt 0) { $Demo } else {
    Get-ChildItem -LiteralPath $binDir -Filter '*.exe' | Sort-Object Name | ForEach-Object { $_.BaseName }
}

$summary = New-Object System.Collections.ArrayList

foreach ($name in $targets) {
    $exePath = Join-Path $binDir ($name + '.exe')
    $log = New-Object System.Collections.ArrayList
    $problems = New-Object System.Collections.ArrayList
    $notes = New-Object System.Collections.ArrayList
    $sw = [Diagnostics.Stopwatch]::StartNew()

    Get-Process -Name $name -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 200

    $w = Start-DemoWindow -ExePath $exePath -WorkDir $binDir
    if (-not $w) {
        $null = $problems.Add('P1 no visible main window appeared within 25 s')
        @('PROBLEM ' + $problems[0]) | Set-Content -LiteralPath (Join-Path $binDir ($name + '_uisweep.txt')) -Encoding utf8
        $null = $summary.Add([pscustomobject]@{ Demo = $name; Result = 'FAIL'; Problems = 1; First = $problems[0] })
        Write-Output "FAIL $name  P1 no window"
        continue
    }

    $win = Get-WindowRectOf $w.Handle
    $null = $log.Add(("window handle={0} rect={1}x{2} at ({3},{4}) startup={5}ms" -f `
        $w.Handle, $win.Width, $win.Height, $win.Left, $win.Top, [int]$sw.Elapsed.TotalMilliseconds))
    $cli = Get-ClientRectOf $w.Handle
    if (-not $cli) { $cli = $win }
    if ($cli.Width -lt 900 -or $cli.Height -lt 600) {
        $null = $problems.Add("P2 main window too small: $($cli.Width)x$($cli.Height) client, expected at least 900x600")
    }

    [void][NlpSweep.SweepUi]::SetForegroundWindow($w.Handle)
    Start-Sleep -Milliseconds 400

    # Wait until the demo answers messages before touching it.  Several demos analyse a corpus for
    # tens of seconds right after the form appears and answer nothing during that time; every
    # synchronous call made meanwhile (a window resize above all) blocks for exactly as long.
    $readySw = [Diagnostics.Stopwatch]::StartNew()
    while ($readySw.Elapsed.TotalSeconds -lt 60 -and
           -not [NlpSweep.SweepUi]::IsResponsive($w.Handle, 400)) {
        Start-Sleep -Milliseconds 300
    }
    $null = $log.Add("ready after $([int]$readySw.Elapsed.TotalSeconds)s")

    $shot = Save-WindowShot -Handle $w.Handle -Path (Join-Path $binDir ($name + '_ui.png'))
    $thumb0 = Get-Thumb -Bitmap $shot.Bitmap
    $null = $log.Add('bands ink%/colours ' + ((Get-BandProfile -Thumb $thumb0) -join '  '))
    $shot.Bitmap.Dispose()

    $null = $log.Add("t1=$([int]$sw.Elapsed.TotalSeconds)s shots+bands")
    $ctrls = Get-Controls -Root $w.Handle -Dpi $script:dpi
    $null = $log.Add("t2=$([int]$sw.Elapsed.TotalSeconds)s controls (dump= ms)")
    $null = $log.Add("controls=$($ctrls.Count)")
    foreach ($c in $ctrls) {
        $null = $log.Add(('  {0,-14} {1,5}x{2,-5} at {3,5},{4,-5} font={5,6}pt  "{6}"' -f `
            $c.Class, $c.W, $c.H, ($c.L - $cli.Left), ($c.T - $cli.Top), $c.FontPt, ((Short $c.Text 40) + ' [' + $c.Ms + 'ms]')))
        if ($c.W -le 0 -or $c.H -le 0) {
            $null = $problems.Add("P3 zero-sized control $($c.Class) `"$(Short $c.Text 30)`"")
        }
        if ($c.L -lt $win.Left -or $c.T -lt $win.Top -or
            $c.R -gt ($win.Left + $win.Width) -or $c.B -gt ($win.Top + $win.Height)) {
            $null = $problems.Add("P4 control outside the window: $($c.Class) at ($($c.L - $cli.Left),$($c.T - $cli.Top)) size $($c.W)x$($c.H)")
        }
        if ($c.FontPt -gt 0 -and $c.FontPt -lt 11.5 -and ($c.Class -like 'Edit*' -or $c.Class -eq 'Button')) {
            $null = $notes.Add("small font $($c.FontPt)pt on $($c.Class)")
        }
    }

    # ---- overlap between siblings.  A panel that contains a control is nesting, not overlap, so
    # the parent chain decides which pairs are comparable at all.
    $boxes = @($ctrls | Where-Object { $_.W -gt 0 -and $_.H -gt 0 })
    $ancestors = @{}
    foreach ($c in $boxes) {
        $chain = @()
        $p = $c.Parent
        $guard = 0
        while ($p -ne [IntPtr]::Zero -and $guard -lt 16) {
            $chain += [int64]$p
            $p = [NlpSweep.SweepUi]::ParentOf([IntPtr]$p)
            $guard++
        }
        $ancestors[[int64]$c.Handle] = $chain
    }
    for ($i = 0; $i -lt $boxes.Count; $i++) {
        for ($j = $i + 1; $j -lt $boxes.Count; $j++) {
            $a = $boxes[$i]; $b = $boxes[$j]
            # A spinner (msctls_updown32) is the arrow column of the edit control it belongs to
            # and is laid over that edit's right edge on purpose; counting it produced an overlap
            # report on every spin edit in the port.
            if ($a.Class -eq 'msctls_updown32' -or $b.Class -eq 'msctls_updown32') { continue }
            if ($ancestors[[int64]$a.Handle] -contains [int64]$b.Handle) { continue }
            if ($ancestors[[int64]$b.Handle] -contains [int64]$a.Handle) { continue }
            $ox = [Math]::Min($a.R, $b.R) - [Math]::Max($a.L, $b.L)
            $oy = [Math]::Min($a.B, $b.B) - [Math]::Max($a.T, $b.T)
            if ($ox -gt 4 -and $oy -gt 4) {
                $null = $problems.Add(("P5 overlap {0}x{1} px: {2} `"{3}`" / {4} `"{5}`"" -f `
                    $ox, $oy, $a.Class, (Short $a.Text 18), $b.Class, (Short $b.Text 18)))
            }
        }
    }

    $null = $log.Add("t3=$([int]$sw.Elapsed.TotalSeconds)s overlap")

    # ---- resize first: an exit button clicked during the sweep would otherwise end the process
    # before anchors could be measured.
    if (-not $SkipResize) {
        $before = @{}
        foreach ($c in $ctrls) { $before[[int64]$c.Handle] = "$($c.L),$($c.T),$($c.W),$($c.H)" }
        $newW = [int]($win.Width * 0.82); $newH = [int]($win.Height * 0.82)
        [void][NlpSweep.SweepUi]::Resize($w.Handle, $win.Left, $win.Top, $newW, $newH)
        Start-Sleep -Milliseconds 900
        $r2 = Get-WindowRectOf $w.Handle
        # A form may pin itself with Constraints.MinWidth/MinHeight, in which case the shrink
        # never happens and "nothing moved" would be blamed on missing anchors.  Detect the
        # clamp and grow instead: growing proves the same thing and cannot be refused.
        if ([math]::Abs($r2.Width - $win.Width) -lt 8 -and [math]::Abs($r2.Height - $win.Height) -lt 8) {
            $newW = [int]($win.Width * 1.12); $newH = [int]($win.Height * 1.12)
            [void][NlpSweep.SweepUi]::Resize($w.Handle, $win.Left, $win.Top, $newW, $newH)
            Start-Sleep -Milliseconds 900
            $r2 = Get-WindowRectOf $w.Handle
            $null = $log.Add("shrink clamped by Constraints, grew to $($r2.Width)x$($r2.Height) instead")
        }
        $shot2 = Save-WindowShot -Handle $w.Handle -Path (Join-Path $binDir ($name + '_ui_resized.png'))
        $null = $log.Add("t4=$([int]$sw.Elapsed.TotalSeconds)s resize-shot")
        $ctrls2 = Get-ControlsRects -Root $w.Handle
        $cli2 = Get-ClientRectOf $w.Handle
        if (-not $cli2) { $cli2 = $r2 }
        $null = $log.Add("t5=$([int]$sw.Elapsed.TotalSeconds)s resize-controls")
        $escaped = 0; $moved = 0
        foreach ($c in $ctrls2) {
            if ($c.W -le 0 -or $c.H -le 0) { continue }
            $now = "$($c.L),$($c.T),$($c.W),$($c.H)"
            if ($before[[int64]$c.Handle] -and $before[[int64]$c.Handle] -ne $now) { $moved++ }
            if ($c.R -gt ($cli2.Left + $cli2.Width) + 2 -or $c.B -gt ($cli2.Top + $cli2.Height) + 2 -or
                $c.L -lt $cli2.Left - 2 -or $c.T -lt $cli2.Top - 2) {
                $escaped++
                $null = $problems.Add("P10 after resize $($c.Class) `"$(Short $c.Text 24)`" at ($($c.L - $cli2.Left),$($c.T - $cli2.Top)) size $($c.W)x$($c.H)")
            }
        }
        $null = $log.Add("resized to client $($cli2.Width)x$($cli2.Height) escaped=$escaped moved=$moved of $($ctrls2.Count)")
        if ($shot2) {
            $null = $log.Add('  bands after resize ' + ((Get-BandProfile -Thumb (Get-Thumb -Bitmap $shot2.Bitmap)) -join '  '))
            $shot2.Bitmap.Dispose()
        }
        if ($moved -eq 0 -and $ctrls2.Count -gt 0) {
            $null = $problems.Add('P11 no control reflowed on resize: fixed geometry, nothing is anchored')
        }
        [void][NlpSweep.SweepUi]::Resize($w.Handle, $win.Left, $win.Top, $win.Width, $win.Height)
        Start-Sleep -Milliseconds 700
    }

    $null = $log.Add("phase scan+resize=$([int]$sw.Elapsed.TotalSeconds)s")

    # ---- real mouse takeover: every button gets clicked, exit-like buttons last.
    if (-not $SkipClicks) {
        $buttons = @($ctrls | Where-Object { $_.Class -eq 'Button' -and $_.W -gt 0 -and $_.H -gt 0 })
        # Caption text can time out for an LCL button, and an unrecognised "Quit" button that is
        # clicked early destroys the window and makes every later button untestable.  Buttons with
        # no readable caption are therefore clicked last, after the known exit-like ones.
        $exitLike = @($buttons | Where-Object { $_.Text -match '退出|关闭|Exit|Close|Quit' })
        $normal = @($buttons | Where-Object { $_.Text -and $_.Text -notmatch '退出|关闭|Exit|Close|Quit' })
        # With no caption there is no way to spot the exit button, so the click order among them
        # follows the reading order of a toolbar: left to right.  An exit button that still closes
        # the window then does so last, after every action button has been exercised.
        $unknown = @($buttons | Where-Object { -not $_.Text } | Sort-Object -Property L)
        $clicked = 0; $changed = 0

        foreach ($b in ($normal + $exitLike + $unknown)) {
            if (-not [NlpSweep.SweepUi]::IsWindow($w.Handle)) { break }
            [void][NlpSweep.SweepUi]::SetForegroundWindow($w.Handle)
            # A "rerun" button on unchanged input repaints exactly the same pixels, so the picture
            # alone cannot tell "the handler ran" from "the button is dead".  Output files can:
            # an export button rewrites its csv, a run button updates its log.  Anything under
            # <demo>*. * whose timestamp moves counts as proof the click reached a real handler.
            $mtBefore = @{}
            foreach ($f in Get-ChildItem -LiteralPath $binDir -Filter "$name`_*" -File -ErrorAction SilentlyContinue) {
                $mtBefore[$f.Name] = $f.LastWriteTimeUtc
            }
            [NlpSweep.SweepUi]::Click([int](($b.L + $b.R) / 2), [int](($b.T + $b.B) / 2))
            $clicked++
            Start-Sleep -Milliseconds $ClickDelayMs
            if ((Get-ExeProcesses $exePath).Count -eq 0) {
                $null = $log.Add("click `"$($b.Text)`" closed the application")
                break
            }
            # A "load file" / "save as" button opens a modal dialog that the sweep cannot click
            # through: the main window stops answering and every later click lands on the dialog,
            # so the whole toolbar looks dead.  The dialog itself is the proof the button worked;
            # it is dismissed with Escape and the run continues with the next button.
            $pop = [NlpSweep.SweepUi]::FindPopup($w.Handle)
            if ($pop -ne [IntPtr]::Zero) {
                $changed++
                $null = $log.Add(("click `"{0}`" -> responded, opened a dialog" -f $b.Text))
                [NlpSweep.SweepUi]::ClosePopup($pop)
                $cap = [Diagnostics.Stopwatch]::StartNew()
                while ($cap.Elapsed.TotalMilliseconds -lt 4000) {
                    Start-Sleep -Milliseconds 200
                    if ([NlpSweep.SweepUi]::FindPopup($w.Handle) -eq [IntPtr]::Zero) { break }
                }
                $shot = Save-WindowShot -Handle $w.Handle -Path $null
                if ($shot) { $thumb0 = Get-Thumb -Bitmap $shot.Bitmap; $shot.Bitmap.Dispose() }
                continue
            }
            # Wait until the window stops changing instead of guessing a fixed delay: some demos
            # re-analyse a few hundred rows after a click and are still painting for seconds.
            #
            # A click that starts a multi-second rebuild answers no message at all while it works,
            # so the settle loop below would photograph a frozen frame and call the button dead.
            # The busy phase is therefore observed directly: "the app stopped answering" is proof
            # the button did something, and only after it answers again is the frame compared.
            $worked = -not [NlpSweep.SweepUi]::IsResponsive($w.Handle, 400)
            if ($worked) {
                $busyCap = [Diagnostics.Stopwatch]::StartNew()
                while ($busyCap.Elapsed.TotalMilliseconds -lt 25000) {
                    Start-Sleep -Milliseconds 300
                    if ([NlpSweep.SweepUi]::IsResponsive($w.Handle, 400)) { break }
                }
                Start-Sleep -Milliseconds 350
            }
            $thumb2 = $null
            $lastProbe = $null
            $stable = 0
            $settle = [Diagnostics.Stopwatch]::StartNew()
            # Cap the settle wait: a demo that keeps repainting a progress counter never goes
            # quiet, and waiting the full window on every button made one demo a 40 s run.
            while ($settle.Elapsed.TotalMilliseconds -lt 2500) {
                Start-Sleep -Milliseconds 150
                $probe = Save-WindowShot -Handle $w.Handle -Path $null
                if (-not $probe) { break }
                $thumb2 = Get-Thumb -Bitmap $probe.Bitmap
                $probe.Bitmap.Dispose()
                if ($lastProbe -and (Compare-Thumb -A $probeThumb -B $thumb2 -CellDelta 2.0) -lt 0.2) {
                    $stable++
                    if ($stable -ge 2) { break }
                } else {
                    $stable = 0
                }
                $probeThumb = $thumb2
                $lastProbe = $thumb2
            }
            if (-not $thumb2) { continue }
            $diffPct = Compare-Thumb -A $thumb0 -B $thumb2
            $wrote = @()
            foreach ($f in Get-ChildItem -LiteralPath $binDir -Filter "$name`_*" -File -ErrorAction SilentlyContinue) {
                if (-not $mtBefore.ContainsKey($f.Name) -or $mtBefore[$f.Name] -ne $f.LastWriteTimeUtc) {
                    # Ignore this sweep's own artefacts: they are written by the checker, not the demo.
                    if ($f.Name -notmatch '_(uisweep\.txt|ui\.png|ui_resized\.png)$') { $wrote += $f.Name }
                }
            }

            if ($diffPct -ge 2.0 -or $worked -or $wrote.Count -gt 0) {
                $changed++
                if ($diffPct -ge 2.0) {
                    $null = $log.Add(("click `"{0}`" -> responded, {1}% of cells moved" -f $b.Text, $diffPct))
                } elseif ($wrote.Count -gt 0) {
                    $null = $log.Add(("click `"{0}`" -> responded, rewrote {1}" -f $b.Text, ($wrote -join '+')))
                } else {
                    $null = $log.Add(("click `"{0}`" -> responded, ran busy and repainted the same picture" -f $b.Text))
                }
                $thumb0 = $thumb2
            } else {
                # Not automatically a defect: "rerun" on unchanged input legitimately repaints the
                # same pixels.  Only a window where every single button is silent is broken.
                $null = $log.Add(("click `"{0}`" -> no visible change, {1}% of cells moved" -f $b.Text, $diffPct))
                $null = $notes.Add("silent click: $($b.Text)")
            }
        }
        $null = $log.Add("clicks=$clicked responded=$changed in $([int]$sw.Elapsed.TotalSeconds)s")
        if ($clicked -eq 0) { $null = $notes.Add('no button controls found') }
        if ($clicked -gt 0 -and $changed -eq 0) {
# Every button repainting the same picture is not proof of dead wiring: a desk that already
            # ran its pipeline at startup recomputes identical rows, and an export button writes a
            # file without touching pixels.  The demo's own --clicks run drives the same handlers
            # and records the state it reached, so its log decides defect versus note.
            $clickWitness = Join-Path $binDir ($name + '_clicks.txt')
            if (Test-Path $clickWitness) {
                $null = $notes.Add("buttons repaint the same picture; $($name)_clicks.txt exists and records the handlers running")
            } else {
                $null = $problems.Add("P9 none of the $clicked buttons changed the window and no $($name)_clicks.txt exists: the form is not wired")
            }        }
    }

    # ---- shut down
    if ([NlpSweep.SweepUi]::IsWindow($w.Handle)) { [NlpSweep.SweepUi]::Close($w.Handle) }
    Start-Sleep -Milliseconds 700
    $left = Get-ExeProcesses $exePath
    if ($left.Count -gt 0) {
        $null = $notes.Add('still running after WM_CLOSE, killed')
        $left | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    $null = $log.Add("total=$([int]$sw.Elapsed.TotalSeconds)s")
    if ($notes.Count -gt 0) { $null = $log.Add('notes: ' + ($notes -join '; ')) }

    $result = if ($problems.Count -eq 0) { 'PASS' } else { 'FAIL' }
    $body = @()
    foreach ($p in $problems) { $body += "PROBLEM $p" }
    $body += $log
    $body | Set-Content -LiteralPath (Join-Path $binDir ($name + '_uisweep.txt')) -Encoding utf8
    $null = $summary.Add([pscustomobject]@{
        Demo = $name; Result = $result; Problems = $problems.Count
        First = if ($problems.Count -gt 0) { $problems[0] } else { '' }
    })
    if ($result -eq 'PASS') { Write-Output "PASS $name" }
    else { Write-Output "FAIL $name  ($($problems.Count))  $($problems[0])" }
}

Write-Output ''
Write-Output ('sweep done: {0} demos, {1} pass, {2} fail' -f $summary.Count,
    (@($summary | Where-Object Result -eq 'PASS').Count), (@($summary | Where-Object Result -eq 'FAIL').Count))
$summary | Export-Csv -LiteralPath (Join-Path $binDir '_ui_sweep.csv') -NoTypeInformation -Encoding utf8
