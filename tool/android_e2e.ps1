<#
.SYNOPSIS
  Android end-to-end tests on a running emulator/device.

  1. Generates sample media with the bundled ffmpeg.exe (landscape H.264,
     rotated portrait, HEVC 1080p, silent clip, corrupt file).
  2. Starts `flutter test integration_test/<file> -d <device>`.
  3. In parallel, waits for the app to be installed and pushes the samples to
     /sdcard/Android/data/com.reelsmith.reelsmith/files/samples (the install
     wipes that folder, so this must happen after install), then writes
     `.ready`. The tests wait for that marker.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tool\android_e2e.ps1
  powershell -ExecutionPolicy Bypass -File tool\android_e2e.ps1 -Test integration_test\app_flow_test.dart
#>
param(
  [string]$Device = '',
  [string]$Test = 'integration_test',
  [string]$Name = ''   # optional: run only tests whose name contains this text
)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$pkg = 'com.reelsmith.reelsmith'
$remote = "/sdcard/Android/data/$pkg/files/samples"
$ff = 'assets\ffmpeg\ffmpeg.exe'
$out = 'build\e2e_samples'

if (-not $Device) {
  $Device = (adb devices | Select-String -Pattern '^(\S+)\s+device$' | Select-Object -First 1).Matches.Groups[1].Value
  if (-not $Device) { throw 'No Android device/emulator connected (adb devices).' }
}
Write-Host "Device: $Device"

New-Item -ItemType Directory -Force $out | Out-Null
function Gen([string]$name, [string[]]$a) {
  if (Test-Path "$out\$name") { return }
  & $ff -hide_banner -loglevel error -y @a "$out\$name"
  if ($LASTEXITCODE -ne 0) { throw "ffmpeg failed for $name" }
}
Gen 'Landscape clip.mp4' @('-f', 'lavfi', '-i', 'testsrc2=s=1280x720:r=30:d=8', '-f', 'lavfi', '-i', 'sine=f=440:d=8', '-c:v', 'libx264', '-preset', 'veryfast', '-g', '30', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest')
Gen 'Portrait rotated.mp4' @('-display_rotation', '90', '-i', "$out\Landscape clip.mp4", '-c', 'copy')
Gen 'HEVC 1080p.mp4' @('-f', 'lavfi', '-i', 'testsrc2=s=1920x1080:r=30:d=5', '-f', 'lavfi', '-i', 'sine=f=330:d=5', '-c:v', 'libx265', '-preset', 'fast', '-tag:v', 'hvc1', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest', '-x265-params', 'log-level=error')
Gen 'Silent clip.mp4' @('-f', 'lavfi', '-i', 'testsrc2=s=640x360:r=30:d=4', '-c:v', 'libx264', '-preset', 'veryfast', '-pix_fmt', 'yuv420p')
if (-not (Test-Path "$out\Corrupt.mp4")) { $b = New-Object byte[] 20000; (New-Object Random 42).NextBytes($b); [IO.File]::WriteAllBytes((Resolve-Path $out).Path + '\Corrupt.mp4', $b) }

# Background pusher: the test creates $remote from inside the app (so the
# folder has the app as owner — if adb creates it, the app is denied access).
# Wait for that folder, then push samples and the .ready marker.
$pusher = Start-Job -ArgumentList $Device, $remote, (Resolve-Path $out).Path -ScriptBlock {
  param($dev, $remote, $src)
  for ($i = 0; $i -lt 900; $i++) {
    $exists = (adb -s $dev shell "[ -d '$remote' ] && echo yes" 2>$null) -match 'yes'
    $ready = (adb -s $dev shell "[ -f '$remote/.ready' ] && echo yes" 2>$null) -match 'yes'
    if ($exists -and -not $ready) {
      # Pre-grant the progress-notification permission so its dialog never
      # covers the app under test.
      adb -s $dev shell pm grant com.reelsmith.reelsmith android.permission.POST_NOTIFICATIONS 2>$null | Out-Null
      Get-ChildItem $src -Filter *.mp4 | ForEach-Object { adb -s $dev push $_.FullName "$remote/" | Out-Null }
      adb -s $dev shell touch "$remote/.ready" | Out-Null
      'pushed'
    }
    Start-Sleep -Milliseconds 500
  }
}

try {
  if ($Name) { flutter test $Test -d $Device --plain-name $Name } else { flutter test $Test -d $Device }
  $code = $LASTEXITCODE
} finally {
  Stop-Job $pusher -ErrorAction SilentlyContinue
  Remove-Job $pusher -Force -ErrorAction SilentlyContinue
}
exit $code
