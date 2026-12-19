# SPDX-License-Identifier: Apache-2.0
<#
Builds libwg-go.so for Android directly from Windows with the reviewed
WireGuard source tree. This does not package an AAR.

It intentionally uses the upstream Go 1.27.4 Windows toolchain, patched with
the reviewed Go 1.27.4 adaptation of WireGuard's CLOCK_BOOTTIME patch, rather than the workstation
Go installation. Every output and its verification record is placed below
build/wireguard-native.

libwg-go links Xray-core (stealth engine) with two reviewed source changes
(xray-udp-queue.json). Go refuses an overlay beneath GOMODCACHE, and a replace
directive would take the module out of go.sum: the module is compiled from a
temporary vendored copy of the verified module cache, with -mod=vendor and an
overlay of both files, checked against the reviewed hashes.
#>
[CmdletBinding()]
param(
    [string]$AndroidSdk = $(if ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { $env:ANDROID_HOME }),
    [string]$GoToolchain = (Join-Path (Split-Path -Parent $PSScriptRoot) 'build\toolchains\go1.27.4-wireguard'),
    [string[]]$Abi = @('arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'),
    [switch]$PrepareOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $AndroidSdk) { throw 'Set ANDROID_SDK_ROOT or pass -AndroidSdk.' }

$goVersion = '1.27.4'
$goArchive = "go${goVersion}.windows-amd64.zip"
$goArchiveSha256 = '178ab98950ac69ab25069307dc6ade79f3816e414cce95b4da166a115cde1e7e'
$goSourceArchiveSha256 = '73cfb8571aec0c01177687db87163d46aa20e9779672772891aa17654d9a6099'
$runtimePatchManifestSha256 = 'd91f7f4fe3410eff447e4845a8af2431db8114eae13a0c90cd36e062cdadfc54'
$goDownload = "https://dl.google.com/go/$goArchive"
$ndkVersion = '28.2.13676358'
$apiLevel = 21
$amneziaWg = [ordered]@{
    module = 'github.com/amnezia-vpn/amneziawg-go/v3'
    version = 'v3.1.20260814'
    commit = '1b86b2ae0e493e7ea93f8c1a0f0cb6735b1551f1'
    license = 'MIT'
    androidCommit = '5c16489e2cd9ed3a0a7a27c7445bba5238132f86'
    androidLicense = 'Apache-2.0'
    protocolVersion = '3.1'
}
$expectedAmneziaModule = "$($amneziaWg.module) $($amneziaWg.version)"
$expectedWireGuardModule = 'golang.zx2c4.com/wireguard v0.0.0-20261024220952-b3bc704ef0ee'
$xrayModule = 'github.com/xtls/xray-core'
$xrayVersion = 'v1.260327.1-0.20261109052709-676eaf66f8f0'
$xrayCommit = '676eaf66f8f05d4d558ee7a74b4736623d3feeb9'
$xrayEngineVersion = '26.11.9'
$xrayPatchManifestSha256 = 'fefc1af1ad07fe383669cb812b81a669c4c1b34a1f8cd57004fa7de4261b7287'

$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root 'android\third_party\wireguard-android\tunnel\tools\libwg-go'
$output = Join-Path $root 'build\wireguard-native'
$ndk = Join-Path $AndroidSdk "ndk\$ndkVersion"
$llvmBin = Join-Path $ndk 'toolchains\llvm\prebuilt\windows-x86_64\bin'
$readelf = Join-Path $llvmBin 'llvm-readelf.exe'
$nm = Join-Path $llvmBin 'llvm-nm.exe'
$patch = Join-Path $source 'goruntime-go1.27.4-boottime.diff'
$patchManifest = Join-Path $source 'goruntime-go1.27.4-boottime.json'
$xrayPatchManifest = Join-Path $source 'xray-udp-queue.json'
$xrayPatch = Join-Path $source 'xray-udp-queue.patch'
$goExe = Join-Path $GoToolchain 'bin\go.exe'

function Require-File([string]$Path, [string]$Name) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "$Name is missing: $Path" }
}

function Require-Directory([string]$Path, [string]$Name) {
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { throw "$Name is missing: $Path" }
}

