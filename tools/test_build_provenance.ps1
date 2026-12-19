# SPDX-License-Identifier: Apache-2.0
[CmdletBinding()]
param(
    [string]$JavaHome = $env:JAVA_HOME,
    [string]$OutputDirectory
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $JavaHome) { throw 'Set JAVA_HOME to JDK 17 or pass -JavaHome.' }
$root = Split-Path -Parent $PSScriptRoot
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $root 'build/native-provenance-tests' }
$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$sources = Join-Path $root 'android/buildSrc/src'
$java = Join-Path $JavaHome 'bin/java.exe'
$javac = Join-Path $JavaHome 'bin/javac.exe'
& $javac --release 17 -encoding UTF-8 -d $OutputDirectory `
    (Join-Path $sources 'main/java/com/fuzevpn/build/NativeBundlePolicy.java') `
    (Join-Path $sources 'main/java/com/fuzevpn/build/AndroidManifestPolicy.java') `
    (Join-Path $sources 'test/java/com/fuzevpn/build/NativeBundlePolicyTest.java') `
    (Join-Path $sources 'test/java/com/fuzevpn/build/AndroidManifestPolicyTest.java')
if ($LASTEXITCODE -ne 0) { throw 'Native/manifest policy test compilation failed.' }
& $java -classpath $OutputDirectory com.fuzevpn.build.NativeBundlePolicyTest `
    (Join-Path $root 'android/app/src/main/cpp/third_party') (Join-Path $root 'android/native-provenance/bundle.sha256')
if ($LASTEXITCODE -ne 0) { throw 'Native integrity tests failed.' }
& $java -classpath $OutputDirectory com.fuzevpn.build.AndroidManifestPolicyTest
if ($LASTEXITCODE -ne 0) { throw 'Merged permission tests failed.' }

. (Join-Path $PSScriptRoot 'wireguard_manifest.ps1')
. (Join-Path $PSScriptRoot 'wireguard_aar.ps1')
. (Join-Path $root 'android/app/src/main/cpp/tools/native_bundle_import.ps1')
$namespace = 'http://schemas.android.com/apk/res/android'
$source = '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application /></manifest>'
$published = '<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.wireguard.android.tunnel"><uses-sdk android:minSdkVersion="24" android:targetSdkVersion="36"/></manifest>'
$packaged = Read-WireGuardManifestXml (New-WireGuardPackagedManifest $source $published)
$sdk = $packaged.DocumentElement.SelectSingleNode('uses-sdk')
if ($sdk.GetAttribute('minSdkVersion', $namespace) -ne '24' -or $sdk.GetAttribute('targetSdkVersion', $namespace) -ne '36') {
    throw 'Repackaging discarded published SDK metadata.'
}
Write-Host 'PASS: repackaging preserves published minSdk and targetSdk.'
$publishedWithoutTarget = $published.Replace(' android:targetSdkVersion="36"', '')
$packagedWithoutTarget = New-WireGuardPackagedManifest $source $publishedWithoutTarget
if ($packagedWithoutTarget -notmatch 'minSdkVersion="24"') { throw 'Default target=minSdk was not preserved.' }
Write-Host 'PASS: published minSdk-only metadata remains valid.'
foreach ($invalid in @($source, $published.Replace('minSdkVersion="24"', 'minSdkVersion="1"'), $published.Replace('targetSdkVersion="36"', 'targetSdkVersion="3"'))) {
    $rejected = $false
    try { $null = New-WireGuardPackagedManifest $source $invalid } catch { $rejected = $true }
    if (-not $rejected) { throw 'Invalid published SDK metadata was accepted.' }
}
Write-Host 'PASS: missing/legacy/inconsistent SDK metadata is rejected.'

# Exercise the same directory publication as the AAR repackager, without
# compiling or publishing anything in the repository's WireGuard tree.
& {
    $tree = Join-Path $OutputDirectory ('wireguard-pair-' + [guid]::NewGuid().ToString('N'))
    $source = Join-Path $tree 'android/third_party/wireguard-android'
    $work = Join-Path $tree 'build/wireguard-aar-publish'
    $null = [IO.Directory]::CreateDirectory($source)
    $name = 'tunnel-1.0.20260102-fuzevpn-fgs.aar'
    $inputFile = Join-Path $tree 'fixture.aar'
    $dist = Join-Path $source 'dist'
    $aarFile = Join-Path $dist $name
    $metadataFile = Join-Path $dist ([IO.Path]::ChangeExtension($name, 'metadata.json'))
    function New-TestRecord([string]$Content) {
        [IO.File]::WriteAllText($inputFile, $Content)
        return @{
            artifact = $name
            sha256 = (Get-FileHash -LiteralPath $inputFile -Algorithm SHA256).Hash.ToLowerInvariant()
            nativeBuild = @{ ndk = @{ revision = '28.2.13676358' } }
        }
    }
    function Assert-TestPair([string]$Content, [string]$Record) {
        if ([IO.File]::ReadAllText($aarFile) -cne $Content -or [IO.File]::ReadAllText($metadataFile) -cne $Record) {
            throw 'Mismatched AAR and metadata after publication.'
        }
    }
    $old = New-TestRecord 'old' | ConvertTo-Json -Depth 4
    $failed = $false
    try { Publish-WireGuardAar $source $name $inputFile $old } catch { $failed = $true }
    if (-not $failed) { throw 'Accepted a source subtree in place of the project root.' }
    Publish-WireGuardAar $tree $name $inputFile $old
    Assert-TestPair 'old' $old
    if (-not [IO.File]::Exists((Join-Path $work 'aar-publish.lock')) -or
        [IO.Directory]::Exists((Join-Path $source 'build'))) {
        throw 'WireGuard staging leaked outside the project build directory.'
    }
    # No staged candidate remains. The second rename must fail and restore dist.
    $failed = $false
    try { Set-WireGuardDistribution (Get-WireGuardPublicationPaths $tree) } catch { $failed = $true }
    if (-not $failed) { throw 'Published a missing AAR candidate.' }
    Assert-TestPair 'old' $old
    $entry = New-TestRecord 'new'
    $new = $entry | ConvertTo-Json -Depth 4
    $entry.nativeBuild.ndk.path = 'C:/Users/example/sdk/ndk/28.2.13676358'
    foreach ($invalid in @($old, ($entry | ConvertTo-Json -Depth 4))) {
        $failed = $false
        try { Publish-WireGuardAar $tree $name $inputFile $invalid } catch { $failed = $true }
        if (-not $failed) { throw 'Accepted an AAR with stale or workstation-specific provenance.' }
        Assert-TestPair 'old' $old
    }
    # Simulate interruption between renames and an unsuccessful next attempt.
    [IO.Directory]::Move($dist, (Join-Path $work 'aar-previous'))
    try { Publish-WireGuardAar $tree $name $inputFile $old } catch { }
    Assert-TestPair 'old' $old
    Publish-WireGuardAar $tree $name $inputFile $new
    Assert-TestPair 'new' $new
    if ([IO.File]::ReadAllText((Join-Path $work "aar-previous/$name")) -cne 'old') {
        throw 'Previous WireGuard archive missing from the project build directory.'
    }
    $other = Join-Path $dist 'other.txt'
    [IO.File]::WriteAllText($other, 'keep')
    $failed = $false
    try { Publish-WireGuardAar $tree $name $inputFile $new } catch { $failed = $true }
    if (-not $failed -or [IO.File]::ReadAllText($other) -cne 'keep') { throw 'Replaced unrelated files.' }
    Assert-TestPair 'new' $new
    Write-Host 'PASS: AAR publication validates the pair, restores on failure and preserves unrelated files.'
}

$fixture = Join-Path $OutputDirectory ('import-destination-' + [guid]::NewGuid().ToString('N'))
$importer = Join-Path $fixture 'android/app/src/main/cpp/tools'
$destination = Resolve-NativeBundleDestination $importer
$expected = [IO.Path]::GetFullPath((Join-Path $fixture 'android/app/src/main/cpp/third_party'))
if ($destination -ne $expected) { throw 'Importer destination differs from the CMake third_party directory.' }
$stage = Join-Path (Split-Path -Parent $destination) ('.fuzevpn-native-import-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $stage 'openvpn3-core') -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $stage 'openvpn3-core/import-fixture.txt'), 'isolated fixture')
Publish-NativeBundleStage $stage $destination
if (-not (Test-Path -LiteralPath (Join-Path $expected 'openvpn3-core/import-fixture.txt'))) { throw 'Staged bundle was published to the wrong directory.' }
Write-Host 'PASS: isolated import publishes under cpp/third_party, matching CMake.'
$replacementStage = Join-Path (Split-Path -Parent $destination) ('.fuzevpn-native-import-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $replacementStage | Out-Null
$rejected = $false
try { Publish-NativeBundleStage $replacementStage $destination } catch { $rejected = $true }
if (-not $rejected) { throw 'Importer replaced an existing bundle.' }
if ([IO.File]::ReadAllText((Join-Path $expected 'openvpn3-core/import-fixture.txt')) -ne 'isolated fixture') { throw 'Existing bundle changed during refused replacement.' }
Write-Host 'PASS: existing native bundle is preserved when replacement is refused.'

# OpenVPN 3 Core series (patches/openvpn3): the recorded patches are applied in
# order to the pinned commit outside the checkout, and the exported tree must be
# the reviewed one. A synthetic repository stands in for the upstream clone.
function Invoke-FixtureGit([string]$Repository, [string[]]$Arguments) {
    $output = & git -C $Repository -c user.name=fixture -c user.email=fixture@example.invalid -c core.autocrlf=false @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Fixture git $($Arguments -join ' ') failed: $output" }
    return ($output | Out-String).Trim()
}
$seriesFixture = Join-Path $OutputDirectory ('openvpn3-series-' + [guid]::NewGuid().ToString('N'))
$seriesCore = Join-Path $seriesFixture 'core'
$seriesDirectory = Join-Path $seriesFixture 'patches/openvpn3'
New-Item -ItemType Directory -Path $seriesCore, $seriesDirectory -Force | Out-Null
$null = Invoke-FixtureGit $seriesCore @('init', '--quiet')
# As upstream's .gitattributes: headers stay LF in every export.
[IO.File]::WriteAllText((Join-Path $seriesCore '.gitattributes'), "*.hpp eol=lf`n")
[IO.File]::WriteAllText((Join-Path $seriesCore 'kuparse.hpp'), "remote_cert_tls();`nremote_cert_ku_clears();`n")
$null = Invoke-FixtureGit $seriesCore @('add', '-A')
$null = Invoke-FixtureGit $seriesCore @('commit', '--quiet', '-m', 'pinned')
$seriesBase = Invoke-FixtureGit $seriesCore @('rev-parse', 'HEAD')
[IO.File]::WriteAllText((Join-Path $seriesCore 'kuparse.hpp'), "remote_cert_tls();`nremote_cert_ku_keeps();`n")
$null = Invoke-FixtureGit $seriesCore @('commit', '--quiet', '-am', 'fix')
[IO.File]::WriteAllText((Join-Path $seriesCore 'fixture.crt'), "certificate`n")
$null = Invoke-FixtureGit $seriesCore @('add', '-A')
$null = Invoke-FixtureGit $seriesCore @('commit', '--quiet', '-m', 'fixture')
$seriesTree = Invoke-FixtureGit $seriesCore @('rev-parse', 'HEAD^{tree}')
$null = Invoke-FixtureGit $seriesCore @('format-patch', '--quiet', '--zero-commit', '--no-signature', '--full-index', '-o', $seriesDirectory, "$seriesBase..HEAD")
$null = Invoke-FixtureGit $seriesCore @('checkout', '--quiet', '--detach', $seriesBase)
$seriesNames = @(Get-ChildItem -LiteralPath $seriesDirectory -Filter '*.patch' | Sort-Object Name | ForEach-Object Name)
[IO.File]::WriteAllText((Join-Path $seriesDirectory 'series'), (($seriesNames -join "`n") + "`n"))
$seriesMetadata = [pscustomobject]@{ localPatches = @($seriesNames | ForEach-Object {
    [pscustomobject]@{ path = "patches/openvpn3/$_"; sha256 = (Get-FileHash -LiteralPath (Join-Path $seriesDirectory $_) -Algorithm SHA256).Hash.ToLowerInvariant() }
}) }
$seriesObjects = (Get-ChildItem -LiteralPath (Join-Path $seriesCore '.git/objects') -Recurse -File).Count
$seriesPatches = Get-OpenVpn3CoreSeries $seriesDirectory $seriesMetadata
if ($seriesPatches.Count -ne 2) { throw 'The recorded series was not read in full.' }
$seriesArchive = Join-Path $seriesFixture 'core.zip'
# The export borrows git variables and must give them back as they were: an
# absent variable left empty (PowerShell 7) makes git refuse every repository.
$borrowedGitVariables = @('GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY', 'GIT_ALTERNATE_OBJECT_DIRECTORIES', 'GIT_CONFIG_COUNT', 'GIT_CONFIG_KEY_0', 'GIT_CONFIG_VALUE_0')
function Get-BorrowedGitVariables {
    ($borrowedGitVariables | ForEach-Object {
        if (Test-Path -LiteralPath "Env:$_") { "$_=[$((Get-Item -LiteralPath "Env:$_").Value)]" } else { "$_ absent" }
    }) -join '; '
}
$gitVariablesBefore = Get-BorrowedGitVariables
Export-OpenVpn3CoreTree -Core $seriesCore -BaseCommit $seriesBase -Patches $seriesPatches -ExpectedTree $seriesTree -Archive $seriesArchive
if ((Get-BorrowedGitVariables) -cne $gitVariablesBefore) { throw "The Core export did not restore the git variables: $(Get-BorrowedGitVariables)" }
$seriesExport = Join-Path $seriesFixture 'export'
Expand-Archive -LiteralPath $seriesArchive -DestinationPath $seriesExport
if (-not ([IO.File]::ReadAllText((Join-Path $seriesExport 'kuparse.hpp'))).Contains('remote_cert_ku_keeps') -or
    -not (Test-Path -LiteralPath (Join-Path $seriesExport 'fixture.crt') -PathType Leaf)) {
    throw 'The exported Core lacks the recorded series.'
}
if ((Invoke-FixtureGit $seriesCore @('status', '--porcelain')) -or (Invoke-FixtureGit $seriesCore @('rev-parse', 'HEAD')) -ne $seriesBase -or
    (Get-ChildItem -LiteralPath (Join-Path $seriesCore '.git/objects') -Recurse -File).Count -ne $seriesObjects) {
    throw 'Applying the series changed the upstream checkout or its object database.'
}
Write-Host 'PASS: the recorded series is applied in order outside the checkout and exports the reviewed tree.'
# The locked Core bytes come from an export with core.autocrlf=true: the export
# must write them whatever the workstation sets (LF for upstream's eol=lf
# headers, CRLF for the other text files).
$seriesConfigVariables = @('GIT_CONFIG_COUNT', 'GIT_CONFIG_KEY_0', 'GIT_CONFIG_VALUE_0')
foreach ($workstationAutoCrlf in @('false', 'input', 'true')) {
    $savedConfig = @{}
    foreach ($name in $seriesConfigVariables) { $savedConfig[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
    $eolArchive = Join-Path $seriesFixture "core-autocrlf-$workstationAutoCrlf.zip"
    try {
        [Environment]::SetEnvironmentVariable('GIT_CONFIG_COUNT', '1', 'Process')
        [Environment]::SetEnvironmentVariable('GIT_CONFIG_KEY_0', 'core.autocrlf', 'Process')
        [Environment]::SetEnvironmentVariable('GIT_CONFIG_VALUE_0', $workstationAutoCrlf, 'Process')
        Export-OpenVpn3CoreTree -Core $seriesCore -BaseCommit $seriesBase -Patches $seriesPatches -ExpectedTree $seriesTree -Archive $eolArchive
    } finally {
        foreach ($name in $seriesConfigVariables) {
            if ($null -eq $savedConfig[$name]) { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue }
            else { [Environment]::SetEnvironmentVariable($name, $savedConfig[$name], 'Process') }
        }
    }
    if ((Get-BorrowedGitVariables) -cne $gitVariablesBefore) { throw "The autocrlf case did not restore the git variables: $(Get-BorrowedGitVariables)" }
    $eolExport = Join-Path $seriesFixture "export-autocrlf-$workstationAutoCrlf"
    Expand-Archive -LiteralPath $eolArchive -DestinationPath $eolExport
    if ([IO.File]::ReadAllText((Join-Path $eolExport 'kuparse.hpp')) -cne "remote_cert_tls();`nremote_cert_ku_keeps();`n" -or
        [IO.File]::ReadAllText((Join-Path $eolExport 'fixture.crt')) -cne "certificate`r`n") {
        throw "With core.autocrlf=$workstationAutoCrlf on the workstation, the Core export changes the locked line endings."
    }
}
Write-Host 'PASS: the Core export writes the locked line endings whatever the workstation core.autocrlf.'
$seriesRejections = [ordered]@{
    'a tree other than the reviewed one' = { Export-OpenVpn3CoreTree -Core $seriesCore -BaseCommit $seriesBase -Patches $seriesPatches -ExpectedTree ('0' * 40) -Archive (Join-Path $seriesFixture 'wrong-tree.zip') }
    'a skipped patch' = { Export-OpenVpn3CoreTree -Core $seriesCore -BaseCommit $seriesBase -Patches @($seriesPatches[1]) -ExpectedTree $seriesTree -Archive (Join-Path $seriesFixture 'skipped.zip') }
    'a series longer than the metadata' = { Get-OpenVpn3CoreSeries $seriesDirectory ([pscustomobject]@{ localPatches = @($seriesMetadata.localPatches[0]) }) }
    'patches in another order' = { Get-OpenVpn3CoreSeries $seriesDirectory ([pscustomobject]@{ localPatches = @($seriesMetadata.localPatches[1], $seriesMetadata.localPatches[0]) }) }
    'a patch whose bytes changed' = {
        $changed = Join-Path $seriesDirectory $seriesNames[0]
        [IO.File]::AppendAllText($changed, "`n")
        try { Get-OpenVpn3CoreSeries $seriesDirectory $seriesMetadata } finally {
            $bytes = [IO.File]::ReadAllBytes($changed); [IO.File]::WriteAllBytes($changed, $bytes[0..($bytes.Length - 2)])
        }
    }
}
foreach ($case in $seriesRejections.GetEnumerator()) {
    $rejected = $false
    try { $null = & $case.Value } catch { $rejected = $true }
    if (-not $rejected) { throw "The Core series accepted $($case.Key)." }
    Write-Host "PASS: the Core series refuses $($case.Key)."
}
if ((Get-BorrowedGitVariables) -cne $gitVariablesBefore) { throw "A refused Core export did not restore the git variables: $(Get-BorrowedGitVariables)" }
Write-Host 'PASS: every Core export, accepted or refused, restores the git variables it borrows.'
if ((Get-OpenVpn3CoreSeries $seriesDirectory $seriesMetadata).Count -ne 2) { throw 'The restored series is refused.' }
Write-Host "Build provenance checks passed. Fixtures: $OutputDirectory"
