$ErrorActionPreference='Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:GITHUB_REPOSITORY -ne 'nekoium/Allium') {throw 'Hosted only'}
& ./.tools/flutter/bin/flutter.bat build windows --debug --no-pub -t .tmp/client.dart
if ($LASTEXITCODE) {throw 'Windows build failed'}
Add-Type -AssemblyName System.Windows.Forms
# Initialize WinForms and OLE before timing the baseline's first paste.
# On a cold VM the first GetImage can take longer than the entire copy.
[Windows.Forms.Clipboard]::SetText('warmup')
if ([Windows.Forms.Clipboard]::GetImage() -or [Windows.Forms.Clipboard]::GetText() -ne 'warmup') {
  throw 'Clipboard reader failed its synthetic preflight'
}
$info=[Diagnostics.ProcessStartInfo]::new("$PWD/build/windows/x64/runner/Debug/allium.exe", '--startup')
$info.UseShellExecute=$false
$info.CreateNoWindow=$true
$client=[Diagnostics.Process]::Start($info)
try {
  $failures=0
  foreach ($name in 'before-now','before-later','after-now','after-later','external-now','external-later','rapid-later','images-later') {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while (!(Test-Path ".tmp/$name")) {
      if ($client.HasExited -or $timer.Elapsed.TotalSeconds -gt 60) {throw "Missing $name"}
      Start-Sleep -Milliseconds 1
    }
    $timer.Restart()
    if ($name -eq 'external-now') {[Windows.Forms.Clipboard]::SetText('external')}
    $bitmap=[Windows.Forms.Clipboard]::GetImage()
    if ($bitmap) {
      $actual="$($bitmap.Width)x$($bitmap.Height) $($bitmap.GetPixel(1,1).ToArgb().ToString('x8'))"
      $bitmap.Dispose()
    } else {$actual=[Windows.Forms.Clipboard]::GetText()}
    $expected=switch -Wildcard ($name) {
      'before-now' {'previous'}
      'external-*' {'external'}
      'rapid-later' {'newer'}
      'images-later' {'64x48 ff1144cc'}
      default {'4096x3072 ffcc3311'}
    }
    if ($actual -ne $expected) {$failures++}
    "$name $actual ($($timer.ElapsedMilliseconds) ms) expected $expected" | Tee-Object -FilePath evidence/paste.txt -Append
    New-Item ".tmp/$name.done" | Out-Null
  }
  if (!$client.WaitForExit(30000) -or $client.ExitCode -or $failures) {throw 'Paste checks failed'}
} finally {
  if (!$client.HasExited) {$client.Kill()}
  if (Test-Path evidence/client.txt) {Get-Content evidence/client.txt}
}
