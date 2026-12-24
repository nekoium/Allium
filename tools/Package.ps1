param([string]$Flutter = 'flutter', [ValidatePattern('^[D-Z]$')][string]$BuildDrive = 'Y', [string]$OutputDirectory = 'dist')
$ErrorActionPreference = 'Stop'
Push-Location "$PSScriptRoot/.."
try {
    # A neutral drive keeps generated Dart registration paths out of the package.
    $project = $PWD.Path
    $drive = "${BuildDrive}:"
    if (Test-Path "$drive/") { throw "Release build drive $drive is already in use; choose -BuildDrive." }
    & subst $drive (Split-Path $project)
    if ($LASTEXITCODE -ne 0) { throw 'Could not map the release build drive' }
    try {
        Push-Location ("$drive/" + (Split-Path $project -Leaf))
        try {
            & $Flutter build windows --release --no-pub --obfuscate --split-debug-info=.tmp/symbols
            if ($LASTEXITCODE -ne 0) { throw 'Windows Release build failed; remove stale build/windows output if its source path changed.' }
        } finally { Pop-Location }
    } finally { & subst $drive /D }
    $versionLine = Select-String -Path pubspec.yaml -Pattern '^version:\s*(\d+\.\d+\.\d+)'
    if (!$versionLine) { throw 'Missing release version in pubspec.yaml' }
    $version = $versionLine.Matches[0].Groups[1].Value
    $stage = Join-Path $PWD "$OutputDirectory/stage-$version"
    if (Test-Path $stage) { throw "Staging folder already exists: $stage; remove it before repackaging." }
    $folder = Join-Path $stage 'Allium'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $release = Join-Path $PWD 'build/windows/x64/runner/Release'
    Copy-Item "$release/*" $folder -Recurse
    # Release symbols stay local; include only runtime files in the archive.
    Get-ChildItem $folder -Recurse -File -Include *.pdb,*.ilk,*.exp,*.lib | Remove-Item
    Copy-Item README.md,LICENSE,SKILL.md $folder
    New-Item -ItemType Directory -Path "$folder/assets" | Out-Null
    Copy-Item assets/allium.svg "$folder/assets/"

    $vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
    $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (!$vs) { throw 'Visual Studio C++ Build Tools were not found' }
    $redist = Get-ChildItem "$vs/VC/Redist/MSVC" -Directory |
        Where-Object Name -Match '^\d+\.\d+\.\d+$' | Sort-Object Name -Descending | Select-Object -First 1
    $crt = Join-Path $redist.FullName 'x64/Microsoft.VC143.CRT'
    if (!(Test-Path "$crt/msvcp140.dll")) { throw 'Redistributable x64 Visual C++ runtime was not found' }
    Copy-Item "$crt/*.dll" $folder
    Copy-Item tools/VC_REDIST_LICENSE.txt $folder

    $notices = Join-Path $release 'data/flutter_assets/NOTICES.Z'
    if (!(Test-Path $notices)) { throw 'Flutter dependency license bundle was not found' }
    $source = [IO.File]::OpenRead($notices)
    $decoder = [IO.Compression.GZipStream]::new($source, [IO.Compression.CompressionMode]::Decompress)
    $reader = [IO.StreamReader]::new($decoder)
    try { $licenseText = $reader.ReadToEnd() }
    finally { $reader.Dispose(); $decoder.Dispose(); $source.Dispose() }
    $sdkRoot = Split-Path (Split-Path (Get-Command $Flutter).Source)
    $flutterLicense = Join-Path $sdkRoot 'LICENSE'
    if (!(Test-Path $flutterLicense)) { throw 'Flutter SDK license was not found' }
    $engineLicense = Join-Path $sdkRoot 'bin/cache/pkg/sky_engine/LICENSE'
    if (!(Test-Path $engineLicense)) { throw 'Flutter engine license was not found' }
    $licenseText += "`n`nFlutter SDK`n" + [IO.File]::ReadAllText($flutterLicense)
    $licenseText += "`n`nFlutter Windows engine`n" + [IO.File]::ReadAllText($engineLicense)
    [IO.File]::WriteAllText((Join-Path $folder 'THIRD_PARTY_NOTICES.txt'), $licenseText)

    foreach ($required in 'allium.exe','flutter_windows.dll','data/app.so','data/icudtl.dat','data/flutter_assets/AssetManifest.bin','msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll') {
        if (!(Test-Path (Join-Path $folder $required))) { throw "Missing runtime file: $required" }
    }
    # Source maps and private filesystem paths must not enter public artifacts.
    $privatePattern = '(?i)(?:[a-z]:[\\/]Users[\\/]|/(?:Users|home)/|gemini\.google\.com/app/|github_pat_[A-Za-z0-9_]{20,}|gh[pousr]_[A-Za-z0-9_]{20,})'
    foreach ($file in Get-ChildItem $folder -Recurse -File) {
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
        if ([Text.Encoding]::UTF8.GetString($bytes) -match $privatePattern -or [Text.Encoding]::Unicode.GetString($bytes) -match $privatePattern) {
            throw "Private data pattern in packaged file: $($file.Name)"
        }
    }
    $archive = Join-Path $PWD "$OutputDirectory/Allium-$version-windows-x64.zip"
    Compress-Archive -Path $folder -DestinationPath $archive -Force
    $hash = (Get-FileHash $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $([IO.Path]::GetFileName($archive))" | Set-Content "$archive.sha256" -Encoding ascii
    Write-Output "Package: $archive"
    Write-Output "SHA256: $hash"
    Write-Output "Bytes: $((Get-Item $archive).Length)"
} finally { Pop-Location }
