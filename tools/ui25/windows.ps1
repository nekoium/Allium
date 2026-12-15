$ErrorActionPreference = "Stop"
if ($env:RUNNER_ENVIRONMENT -ne "github-hosted" -or $env:GITHUB_REF -ne "refs/heads/nekoium/allium-ui-v2") {throw "Hosted acceptance branch only"}
$flutter = "$PWD/.tools/flutter/bin/flutter.bat"
$exe = "$PWD/build/windows/x64/runner/Debug/allium.exe"
$profileDir = "$PWD/.tmp/profile"
$run = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$approval = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"
# Disposable VM registry fixture. Query through the production native channel.
foreach ($key in @($run,$approval)) {
  if (!(Test-Path $key)) {New-Item $key -Force | Out-Null}
}
New-ItemProperty $run -Name Allium -PropertyType String -Value "`"$exe`" --startup" -Force | Out-Null
New-ItemProperty $approval -Name Allium -PropertyType Binary -Value ([byte[]](3,0,0,0,0,0,0,0,0,0,0,0)) -Force | Out-Null
function Capture($variant, $target, $baseline) {
  & $flutter build windows --debug --no-pub "--dart-define=BASELINE=$baseline" -t ".tmp/$target.dart"
  if ($LASTEXITCODE) {throw "Build failed: $target"}
  $info = [System.Diagnostics.ProcessStartInfo]::new($exe)
  $info.UseShellExecute = $false
  $info.WorkingDirectory = $PWD.Path
  $info.CreateNoWindow = $true
  $proc = [System.Diagnostics.Process]::Start($info)
  try {
    if (!$proc.WaitForExit(240000)) { $proc.Kill(); throw "Capture timed out" }
  } finally {
    if (Test-Path "$profileDir/shots") {Move-Item "$profileDir/shots" "evidence/$variant"}
  }
  Move-Item $profileDir "$PWD/.tmp/$variant-profile"
  Get-Content "evidence/$variant/results.txt"
}
Capture current client false
Get-ChildItem -Path "$env:USERPROFILE/Downloads" -Filter "Riverwalk-*.pdf" | Select-Object Name,Length | Out-File evidence/downloads.txt
Add-Type -Name HotkeyCheck -Namespace Inbox25 -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool RegisterHotKey(System.IntPtr owner, int id, uint modifiers, uint key);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool UnregisterHotKey(System.IntPtr owner, int id);
"@
if (![Inbox25.HotkeyCheck]::RegisterHotKey([IntPtr]::Zero, 25, 3, 81)) {throw "Unable to stage shortcut conflict"}
try { Capture baseline previous true }
finally { [Inbox25.HotkeyCheck]::UnregisterHotKey([IntPtr]::Zero, 25) | Out-Null }
$report = Get-Content evidence/current/results.txt
if ($report -notcontains "Native shortcut registered" -or (Get-Content evidence/baseline/results.txt) -notcontains "Native shortcut unavailable") {throw "Shortcut check failed"}
if ($report -notcontains "DONE" -or ($report -match "ERROR|inbox: false") -or !($report -match "blocked: true")) {throw "Check current client report"}
