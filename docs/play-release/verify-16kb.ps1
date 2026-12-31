[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Bundletool,
    [Parameter(Mandatory)][ValidatePattern('^emulator-[0-9]+$')][string]$Emulator,
    [string]$AndroidSdk = "$env:LOCALAPPDATA\Android\sdk",
    [string]$Archive = "$HOME\FocusGuard-private\releases",
    [switch]$SplitDebugInfo
)
$ErrorActionPreference = 'Stop'
$env:GRADLE_OPTS = '-Djava.net.preferIPv4Stack=true'
$tools = Join-Path $AndroidSdk 'build-tools\36.0.0'
$elf = Join-Path $AndroidSdk 'ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64\bin\llvm-readelf.exe'
$adb = Join-Path $AndroidSdk 'platform-tools\adb.exe'
$Bundletool = (Resolve-Path -LiteralPath $Bundletool).Path
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed ($LASTEXITCODE)" }
}
function Convert-Hex([string]$Number) {
    return [Convert]::ToInt64($Number,16)
}
function Test-NativeLibrary([string]$File, [string]$Entry) {
    $lines = Invoke-Checked $elf @('-Wl',$File)
    $lines | Out-File -FilePath "$File.headers.txt" -Encoding utf8
    $loads = @()
    $relros = @()
    foreach ($line in $lines) {
        $parts = $line.Trim() -split '\s+'
        if ($parts[0] -notin 'LOAD','GNU_RELRO') { continue }
        $start = Convert-Hex $parts[2]
        $end = $start + (Convert-Hex $parts[5])
        $span = [pscustomobject]@{ Start=$start; End=$end }
        if ($parts[0] -eq 'LOAD') {
            $loads += $span
            $alignment = Convert-Hex $parts[-1]
            if ($alignment -lt 16384 -or ($start - (Convert-Hex $parts[1])) % 16384 -ne 0) {
                throw "LOAD alignment or offset failed for $Entry"
            }
        } else { $relros += $span }
    }
    if (!$loads.Count) { throw "No LOAD headers for $Entry" }
    foreach ($span in $relros) {
        $tail = @($loads | Where-Object { $_.Start -le $span.Start -and $_.End -eq $span.End })
        if ($span.End % 16384 -ne 0 -and !$tail.Count) {
            throw "RELRO ends inside a shared page in $Entry"
        }
    }
    Write-Host "$Entry passed ($($loads.Count) LOAD, $($relros.Count) GNU_RELRO)"
}
function Test-NativeArchive([string]$File) {
    $folder = Join-Path $out ([IO.Path]::GetFileName($File) + '.headers')
    New-Item -ItemType Directory -Path $folder | Out-Null
    $zip = [IO.Compression.ZipFile]::OpenRead($File)
    try {
        $libraries = @($zip.Entries | Where-Object { $_.FullName -match '\.so$' })
        foreach ($required in 'libflutter.so','libapp.so') {
            if ($libraries.Name -notcontains $required) { throw "Missing $required in $File" }
        }
        $i = 0
        foreach ($entry in $libraries) {
            $i++
            $name = $entry.FullName -replace '[^A-Za-z0-9_.-]','_'
            $dest = Join-Path $folder "$i-$name"
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$dest)
            Test-NativeLibrary $dest $entry.FullName
        }
    } finally { $zip.Dispose() }
}
foreach ($path in $elf,$adb,"$tools\zipalign.exe","$tools\apksigner.bat") {
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Tool missing $path" }
}
Push-Location "$PSScriptRoot\..\..\mobile"
try {
    $version = (Select-String -Path pubspec.yaml -Pattern '^version:\s+([0-9.+]+)\s*$').Matches.Groups[1].Value
    if (!$version) { throw 'Missing release version' }
    $out = [IO.Path]::GetFullPath((Join-Path $Archive "$version-$(Get-Date -Format yyyyMMdd-HHmmss)"))
    if ($out.StartsWith((Resolve-Path ..).Path + '\',[StringComparison]::OrdinalIgnoreCase)) {
        throw 'Choose a private archive outside the repository'
    }
    New-Item -Path $out -ItemType Directory -Force | Out-Null
    Push-Location android
    try { Invoke-Checked '.\gradlew.bat' @(':app:validateUploadSigning','--no-configuration-cache') }
    finally { Pop-Location }
    foreach ($kind in 'appbundle','apk') {
        $options = @('build',$kind,'--release','--dart-define=FOCUSGUARD_API=')
        if ($kind -eq 'apk') { $options += '--split-per-abi' }
        if ($SplitDebugInfo) { $options += "--split-debug-info=$out\$kind-symbols" }
        $started = (Get-Date).ToUniversalTime().AddSeconds(-5)
        Invoke-Checked 'flutter' $options
        Copy-Item -LiteralPath 'build\app\outputs\mapping\release\mapping.txt' -Destination "$out\$kind-mapping.txt"
        if ($kind -eq 'appbundle') {
            $aab = "$out\app-release.aab"
            Copy-Item 'build\app\outputs\bundle\release\app-release.aab' $aab
            Invoke-Checked 'jarsigner' @('-verify','-verbose','-certs',$aab) | Out-File "$out\aab-signing.txt"
            Invoke-Checked 'keytool' @('-printcert','-jarfile',$aab)
            $config = Invoke-Checked 'java' @('-jar',$Bundletool,'dump','config',"--bundle=$aab")
            $config | Out-File "$out\bundle-config.txt"
            if (($config -join ' ') -notmatch '\bPAGE_ALIGNMENT_16K\b') { throw 'Bundle lacks PAGE_ALIGNMENT_16K' }
        }
    }
    foreach ($abi in 'armeabi-v7a','arm64-v8a','x86_64') {
        $apk = "$out\app-$abi-release.apk"
        $source = Get-Item -LiteralPath "build\app\outputs\flutter-apk\app-$abi-release.apk"
        if ($source.LastWriteTimeUtc -lt $started) {
            throw "Stale split $abi. Rebuild in a clean workspace."
        }
        Copy-Item -LiteralPath $source.FullName -Destination $apk
        Invoke-Checked "$tools\zipalign.exe" @('-c','-P','16','-v','4',$apk) | Out-File "$apk.zipalign.txt"
        $signature = Invoke-Checked "$tools\apksigner.bat" @('verify','--verbose','--print-certs',$apk)
        $signature | Tee-Object -FilePath "$apk.signing.txt"
        if (($signature -join ' ') -notmatch 'Verified using v2 scheme[^:]*:\s*true') { throw 'APK lacks v2 signature' }
        Test-NativeArchive $apk
    }
    Test-NativeArchive $aab
    Get-ChildItem -LiteralPath $out -File | Get-FileHash -Algorithm SHA256 | Export-Csv "$out\hashes.csv" -NoTypeInformation
    $size = Invoke-Checked $adb @('-s',$Emulator,'shell','getconf','PAGE_SIZE')
    if (("$size").Trim() -ne '16384') { throw "Expected 16384, got $size" }
    Write-Host "Static checks and emulator page-size probe passed. Archive $out"
    Write-Host 'Compare signer fingerprints and complete runtime QA before submission.'
} finally { Pop-Location }
