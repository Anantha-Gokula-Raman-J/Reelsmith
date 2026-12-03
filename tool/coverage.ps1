<#
.SYNOPSIS
  Line-coverage report for Reelsmith: runs the host tests with coverage
  (unit + widget, plus the real-FFmpeg e2e suite unless -Quick) and writes
  coverage/html/index.html and coverage/summary.md (tool/coverage_report.dart,
  no genhtml needed).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tool\coverage.ps1
  powershell -ExecutionPolicy Bypass -File tool\coverage.ps1 -Quick -Min 80
  powershell -ExecutionPolicy Bypass -File tool\coverage.ps1 -Open
#>
param(
  [switch]$Quick,     # skip the real-FFmpeg e2e tests
  [double]$Min = 0,   # fail when total line coverage is below this percentage
  [switch]$Open       # open the HTML report when done
)

$ErrorActionPreference = 'Continue'
Set-Location (Split-Path -Parent $PSScriptRoot)
if (Test-Path coverage) { Remove-Item -Recurse -Force coverage }

Write-Host '=== unit + widget tests (coverage) ===' -ForegroundColor Cyan
flutter test --coverage --exclude-tags e2e
if ($LASTEXITCODE -ne 0) { Write-Host 'Tests failed; report not written.' -ForegroundColor Red; exit 1 }

if (-not $Quick) {
  if (Test-Path 'assets\ffmpeg\ffmpeg.exe') {
    Write-Host '=== e2e (real ffmpeg, coverage merged) ===' -ForegroundColor Cyan
    # Own tracefile; tool/coverage_report.dart merges it (flutter's --merge-coverage needs lcov/Perl).
    flutter test --coverage --coverage-path coverage/e2e.info --tags e2e
    if ($LASTEXITCODE -ne 0) { Write-Host 'e2e tests failed; report not written.' -ForegroundColor Red; exit 1 }
  } else {
    Write-Host 'assets\ffmpeg\ffmpeg.exe missing: e2e skipped (use -Quick to skip on purpose).' -ForegroundColor Yellow
  }
}

$reportArgs = @('run', 'tool/coverage_report.dart')
if ($Min -gt 0) { $reportArgs += @('--min', "$Min") }
dart @reportArgs
$code = $LASTEXITCODE
if ($Open -and (Test-Path coverage\html\index.html)) { Start-Process (Resolve-Path coverage\html\index.html) }
exit $code