function Assert-ChildPath([string]$Path, [string]$Parent, [string]$Name) {
    $resolvedPath = [IO.Path]::GetFullPath($Path)
    $resolvedParent = [IO.Path]::GetFullPath($Parent).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if (-not $resolvedPath.StartsWith($resolvedParent, [StringComparison]::OrdinalIgnoreCase)) {
        throw "$Name is outside its required parent: $resolvedPath"
    }
    return $resolvedPath
}

function Invoke-Logged([string]$Log, [scriptblock]$Command, [string]$Failure) {
    $priorErrorActionPreference = $ErrorActionPreference
    $exitCode = 0
    try {
        # Go legitimately writes module-download progress to stderr. Keep it in
        # the ABI log and decide from its process exit code after the pipeline.
        $ErrorActionPreference = 'Continue'
        & $Command 2>&1 | Tee-Object -FilePath $Log -Append
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $priorErrorActionPreference
    }
    if ($exitCode -ne 0) { throw "$Failure (exit $exitCode). See $Log" }
}

function Invoke-WithEnvironment([hashtable]$Environment, [scriptblock]$Command) {
    $previous = @{}
    foreach ($key in $Environment.Keys) { $previous[$key] = [Environment]::GetEnvironmentVariable($key); Set-Item "Env:$key" $Environment[$key] }
    try { & $Command } finally {
        foreach ($key in $Environment.Keys) { if ($null -eq $previous[$key]) { Remove-Item "Env:$key" -ErrorAction SilentlyContinue } else { Set-Item "Env:$key" $previous[$key] } }
    }
}

