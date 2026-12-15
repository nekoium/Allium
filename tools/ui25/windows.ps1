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
Add-Type -Name Tray -Namespace Inbox25 -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("user32.dll")]
static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
[System.Runtime.InteropServices.DllImport("user32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
static extern IntPtr FindWindow(string cls, string title);
[System.Runtime.InteropServices.DllImport("user32.dll")]
static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);
[System.Runtime.InteropServices.DllImport("user32.dll")]
static extern IntPtr SendMessageTimeout(IntPtr window, uint message, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
[System.Runtime.InteropServices.DllImport("user32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
static extern int GetMenuString(IntPtr menu, uint item, System.Text.StringBuilder value, int length, uint flags);
public static string ReadLabel(int pid) {
  int owner;
  IntPtr window = FindWindow("ALLIUM_RUNNER_WIN32_WINDOW", null);
  GetWindowThreadProcessId(window, out owner);
  if (owner != pid) return "No client window";
  // Deliver the notification icon context callback to this disposable client.
  PostMessage(window, 0x401, (IntPtr)1, (IntPtr)0x205);
  try {
    for (int n=0; n<40; n++) {
      System.Threading.Thread.Sleep(50);
      IntPtr popup = FindWindow("#32768", null);
      GetWindowThreadProcessId(popup, out owner);
      if (owner != pid) continue;
      IntPtr menu;
      SendMessageTimeout(popup, 0x1e1, IntPtr.Zero, IntPtr.Zero, 2, 250, out menu);
      var text = new System.Text.StringBuilder(128);
      if (menu != IntPtr.Zero && GetMenuString(menu, 0, text, text.Capacity, 0x400) > 0) return text.ToString();
    }
    return "Menu unavailable";
  } finally { PostMessage(window, 0x1f, IntPtr.Zero, IntPtr.Zero); }
}
"@
# Windows defaults to 1x. Before accepting either variant, verify the template
# ratio and raw PNG dimensions against results.txt (docs/VALIDATION.md).
# The checks below do not enforce the 2x and 760-pixel minimums.
function Capture($variant, $target, $baseline) {
  & $flutter build windows --debug --no-pub "--dart-define=BASELINE=$baseline" -t ".tmp/$target.dart"
  if ($LASTEXITCODE) {throw "Build failed: $target"}
  $info = [System.Diagnostics.ProcessStartInfo]::new($exe)
  $info.UseShellExecute = $false
  $info.WorkingDirectory = $PWD.Path
  $info.CreateNoWindow = $true
  $proc = [System.Diagnostics.Process]::Start($info)
  try {
    for ($i=0; $i -lt 120 -and !$proc.HasExited; $i++) {
      if (Test-Path "$profileDir/shots/380-1-confirm.png") {break}
      Start-Sleep -Milliseconds 250
    }
    $label = [Inbox25.Tray]::ReadLabel($proc.Id)
    $label | Out-File "evidence/$variant-tray.txt"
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
if ((Get-Content evidence/current-tray.txt) -ne "Allium`tCtrl+Alt+Q" -or (Get-Content evidence/baseline-tray.txt) -ne "Allium") {throw "Unexpected native menu label"}
if (($report -match "Cancel focused: true").Count -ne 4) {throw "Missing keyboard focus evidence"}
if ($report -notcontains "Native shortcut registered" -or (Get-Content evidence/baseline/results.txt) -notcontains "Native shortcut unavailable") {throw "Shortcut check failed"}
if ($report -notcontains "DONE" -or ($report -match "ERROR|inbox: false") -or !($report -match "blocked: true")) {throw "Check current client report"}
