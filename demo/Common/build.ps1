# Build one NLP demo with lazbuild.
#
# Usage:  pwsh -File build.ps1 -Demo _501_NLP_TextLab
#         pwsh -File build.ps1 -Demo _501_NLP_TextLab -Clean
#
# Why a script: the same two things go wrong on every build of this port - the
# running exe holds the image locked (lazbuild then reports
# "Can't create object file (error code 5)") and a stale .ppu from a previous
# search path is reused.  Both are handled here, once.
#
# No path in this file is absolute except the lazbuild fallback, which is the
# toolchain, not project content: pass -LazBuild or put lazbuild on PATH and the
# fallback is never used.

param(
  [Parameter(Mandatory = $true)][string]$Demo,
  [switch]$Clean,
  [string]$LazBuild = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$proj = Join-Path $root "$Demo\$Demo.lpi"

if (-not (Test-Path -LiteralPath $proj)) {
  Write-Host "project not found: $proj"
  exit 2
}

if ($LazBuild -eq '') {
  $cmd = Get-Command lazbuild -ErrorAction SilentlyContinue
  if ($cmd) { $LazBuild = $cmd.Source }
  elseif (Test-Path 'C:\lazarus\lazbuild.exe') { $LazBuild = 'C:\lazarus\lazbuild.exe' }
  else { Write-Host 'lazbuild not found; pass -LazBuild <path>'; exit 3 }
}

# Windows keeps the running image locked; a rebuild of a live demo always fails.
Get-Process -Name $Demo -ErrorAction SilentlyContinue | Stop-Process -Force

$lib = Join-Path $root "Temp\lib\$Demo"
if ($Clean -and (Test-Path -LiteralPath $lib)) {
  Remove-Item -LiteralPath $lib -Recurse -Force
}

$args = @($proj)
if ($Clean) { $args = @('--build-all') + $args }

& $LazBuild @args
$code = $LASTEXITCODE
Write-Host "lazbuild exit=$code project=$Demo"
exit $code
