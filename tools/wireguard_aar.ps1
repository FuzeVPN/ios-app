# SPDX-License-Identifier: Apache-2.0
# Publish a complete AAR + provenance pair on the same volume. A reader can
# briefly find dist absent, but never a new AAR alongside the old metadata.
function Get-WireGuardPublicationPaths([string]$ProjectRoot) {
    # Only the repository-level build/ is an admitted release output. Derive
    # both paths from the same root and refuse junctions / volume mount points
    # on either route before moving a directory or removing old staged files.
    $project = [IO.Path]::GetFullPath($ProjectRoot)
    $android = Join-Path $project 'android'
    $thirdParty = Join-Path $android 'third_party'
    $source = Join-Path $thirdParty 'wireguard-android'
    $build = Join-Path $project 'build'
    $work = Join-Path $build 'wireguard-aar-publish'
    foreach ($directory in @($project, $android, $thirdParty, $source, $build, $work)) {
        if ($directory -eq $build -or $directory -eq $work) {
            $null = [IO.Directory]::CreateDirectory($directory)
        }
        $item = Get-Item -LiteralPath $directory -Force -ErrorAction Stop
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unexpected WireGuard publication directory: $directory"
        }
    }
    if ([IO.Path]::GetPathRoot($work) -ne [IO.Path]::GetPathRoot($source)) {
        throw 'WireGuard AAR staging and distribution must be on the same volume.'
    }
    return [pscustomobject]@{
        Dist = Join-Path $source 'dist'
        Previous = Join-Path $work 'aar-previous'
        Candidate = Join-Path $work 'aar-candidate'
        Lock = Join-Path $work 'aar-publish.lock'
    }
}

function Set-WireGuardDistribution($Paths) {
    $dist = $Paths.Dist
    $previous = $Paths.Previous
    $candidate = $Paths.Candidate
    $hadDist = [IO.Directory]::Exists($dist)
    if ($hadDist) { [IO.Directory]::Move($dist, $previous) }
    try {
        [IO.Directory]::Move($candidate, $dist)
    } catch {
        if ($hadDist) { [IO.Directory]::Move($previous, $dist) }
        throw
    }
}

function Publish-WireGuardAar([string]$ProjectRoot, [string]$AarName, [string]$VerifiedAar, [string]$Metadata) {
    if ($AarName -cnotmatch '^tunnel-[0-9.]+-fuzevpn-fgs\.aar$') { throw 'Unexpected WireGuard AAR name.' }
    $metadataName = [IO.Path]::ChangeExtension($AarName, 'metadata.json')
    $paths = Get-WireGuardPublicationPaths $ProjectRoot
    $dist = $paths.Dist
    $previous = $paths.Previous
    $candidate = $paths.Candidate
    $lock = [IO.File]::Open($paths.Lock, 'OpenOrCreate', 'ReadWrite', 'None')
    try {
        # Refuse unrelated files and linked directories before moving anything.
        foreach ($directory in @($dist, $previous, $candidate)) {
            if (-not (Test-Path -LiteralPath $directory)) { continue }
            $item = Get-Item -LiteralPath $directory -Force
            if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Unexpected WireGuard distribution directory: $directory"
            }
            foreach ($file in Get-ChildItem -LiteralPath $directory -Force) {
                if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    $file.Name -cnotin @($AarName, $metadataName)) {
                    throw "Unexpected file in WireGuard distribution: $($file.FullName)"
                }
            }
        }
        # Also recover an interruption between the two directory renames. Only
        # these two private work directories ever have their files removed.
        if ([IO.Directory]::Exists($previous) -and -not [IO.Directory]::Exists($dist)) {
            [IO.Directory]::Move($previous, $dist)
        }
        foreach ($directory in @($previous, $candidate)) {
            if ([IO.Directory]::Exists($directory)) {
                [IO.File]::Delete((Join-Path $directory $AarName))
                [IO.File]::Delete((Join-Path $directory $metadataName))
                [IO.Directory]::Delete($directory)
            }
        }
        $null = [IO.Directory]::CreateDirectory($candidate)
        $aarPath = Join-Path $candidate $AarName
        $metadataPath = Join-Path $candidate $metadataName
        [IO.File]::Copy($VerifiedAar, $aarPath)
        [IO.File]::WriteAllText($metadataPath, $Metadata, [Text.UTF8Encoding]::new($false))
        $record = [IO.File]::ReadAllText($metadataPath) | ConvertFrom-Json
        if ($record.artifact -cne $AarName -or
            $record.sha256 -cne (Get-FileHash -LiteralPath $aarPath -Algorithm SHA256).Hash.ToLowerInvariant()) {
            throw 'WireGuard AAR and staged metadata disagree.'
        }
        if ($record.nativeBuild.ndk.PSObject.Properties['path']) {
            throw 'Native metadata contains a local NDK path. Rebuild the native libraries.'
        }
        Set-WireGuardDistribution $paths
    } finally {
        $lock.Dispose()
    }
}
