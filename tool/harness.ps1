<#
.SYNOPSIS
  Reelsmith verification harness: format check, static analysis, unit + widget
  tests, real-FFmpeg end-to-end tests and (optionally) a release build.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tool\harness.ps1
  powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Quick
  powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Build
  powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Android          # + on-device Android e2e
  powershell -ExecutionPolicy Bypass -File tool\harness.ps1 -Coverage         # + coverage\html\index.html, coverage\summary.md
#>
param(
  [switch]$Quick,  # skip e2e (real ffmpeg) tests
  [switch]$Build,  # also run `flutter build windows --release` (+ apk with -Android)
  [switch]$Android, # run on-device Android e2e (needs a running emulator/device)
  [switch]$Fix,     # apply `dart format` instead of only checking
  [switch]$Coverage # collect line coverage (host tests) and write coverage/html + coverage/summary.md
)

$ErrorActionPreference = 'Continue'
Set-Location (Split-Path -Parent $PSScriptRoot)
$results = [ordered]@{}
$sw = [Diagnostics.Stopwatch]::StartNew()

function Step([string]$name, [scriptblock]$body) {
  Write-Host "`n=== $name ===" -ForegroundColor Cyan
  $t = [Diagnostics.Stopwatch]::StartNew()
  & $body
  $ok = ($LASTEXITCODE -eq 0)
  $results[$name] = @{ ok = $ok; secs = [math]::Round($t.Elapsed.TotalSeconds, 1) }
  if ($ok) { Write-Host "PASS $name" -ForegroundColor Green } else { Write-Host "FAIL $name" -ForegroundColor Red }
}

Step 'pub get' { flutter pub get | Out-Null }

if ($Fix) {
  Step 'format (apply)' { dart format -l 160 lib test tool integration_test | Out-Null }
} else {
  Step 'format (check)' { dart format -l 160 --output=none --set-exit-if-changed lib test tool integration_test }
}

Step 'analyze' { flutter analyze }

# specs/: every file <= 600 lines; every submodule spec has the 6 sections.
Step 'specs integrity' {
  $bad = 0
  $sections = '^## 1\. Overview', '^## 2\. APIs and Use Cases', '^## 3\. Data Flows', '^## 4\. Entry Points', '^## 5\. Edge Cases', '^## 6\. History'
  foreach ($f in Get-ChildItem specs -Recurse -Filter *.md) {
    $lines = Get-Content $f.FullName
    if ($lines.Count -gt 600) { Write-Host "  $($f.FullName): $($lines.Count) lines (> 600)" -ForegroundColor Red; $bad++ }
    if ($f.Name -ne 'index.md' -and $f.Directory.Name -ne 'common') {
      foreach ($s in $sections) { if (-not ($lines -match $s)) { Write-Host "  $($f.Name): missing '$s'" -ForegroundColor Red; $bad++ } }
    }
    # Relative markdown links must resolve (anchors and :line suffixes ignored).
    foreach ($m in [regex]::Matches(($lines -join "`n"), '\]\(([^)\s]+)\)')) {
      $target = $m.Groups[1].Value
      if ($target -match '^(https?:|mailto:|#)') { continue }
      $path = ($target -replace '#.*$', '') -replace ':\d+(-\d+)?$', ''
      if (-not $path) { continue }
      if (-not (Test-Path (Join-Path $f.DirectoryName $path))) { Write-Host "  $($f.Name): broken link '$target'" -ForegroundColor Red; $bad++ }
    }
  }
  # Every submodule spec is reachable from index.md.
  $index = Get-Content specs\index.md -Raw
  foreach ($f in Get-ChildItem specs -Recurse -Filter *.md | Where-Object { $_.Name -ne 'index.md' -and $_.Directory.Name -ne 'common' -and $_.Directory.Parent.Name -eq 'specs' }) {
    $rel = "$($f.Directory.Name)/$($f.Name)"
    if (-not $index.Contains("($rel)")) { Write-Host "  index.md: no link to $rel" -ForegroundColor Red; $bad++ }
  }
  $global:LASTEXITCODE = [int]($bad -gt 0)
}

# Rule 10: dependencies must be MIT / BSD / Apache-2.0 (reviewed exceptions in tool/license_exceptions.txt).
Step 'licenses' { dart run tool/check_licenses.dart }

if ($Coverage) {
  if (Test-Path coverage) { Remove-Item -Recurse -Force coverage }
  Step 'unit + widget tests' { flutter test --coverage --exclude-tags e2e }
} else {
  Step 'unit + widget tests' { flutter test --exclude-tags e2e }
}

if (-not $Quick) {
  if (Test-Path 'assets\ffmpeg\ffmpeg.exe') {
    if ($Coverage) {
      # Own tracefile; tool/coverage_report.dart merges it (flutter's --merge-coverage needs lcov/Perl).
      Step 'e2e (real ffmpeg)' { flutter test --coverage --coverage-path coverage/e2e.info --tags e2e }
    } else {
      Step 'e2e (real ffmpeg)' { flutter test --tags e2e }
    }
  } else {
    # Recorded as a failure so a missing toolchain never looks like a green run.
    Step 'e2e (real ffmpeg)' { Write-Host '  assets\ffmpeg\ffmpeg.exe missing — run with -Quick to skip on purpose' -ForegroundColor Red; $global:LASTEXITCODE = 1 }
  }
}

if ($Coverage) { Step 'coverage report' { dart run tool/coverage_report.dart } }

if (-not $Quick -and (Test-Path 'assets\ffmpeg\ffmpeg.exe')) {
  # The real Windows app: FFmpeg engine, libmpv preview, AI chat (on-device) → export.
  Step 'windows e2e (app flow)' { flutter test integration_test\windows_flow_test.dart -d windows }
}

if ($Android) {
  # Fail fast with a clear message instead of a long timeout inside flutter test.
  Step 'android device' {
    $dev = adb devices | Select-String -Pattern '^(\S+)\s+device$' | Select-Object -First 1
    if ($dev) { Write-Host "  $($dev.Matches.Groups[1].Value)"; $global:LASTEXITCODE = 0 } else { Write-Host '  No emulator/device in `adb devices`' -ForegroundColor Red; $global:LASTEXITCODE = 1 }
  }
}
if ($Android -and $results['android device'].ok) {
  Step 'android e2e (engine)' { powershell -ExecutionPolicy Bypass -File tool\android_e2e.ps1 -Test integration_test\android_engine_test.dart }
  Step 'android e2e (app flow)' { powershell -ExecutionPolicy Bypass -File tool\android_e2e.ps1 -Test integration_test\app_flow_test.dart }
}

if ($Build) {
  Step 'build windows --release' { flutter build windows --release }
  if ($Android) { Step 'build apk --release' { flutter build apk --release } }
}

Write-Host "`n=== Summary ($([math]::Round($sw.Elapsed.TotalSeconds,1)) s) ===" -ForegroundColor Cyan
$failed = 0
foreach ($k in $results.Keys) {
  $r = $results[$k]
  $mark = if ($r.ok) { 'PASS' } else { $failed++; 'FAIL' }
  $color = if ($r.ok) { 'Green' } else { 'Red' }
  Write-Host ("{0,-28} {1}  ({2}s)" -f $k, $mark, $r.secs) -ForegroundColor $color
}
if ($failed -gt 0) {
  Write-Host "`n$failed step(s) failed. See docs/harness/EDGE_CASES.md for what to re-verify manually." -ForegroundColor Red
  exit 1
}
Write-Host "`nAll green. Re-check the manual (eye) rows in docs/harness/EDGE_CASES.md for areas you touched." -ForegroundColor Green
exit 0