function Ensure-PinnedGo {
    # The official archive is kept and re-hashed on every run (downloaded again if
    # missing); the toolchain is then compared with it file by file.
    $downloadDirectory = Join-Path (Split-Path -Parent $GoToolchain) 'downloads'
    $archivePath = Join-Path $downloadDirectory $goArchive
    $toolchainParent = [IO.Path]::GetFullPath((Split-Path -Parent $GoToolchain))
    $toolchainPath = Assert-ChildPath $GoToolchain $toolchainParent 'Portable Go destination'
    New-Item -ItemType Directory -Force -Path $downloadDirectory | Out-Null
    $archiveValid = (Test-Path -LiteralPath $archivePath -PathType Leaf) -and
        ((Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant() -eq $goArchiveSha256)
    if (-not $archiveValid) {
        if (Test-Path -LiteralPath $archivePath -PathType Leaf) { Remove-Item -LiteralPath $archivePath -Force }
        Write-Host "Downloading upstream Go $goVersion for Windows..."
        Invoke-WebRequest -UseBasicParsing -Uri $goDownload -OutFile $archivePath
    }
    $archiveHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($archiveHash -ne $goArchiveSha256) { throw "Go archive hash mismatch: $archiveHash" }
    if (Test-Path -LiteralPath $goExe -PathType Leaf) { return $archivePath }

    $temporary = Assert-ChildPath (Join-Path $toolchainParent ('.go-extract-' + [guid]::NewGuid().ToString('N'))) $toolchainParent 'Portable Go extraction directory'
    New-Item -ItemType Directory -Force -Path $temporary | Out-Null
    try {
        Expand-Archive -LiteralPath $archivePath -DestinationPath $temporary -Force
        $extracted = Assert-ChildPath (Join-Path $temporary 'go') $temporary 'Portable Go extracted directory'
        Require-File (Join-Path $extracted 'bin\go.exe') 'Downloaded Go compiler'
        if (Test-Path -LiteralPath $toolchainPath) { throw "Portable Go destination unexpectedly exists: $toolchainPath" }
        Move-Item -LiteralPath $extracted -Destination $toolchainPath
    } finally {
        if (Test-Path -LiteralPath $temporary) {
            Assert-ChildPath $temporary $toolchainParent 'Portable Go extraction cleanup' | Out-Null
            Remove-Item -LiteralPath $temporary -Recurse -Force
        }
    }
    return $archivePath
}

function Assert-GoToolchainMatchesArchive([string]$ArchivePath) {
    # Never trust a kept toolchain on its self-reported version: every file must be the
    # verified archive's bytes. The reviewed runtime patch targets are checked by
    # Apply-RuntimePatch (original or patched hash); its marker is the only added file.
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $patchTargets = @{}
    foreach ($file in (Get-Content -LiteralPath $patchManifest -Raw | ConvertFrom-Json).files) { $patchTargets[[string]$file.path] = $true }
    $expected = @{}
    $hasher = [Security.Cryptography.SHA256]::Create()
    $zip = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
    try {
        foreach ($entry in $zip.Entries) {
            if ($entry.FullName.EndsWith('/')) { continue }
            if (-not $entry.FullName.StartsWith('go/') -or $entry.FullName.Contains('\') -or (@($entry.FullName.Split('/')) -contains '..')) {
                throw "Unexpected Go archive entry: $($entry.FullName)"
            }
            $relative = $entry.FullName.Substring(3)
            $expected[$relative] = $true
            $target = Assert-ChildPath (Join-Path $GoToolchain $relative) $GoToolchain 'Go toolchain file'
            if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { throw "Pinned Go toolchain lacks $relative" }
            if ($patchTargets.ContainsKey($relative)) { continue }
            $stream = $entry.Open()
            try { $archived = [BitConverter]::ToString($hasher.ComputeHash($stream)).Replace('-', '') } finally { $stream.Dispose() }
            if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $archived) {
                throw "Pinned Go toolchain differs from its verified archive: $relative"
            }
        }
    } finally {
        $zip.Dispose()
        $hasher.Dispose()
    }
    $marker = '.fuzevpn-wireguard-boottime-patch'
    $prefix = [IO.Path]::GetFullPath($GoToolchain).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    foreach ($item in Get-ChildItem -LiteralPath $GoToolchain -Recurse -Force) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Links are not accepted in the pinned Go toolchain: $($item.FullName)" }
        if ($item.PSIsContainer) { continue }
        $relative = $item.FullName.Substring($prefix.Length).Replace('\', '/')
        if ($relative -ne $marker -and -not $expected.ContainsKey($relative)) { throw "Unexpected file in the pinned Go toolchain: $relative" }
    }
    return $expected.Count
}

function Get-NdkRevision {
    # The NDK reports its own revision; a directory name alone does not identify it.
    $properties = Join-Path $ndk 'source.properties'
    Require-File $properties 'NDK source.properties'
    $revision = [regex]::Match((Get-Content -LiteralPath $properties -Raw), '(?m)^\s*Pkg\.Revision\s*=\s*(\S+)\s*$').Groups[1].Value
    if ($revision -ne $ndkVersion) { throw "The NDK at $ndk reports revision '$revision'; $ndkVersion is required." }
    return [ordered]@{ revision = $revision; sourcePropertiesSha256 = (Get-FileHash -LiteralPath $properties -Algorithm SHA256).Hash.ToLowerInvariant() }
}

function Apply-RuntimePatch {
    # Never trust a marker alone: recheck every original/patched runtime file,
    # including warm builds, before modifying or compiling any source.
    $actualManifestHash = (Get-FileHash -LiteralPath $patchManifest -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualManifestHash -ne $runtimePatchManifestSha256) { throw 'The reviewed Go runtime patch manifest changed.' }
    $review = Get-Content -LiteralPath $patchManifest -Raw | ConvertFrom-Json
    $patchHash = (Get-FileHash -LiteralPath $patch -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($review.schema -ne 1 -or $review.go_version -ne $goVersion -or
        $review.source_archive_sha256 -ne $goSourceArchiveSha256 -or
        $review.patch_sha256 -ne $patchHash -or @($review.files).Count -ne 9) {
        throw 'The Go runtime adaptation does not match the pinned release and patch.'
    }
    $updates = [Collections.Generic.List[object]]::new()
    foreach ($file in $review.files) {
        # linux/amd64 implements time.now in time_linux_amd64.s; the other
        # Android ABIs derive its monotonic part from the patched nanotime1.
        if ($file.path -notmatch '^src/runtime/(sys_linux_(386|amd64|arm|arm64|mips64x|mipsx|ppc64x|s390x)|time_linux_amd64)\.s$') {
            throw 'Unexpected runtime patch target.'
        }
        $target = Assert-ChildPath (Join-Path $GoToolchain $file.path) $GoToolchain 'Go runtime patch target'
        Require-File $target 'Go runtime source'
        $currentHash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($currentHash -eq $file.patched_sha256) { continue }
        if ($currentHash -ne $file.original_sha256) { throw "Go runtime source differs from its reviewed original/patched hash: $($file.path)" }
        $content = [IO.File]::ReadAllText($target, [Text.Encoding]::UTF8)
        foreach ($change in $file.substitutions) {
            $count = [regex]::Matches($content, [regex]::Escape($change.before)).Count
            if ($count -ne $change.count) { throw "The reviewed Go runtime patch has an incompatible target: $($file.path)" }
            $content = $content.Replace($change.before, $change.after)
        }
        $bytes = [Text.UTF8Encoding]::new($false).GetBytes($content)
        $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        if ($hash -ne $file.patched_sha256) { throw "Go runtime adaptation differs from reviewed output: $($file.path)" }
        $updates.Add([pscustomobject]@{ path = $target; bytes = $bytes; sha256 = $hash })
    }
    # All files have passed preflight; malformed sources cannot produce a
    # partially reviewed compiler merely by retaining an earlier marker.
    foreach ($update in $updates) {
        [IO.File]::WriteAllBytes($update.path, $update.bytes)
        if ((Get-FileHash -LiteralPath $update.path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $update.sha256) {
            throw 'Go runtime patch write verification failed.'
        }
    }
    $marker = Join-Path $GoToolchain '.fuzevpn-wireguard-boottime-patch'
    [IO.File]::WriteAllText($marker, "$goVersion|$patchHash|$runtimePatchManifestSha256`n", [Text.UTF8Encoding]::new($false))
}

function Get-ModuleCachePath([string]$Module, [string]$Version) {
    # Module paths are case-encoded in the cache (golang.org/ref/mod#module-cache).
    $encoded = [regex]::Replace("$Module@$Version", '[A-Z]', { param($m) '!' + $m.Value.ToLowerInvariant() })
    return Join-Path $goModCache $encoded.Replace('/', [IO.Path]::DirectorySeparatorChar)
}

function New-VendoredBuildTree {
    # A copy of the build inputs only: test files import more modules than go.sum
    # pins, and go mod vendor would require them.
    $work = Assert-ChildPath (Join-Path $output 'source') $output 'Vendored build tree'
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $work | Out-Null
    $prefix = [IO.Path]::GetFullPath($source).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    foreach ($item in Get-ChildItem -LiteralPath $source -Recurse -File -Force) {
        $relative = $item.FullName.Substring($prefix.Length)
        if (@('build', 'out') -contains $relative.Split([IO.Path]::DirectorySeparatorChar)[0]) { continue }
        if ($relative -match '_test\.go$' -or ($relative -notmatch '\.(go|c|h)$' -and @('go.mod', 'go.sum') -notcontains $relative)) { continue }
        # Only the inputs hashed into sourceHashes may be compiled: any other file (a leftover working
        # file, or a new source missing from $nativeInputs) would be linked without provenance.
        if ($nativeInputs -notcontains $relative.Replace('\', '/')) {
            throw "Build input is not a hashed native input; add it to `$nativeInputs or remove it: $relative"
        }
        $target = Assert-ChildPath (Join-Path $work $relative) $work 'Vendored build input'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
        Copy-Item -LiteralPath $item.FullName -Destination $target
    }
    $vendorLog = Join-Path $output 'logs\go-mod-vendor.log'
    Remove-Item -LiteralPath $vendorLog -Force -ErrorAction SilentlyContinue
    Push-Location $work
    try {
        Invoke-WithEnvironment @{ GOROOT = $GoToolchain; GOENV = 'off'; GOFLAGS = ''; GOTOOLCHAIN = 'local'; GOWORK = 'off' } {
            Invoke-Logged $vendorLog { & $goExe mod vendor } 'go mod vendor failed'
        }
    } finally { Pop-Location }

    # Every vendored file must be the verified module cache's bytes.
    $modulesText = Get-Content -LiteralPath (Join-Path $work 'vendor\modules.txt') -Raw
    if ($modulesText -notmatch ('(?m)^# ' + [regex]::Escape($expectedAmneziaModule) + '\r?$')) {
        throw "vendor/modules.txt does not pin $expectedAmneziaModule"
    }
    if ($modulesText -notmatch ('(?m)^# ' + [regex]::Escape("$xrayModule $xrayVersion") + '\r?$')) {
        throw "vendor/modules.txt does not pin $xrayModule $xrayVersion"
    }
    $vendor = Join-Path $work 'vendor'
    $vendorFiles = 0
    $modules = @([regex]::Matches($modulesText, '(?m)^# (\S+) (\S+)\r?$') | ForEach-Object { [pscustomobject]@{ Path = $_.Groups[1].Value; Version = $_.Groups[2].Value } })
    foreach ($file in Get-ChildItem -LiteralPath $vendor -Recurse -File -Force) {
        $relative = $file.FullName.Substring(([IO.Path]::GetFullPath($vendor).TrimEnd('\', '/') + '\').Length).Replace('\', '/')
        if ($relative -eq 'modules.txt') { continue }
        # The longest module path that contains the file owns it (nested modules).
        $owner = $modules | Where-Object { $relative.StartsWith($_.Path + '/') } | Sort-Object { $_.Path.Length } -Descending | Select-Object -First 1
        if (-not $owner) { throw "Vendored file belongs to no pinned module: $relative" }
        $cached = Join-Path (Get-ModuleCachePath $owner.Path $owner.Version) $relative.Substring($owner.Path.Length + 1)
        if (-not (Test-Path -LiteralPath $cached -PathType Leaf) -or
            (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $cached -Algorithm SHA256).Hash) {
            throw "Vendored file differs from the verified module cache: $relative"
        }
        $vendorFiles++
    }
    Add-Content -LiteralPath $vendorLog -Value "Vendored files identical to the verified module cache: $vendorFiles"

    # The engine version reported to the API is the linked core.Version().
    $coreVersion = Get-Content -LiteralPath (Join-Path $vendor 'github.com\xtls\xray-core\core\core.go') -Raw
    $engine = @('x', 'y', 'z' | ForEach-Object { [regex]::Match($coreVersion, "(?m)^\s*Version_$_\s+byte\s*=\s*(\d+)\s*$").Groups[1].Value }) -join '.'
    if ($engine -ne $xrayEngineVersion) { throw "Vendored Xray-core reports version $engine; $xrayEngineVersion is required." }

    # Both reviewed Xray changes must be applied to the same vendored build.
    if ((Get-FileHash -LiteralPath $xrayPatchManifest -Algorithm SHA256).Hash.ToLowerInvariant() -ne $xrayPatchManifestSha256) {
        throw 'The reviewed Xray-core patch manifest changed.'
    }
    $review = Get-Content -LiteralPath $xrayPatchManifest -Raw | ConvertFrom-Json
    if ($review.schema -ne 1 -or $review.module -ne $xrayModule -or $review.version -ne $xrayVersion -or
        $review.commit -ne $xrayCommit -or $review.patch_sha256 -ne (Get-FileHash -LiteralPath $xrayPatch -Algorithm SHA256).Hash.ToLowerInvariant() -or
        @($review.files).Count -ne 2 -or $review.files[0].path -cne 'app/proxyman/inbound/worker.go' -or
        $review.files[1].path -cne 'transport/internet/splithttp/dialer.go') {
        throw 'The Xray-core patch manifest does not match the pinned module and patch.'
    }
    $overlayDirectory = Assert-ChildPath (Join-Path $output 'overlay') $output 'Xray-core overlay'
    if (Test-Path -LiteralPath $overlayDirectory) { Remove-Item -LiteralPath $overlayDirectory -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $overlayDirectory | Out-Null
    $replacements = [ordered]@{}
    $patchedFiles = foreach ($file in $review.files) {
        $vendored = Assert-ChildPath (Join-Path $vendor ('github.com\xtls\xray-core\' + $file.path.Replace('/', '\'))) $vendor 'Vendored Xray-core file'
        if ((Get-FileHash -LiteralPath $vendored -Algorithm SHA256).Hash.ToLowerInvariant() -ne $file.original_sha256) {
            throw "Vendored Xray-core file differs from its reviewed original: $($file.path)"
        }
        $content = [IO.File]::ReadAllText($vendored, [Text.UTF8Encoding]::new($false))
        $substitutions = 0
        foreach ($change in $file.substitutions) {
            if ([regex]::Matches($content, [regex]::Escape($change.before)).Count -ne $change.count) {
                throw "The reviewed Xray-core patch has an incompatible target: $($file.path)"
            }
            $content = $content.Replace($change.before, $change.after)
            $substitutions += $change.count
        }
        $bytes = [Text.UTF8Encoding]::new($false).GetBytes($content)
        if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant() -ne $file.patched_sha256) {
            throw "Xray-core change differs from reviewed output: $($file.path)"
        }
        $patched = Join-Path $overlayDirectory ([IO.Path]::GetFileName($file.path))
        [IO.File]::WriteAllBytes($patched, $bytes)
        $replacements[[IO.Path]::GetFullPath($vendored)] = [IO.Path]::GetFullPath($patched)
        Add-Content -LiteralPath $vendorLog -Value "Overlay of $xrayModule/$($file.path): $($file.original_sha256) -> $($file.patched_sha256) ($substitutions substitutions)"
        [ordered]@{
            file = $file.path
            originalSha256 = $file.original_sha256
            patchedSha256 = $file.patched_sha256
            substitutions = $substitutions
        }
    }
    $overlay = Join-Path $overlayDirectory 'overlay.json'
    $overlayJson = @{ Replace = $replacements } | ConvertTo-Json -Depth 3
    [IO.File]::WriteAllText($overlay, $overlayJson, [Text.UTF8Encoding]::new($false))
    return [pscustomobject]@{
        Work = $work
        Overlay = $overlay
        VendorFiles = $vendorFiles
        XrayCore = [ordered]@{
            module = $xrayModule
            version = $xrayVersion
            commit = $xrayCommit
            engineVersion = $engine
            license = 'MPL-2.0'
            patch = [ordered]@{
                manifest = 'xray-udp-queue.json'
                manifestSha256 = $xrayPatchManifestSha256
                patch = 'xray-udp-queue.patch'
                patchSha256 = $review.patch_sha256
                files = @($patchedFiles)
                build = 'go mod vendor in a temporary copy of the verified module cache, then go build -mod=vendor -overlay'
            }
        }
    }
}

$abiSpec = @{
    'arm64-v8a' = @{ GoArch = 'arm64'; Triple = "aarch64-linux-android$apiLevel"; Machine = 'AArch64' }
    'armeabi-v7a' = @{ GoArch = 'arm'; Triple = "armv7a-linux-androideabi$apiLevel"; Machine = 'ARM' }
    'x86_64' = @{ GoArch = 'amd64'; Triple = "x86_64-linux-android$apiLevel"; Machine = 'Advanced Micro Devices X86-64' }
    'x86' = @{ GoArch = '386'; Triple = "i686-linux-android$apiLevel"; Machine = 'Intel 80386' }
}

Require-Directory $source 'WireGuard libwg-go source'
$nativeInputs = @('api-android.go', 'jni.c', 'amnezia-android.go', 'xray-android.go', 'stealth/config.go', 'stealth/stealth.go', 'go.mod', 'go.sum',
    'goruntime-boottime-over-monotonic.diff', 'goruntime-go1.27.4-boottime.diff', 'goruntime-go1.27.4-boottime.json',
    'xray-udp-queue.json', 'xray-udp-queue.patch')
foreach ($required in @($readelf, $nm)) { Require-File $required 'Build tool' }
foreach ($inputName in $nativeInputs) { Require-File (Join-Path $source $inputName) 'Build input' }
$goModText = Get-Content -LiteralPath (Join-Path $source 'go.mod') -Raw
if ($goModText -notmatch ('(?m)^\s*' + [regex]::Escape($expectedAmneziaModule) + '\s*$')) {
    throw "go.mod does not require the reviewed AmneziaWG module: $expectedAmneziaModule"
}
if ($goModText -notmatch [regex]::Escape($expectedWireGuardModule)) {
    throw "go.mod does not retain the reviewed WireGuard module: $expectedWireGuardModule"
}
if ($goModText -notmatch ('(?m)^\s*' + [regex]::Escape("$xrayModule $xrayVersion") + '\s*$')) {
    throw "go.mod does not require the reviewed Xray-core module: $xrayModule $xrayVersion"
}
foreach ($item in $Abi) { if (-not $abiSpec.ContainsKey($item)) { throw "Unsupported ABI: $item" } }
$ndkInfo = Get-NdkRevision

$goArchivePath = Ensure-PinnedGo
$goToolchainFiles = Assert-GoToolchainMatchesArchive $goArchivePath
Apply-RuntimePatch
Require-File $goExe 'Pinned Go compiler'
$installedGo = (& $goExe version).Trim()
if ($installedGo -ne "go version go${goVersion} windows/amd64") { throw "Portable Go is not the required version: $installedGo" }
if ($PrepareOnly) { Write-Output 'Verified pinned Go compiler and CLOCK_BOOTTIME runtime sources'; return }

New-Item -ItemType Directory -Force -Path $output, (Join-Path $output 'logs') | Out-Null
# The module cache belongs to the workstation: download only what go.sum pins, then
# re-verify the cached modules against it before compiling from them.
$moduleLog = Join-Path $output 'logs\go-mod-verify.log'
Remove-Item -LiteralPath $moduleLog -Force -ErrorAction SilentlyContinue
Push-Location $source
try {
    Invoke-WithEnvironment @{ GOROOT = $GoToolchain; GOENV = 'off'; GOFLAGS = '-mod=readonly'; GOTOOLCHAIN = 'local'; GOWORK = 'off' } {
        Invoke-Logged $moduleLog { & $goExe mod download } 'Go module download failed'
        Invoke-Logged $moduleLog { & $goExe mod verify } 'Go module cache verification failed'
    }
} finally { Pop-Location }
if ((Get-Content -LiteralPath $moduleLog -Raw) -notmatch '(?m)^all modules verified\r?$') {
    throw "go mod verify did not verify every module. See $moduleLog"
}
$goModCache = Invoke-WithEnvironment @{ GOROOT = $GoToolchain; GOENV = 'off'; GOTOOLCHAIN = 'local' } { (& $goExe env GOMODCACHE).Trim() }
if (-not $goModCache -or -not (Test-Path -LiteralPath $goModCache -PathType Container)) { throw "Go module cache is missing: $goModCache" }
$sourceHashes = [ordered]@{}
foreach ($inputName in $nativeInputs) {
    $sourceHashes[$inputName] = (Get-FileHash -LiteralPath (Join-Path $source $inputName) -Algorithm SHA256).Hash.ToLowerInvariant()
}
$vendored = New-VendoredBuildTree
$metadata = [ordered]@{
    schema = 'https://fuzevpn.com/schemas/wireguard-native-build-v1.json'
    builtAtUtc = [DateTime]::UtcNow.ToString('o')
    go = (& $goExe version).Trim()
    goArchive = @{ url = $goDownload; sha256 = $goArchiveSha256 }
    goToolchainVerification = [ordered]@{ comparedWith = 'goArchive'; files = $goToolchainFiles; exceptions = 'reviewed runtime patch targets and marker' }
    goModules = [ordered]@{ goFlags = '-mod=readonly'; goWork = 'off'; verify = 'all modules verified'; log = 'logs/go-mod-verify.log'
        build = '-mod=vendor'; vendorLog = 'logs/go-mod-vendor.log'; vendoredFilesComparedWithModuleCache = $vendored.VendorFiles }
    goSourceArchive = @{ url = "https://dl.google.com/go/go${goVersion}.src.tar.gz"; sha256 = $goSourceArchiveSha256 }
    runtimePatchManifestSha256 = $runtimePatchManifestSha256
    runtimePatchSha256 = (Get-FileHash -LiteralPath $patch -Algorithm SHA256).Hash.ToLowerInvariant()
    # This record ships in the AAR provenance and in the public source archive.
    ndk = [ordered]@{ version = $ndkVersion; revision = $ndkInfo.revision; sourcePropertiesSha256 = $ndkInfo.sourcePropertiesSha256 }
    api = $apiLevel
    module = $expectedWireGuardModule
    amneziaWg = $amneziaWg
    xrayCore = $vendored.XrayCore
    sourceHashes = $sourceHashes
    abi = @()
}

foreach ($name in $Abi) {
    $spec = $abiSpec[$name]
    $compiler = Join-Path $llvmBin ("$($spec.Triple)-clang.cmd")
    Require-File $compiler "NDK compiler for $name"
    $abiOutput = Join-Path $output $name
    New-Item -ItemType Directory -Force -Path $abiOutput | Out-Null
    $library = Join-Path $abiOutput 'libwg-go.so'
    $log = Join-Path $output "logs\$name.log"
    Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue

    $buildEnv = @{
        GOROOT = $GoToolchain; GOENV = 'off'; GOFLAGS = '-mod=vendor'; GOTOOLCHAIN = 'local'; GOWORK = 'off'
        GOOS = 'android'; GOARCH = $spec.GoArch; CGO_ENABLED = '1'; CC = $compiler
        CGO_CFLAGS = "--target=$($spec.Triple) --sysroot=$($ndk.Replace('\','/'))/toolchains/llvm/prebuilt/windows-x86_64/sysroot"
        CGO_LDFLAGS = "--target=$($spec.Triple) --sysroot=$($ndk.Replace('\','/'))/toolchains/llvm/prebuilt/windows-x86_64/sysroot -Wl,-soname,libwg-go.so -Wl,-z,max-page-size=16384 -Wl,--build-id=none"
    }
    if ($name -eq 'armeabi-v7a') { $buildEnv.GOARM = '7' }
    Push-Location $vendored.Work
    try {
        $previous = @{}
        foreach ($key in $buildEnv.Keys) { $previous[$key] = [Environment]::GetEnvironmentVariable($key); Set-Item "Env:$key" $buildEnv[$key] }
        try {
            # This is the installed application ID, independently of the Kotlin/JNI namespace.
            Invoke-Logged $log { & $goExe build -mod=vendor "-overlay=$($vendored.Overlay)" -tags linux '-ldflags=-X golang.zx2c4.com/wireguard/ipc.socketDirectory=/data/data/com.fuzevpn/cache/wireguard -buildid=' -trimpath -buildvcs=false -buildmode=c-shared -o $library } "Go native build failed for $name"
        } finally {
            foreach ($key in $buildEnv.Keys) { if ($null -eq $previous[$key]) { Remove-Item "Env:$key" -ErrorAction SilentlyContinue } else { Set-Item "Env:$key" $previous[$key] } }
        }
    } finally { Pop-Location }

    $headers = [string]::Join("`n", @(& $readelf -hW $library 2>&1))
    $programHeaders = [string]::Join("`n", @(& $readelf -lW $library 2>&1))
    $exports = [string]::Join("`n", @(& $nm -D --defined-only $library 2>&1))
    Add-Content -LiteralPath $log -Value "`n--- llvm-readelf -hW ---`n$headers`n--- llvm-readelf -lW ---`n$programHeaders`n--- llvm-nm -D ---`n$exports"
    if ($LASTEXITCODE -ne 0 -or $headers -notmatch [regex]::Escape($spec.Machine)) { throw "ELF machine verification failed for $name. See $log" }
    $loadLines = @($programHeaders -split "`r?`n" | Where-Object { $_.TrimStart().StartsWith('LOAD') })
    if ($loadLines.Count -eq 0) { throw "ELF has no load segments for $name. See $log" }
    foreach ($load in $loadLines) {
        $alignment = [regex]::Match($load, '(0x[0-9a-fA-F]+)\s*$')
        if (-not $alignment.Success -or [Convert]::ToUInt64($alignment.Groups[1].Value.Substring(2), 16) -lt 0x4000) {
            throw "A load segment lacks 16 KB alignment for $name. See $log"
        }
    }
    foreach ($symbol in @('wgTurnOn', 'wgTurnOff', 'wgGetSocketV4', 'wgGetSocketV6', 'wgSetConfig', 'xrayDownlinkPackets',
        'awgTurnOn', 'Java_com_wireguard_android_backend_GoBackend_awgTurnOn',
        'Java_com_wireguard_android_backend_GoBackend_wgSetConfig',
        'Java_com_fuzevpn_android_stealth_XrayNative_xrayVersion', 'Java_com_fuzevpn_android_stealth_XrayNative_xrayStart',
        'Java_com_fuzevpn_android_stealth_XrayNative_xrayLocalPort', 'Java_com_fuzevpn_android_stealth_XrayNative_xraySwitch',
        'Java_com_fuzevpn_android_stealth_XrayNative_xrayStop', 'Java_com_fuzevpn_android_stealth_XrayNative_xrayStopAll',
        'Java_com_fuzevpn_android_stealth_XrayNative_xrayDownlinkPackets')) {
        if ($exports -notmatch "\b$symbol$" -and $exports -notmatch "\b$symbol\b") { throw "JNI export $symbol is missing from $name. See $log" }
    }
    $metadata.abi += [ordered]@{ name = $name; file = "$name/libwg-go.so"; sha256 = (Get-FileHash -LiteralPath $library -Algorithm SHA256).Hash.ToLowerInvariant(); log = "logs/$name.log" }
}

$metadataPath = Join-Path $output 'metadata.json'
$metadataJson = ($metadata | ConvertTo-Json -Depth 5).Replace("`r`n", "`n")
[IO.File]::WriteAllText($metadataPath, ($metadataJson + "`n"), [Text.UTF8Encoding]::new($false))
Write-Host "Built and verified WireGuard native libraries in $output"
