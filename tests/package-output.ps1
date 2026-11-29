param(
    [Parameter(Mandatory = $true)]
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$version = (Get-Content -LiteralPath (Join-Path $repoRoot 'VERSION') -Raw).Trim()
$versionResource = "$version.0"
$outputRoot = (Resolve-Path -LiteralPath $OutputDirectory).Path

function Fail([string]$Message) {
    throw "Package output verification failed: $Message"
}

function Require-File([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Fail "missing file '$Path'"
    }
}

function Assert-ExeMetadata([string]$Path, [string]$Label) {
    $info = (Get-Item -LiteralPath $Path).VersionInfo
    if ($info.FileVersion -ne $versionResource) {
        Fail "$Label FileVersion '$($info.FileVersion)' does not equal '$versionResource'"
    }
    if ($info.ProductVersion -ne $versionResource) {
        Fail "$Label ProductVersion '$($info.ProductVersion)' does not equal '$versionResource'"
    }
    if ($info.ProductName -ne 'Awful Cases') {
        Fail "$Label ProductName '$($info.ProductName)' does not equal 'Awful Cases'"
    }
    if ($info.OriginalFilename -ne 'awful-cases.exe') {
        Fail "$Label OriginalFilename '$($info.OriginalFilename)' does not equal 'awful-cases.exe'"
    }
    if ($info.CompanyName -ne 'looksawful') {
        Fail "$Label CompanyName '$($info.CompanyName)' does not equal 'looksawful'"
    }
}

$exeName = "awful-cases-v$version-windows-x64.exe"
$zipName = "awful-cases-v$version-windows-x64.zip"
$exePath = Join-Path $outputRoot $exeName
$zipPath = Join-Path $outputRoot $zipName
$checksumPath = Join-Path $outputRoot 'SHA256SUMS.txt'

Require-File $exePath
Require-File $zipPath
Require-File $checksumPath
Assert-ExeMetadata $exePath 'standalone executable'

$checksumLines = @(Get-Content -LiteralPath $checksumPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
if ($checksumLines.Count -ne 2) {
    Fail "SHA256SUMS.txt must contain exactly two artifact lines, got $($checksumLines.Count)"
}

foreach ($artifact in @($exePath, $zipPath)) {
    $name = Split-Path -Leaf $artifact
    $actual = (Get-FileHash -LiteralPath $artifact -Algorithm SHA256).Hash.ToLowerInvariant()
    $expectedLine = "$actual  $name"
    if ($expectedLine -notin $checksumLines) {
        Fail "SHA256SUMS.txt does not contain the verified digest for '$name'"
    }
}

$verifyRoot = Join-Path ([IO.Path]::GetTempPath()) ("awful-cases-package-output-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $verifyRoot -Force | Out-Null
try {
    Expand-Archive -LiteralPath $zipPath -DestinationPath $verifyRoot -Force
    $portableDir = Join-Path $verifyRoot "awful-cases-v$version-windows-x64"
    foreach ($name in @('awful-cases.exe', 'awful-cases.ini', 'LICENSE', 'VERSION', 'README.txt', 'THIRD_PARTY_NOTICES.txt', 'GPL-2.0.txt', 'source/AutoHotkey-source.zip', 'source/Ahk2Exe-source.zip', 'source/Ahk2Exe-LICENSE.txt', 'source/awful-cases/app/awful-cases.ahk', 'source/awful-cases/app/lib/text-transforms.ahk', 'source/awful-cases/tools/package.ps1')) {
        Require-File (Join-Path $portableDir $name)
    }

    if ((Get-FileHash -LiteralPath (Join-Path $portableDir 'awful-cases.exe')).Hash -ne (Get-FileHash -LiteralPath $exePath).Hash) {
        Fail 'portable and standalone executables differ'
    }
    $notices = Get-Content -LiteralPath (Join-Path $portableDir 'THIRD_PARTY_NOTICES.txt') -Raw
    foreach ($token in @('69434cf38b39e399ba73ebca6039304d43e798bb', 'e47ddab81e4fbe2868b2a30a9f319deb4b590e12', 'GPL-2.0.txt')) {
        if (!$notices.Contains($token)) { Fail "missing license/source notice: $token" }
    }
    if ((Get-Content -LiteralPath (Join-Path $portableDir 'GPL-2.0.txt') -Raw) -notmatch 'GNU GENERAL PUBLIC LICENSE') {
        Fail 'missing runtime GPL license text'
    }
    foreach ($relative in @('app/awful-cases.ahk', 'app/lib/text-transforms.ahk', 'tools/package.ps1')) {
        if ((Get-FileHash -LiteralPath (Join-Path $portableDir "source/awful-cases/$relative")).Hash -ne (Get-FileHash -LiteralPath (Join-Path $repoRoot $relative)).Hash) {
            Fail "corresponding application source mismatch: $relative"
        }
    }
    foreach ($entry in @(
        @{ Zip = 'AutoHotkey-source.zip'; File = 'AutoHotkey-2.0.27/license.txt'; Code = 'AutoHotkey-2.0.27/source/AutoHotkey.cpp' },
        @{ Zip = 'Ahk2Exe-source.zip'; File = 'Ahk2Exe-1.1.37.02a2/COPYING'; Code = 'Ahk2Exe-1.1.37.02a2/Ahk2Exe.ahk' }
    )) {
        $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $portableDir "source/$($entry.Zip)"))
        try {
            if (!$zip.GetEntry($entry.File) -or !$zip.GetEntry($entry.Code)) { Fail "source archive is incomplete: $($entry.Zip)" }
        } finally { $zip.Dispose() }
    }

    $packagedVersion = (Get-Content -LiteralPath (Join-Path $portableDir 'VERSION') -Raw).Trim()
    if ($packagedVersion -ne $version) {
        Fail "portable ZIP VERSION '$packagedVersion' does not match repository VERSION '$version'"
    }

    Assert-ExeMetadata (Join-Path $portableDir 'awful-cases.exe') 'portable ZIP executable'
} finally {
    Remove-Item -LiteralPath $verifyRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host 'Package output verification passed.'
Write-Host "Version: $version"
Write-Host "EXE: $exeName"
Write-Host "ZIP: $zipName"
Write-Host "PE metadata: FileVersion/ProductVersion=$versionResource, ProductName/OriginalFilename/CompanyName verified"
