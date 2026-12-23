# Run the shared synthetic smoke without addressing a real Allium instance.
# Built from the index in a temporary copy; the production runner is unchanged.
param([string]$Flutter = '.tools/flutter/bin/flutter.bat')
$ErrorActionPreference = 'Stop'
$Flutter = (Resolve-Path $Flutter).Path
$env:CI = 'true'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$id = [guid]::NewGuid().ToString('N')
$dest = (New-Item -ItemType Directory ".tmp/w$($id.Substring(0,6))").FullName
$tree = git write-tree
if ($LASTEXITCODE) { throw 'Cannot snapshot index' }
git archive --format=tar -o "$dest/source.tar" $tree -- windows assets lib pubspec.yaml pubspec.lock tools/apple_smoke.dart analysis_options.yaml .metadata
if ($LASTEXITCODE) { throw 'Cannot export app sources' }
& "$env:SystemRoot/System32/tar.exe" -xf "$dest/source.tar" -C $dest
if ($LASTEXITCODE) { throw 'Cannot extract app sources' }
Push-Location $dest
try {
    $env:TEMP = $env:TMP = (New-Item -ItemType Directory 'temp').FullName
    foreach ($entry in @(@('main.cpp','Local\\Allium.'), @('win32_window.cpp','ALLIUM_RUNNER_WIN32_WINDOW'))) {
        $file = (Resolve-Path "windows/runner/$($entry[0])").Path
        $original = [IO.File]::ReadAllText($file)
        if (!$original.Contains($entry[1])) { throw 'Cannot isolate runner' }
        [IO.File]::WriteAllText($file, $original.Replace($entry[1], "$($entry[1])$id"))
    }
    & $Flutter pub get --offline
    if (!(Test-Path .flutter-plugins-dependencies)) { throw 'Cannot resolve local plugins' }
    $links = New-Item -ItemType Directory -Force 'windows/flutter/ephemeral/.plugin_symlinks'
    $plugins = Get-Content .flutter-plugins-dependencies -Raw | ConvertFrom-Json
    foreach ($plugin in $plugins.plugins.windows) {
        $link = Join-Path $links.FullName $plugin.name
        if (!(Test-Path $link)) { New-Item -ItemType Junction -Path $link -Target $plugin.path | Out-Null }
    }
    & $Flutter pub get --offline
    if ($LASTEXITCODE) { throw 'Offline setup failed' }
    & $Flutter build windows --debug --no-pub -t tools/apple_smoke.dart
    if ($LASTEXITCODE) { throw 'Desktop smoke build failed' }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = (Resolve-Path 'build/windows/x64/runner/Debug/allium.exe').Path
    $info.Arguments = '--startup'
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.WorkingDirectory = $dest
    $process = [Diagnostics.Process]::Start($info)
    if (!$process.WaitForExit(45000)) { $process.Kill(); throw 'Smoke timeout' }
    if ($process.ExitCode -ne 0 -or !(Test-Path temp/allium-smoke.ok)) { throw 'No smoke marker' }
    Get-Content temp/allium-smoke.ok
} finally { Pop-Location }
