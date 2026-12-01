# Flutter normally uses directory symlinks. Junctions work without Developer Mode.
param([string]$Flutter = ".tools/flutter/bin/flutter.bat")
$ErrorActionPreference = "Stop"
& $Flutter pub get
$pubExit = $LASTEXITCODE
if (!(Test-Path .flutter-plugins-dependencies)) { throw "pub get failed ($pubExit)" }
$plugins = Get-Content .flutter-plugins-dependencies -Raw | ConvertFrom-Json
$links = Join-Path $PWD "windows/flutter/ephemeral/.plugin_symlinks"
New-Item -ItemType Directory -Force $links | Out-Null
foreach ($plugin in $plugins.plugins.windows) {
    $link = Join-Path $links $plugin.name
    if (!(Test-Path $link)) {
        New-Item -ItemType Junction -Path $link -Target $plugin.path | Out-Null
    }
}
if ($pubExit -ne 0) {
    Write-Host "Plugin junctions prepared; use flutter commands with --no-pub."
}
