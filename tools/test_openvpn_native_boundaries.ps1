param(
    [Parameter(Mandatory)][string]$NdkPath,
    [string]$VcVarsPath,
    [string]$OutputDirectory,
    # 64-bit Windows OpenSSL 3 DLLs for the remote-cert host program; by
    # default those of Git for Windows (mingw64/bin).
    [string]$OpenSslHostBin
)
$ErrorActionPreference = 'Stop'
$boundaryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$boundaryNdk = [IO.Path]::GetFullPath($NdkPath)
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $boundaryRoot 'build/native-boundary-tests' }
$boundaryOutput = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Force -Path $boundaryOutput | Out-Null
if (-not $VcVarsPath) {
    $boundaryVsWhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (Test-Path -LiteralPath $boundaryVsWhere) {
        $VcVarsPath = & $boundaryVsWhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -find 'VC/Auxiliary/Build/vcvars64.bat' | Select-Object -First 1
    }
}
if (-not $VcVarsPath -or -not (Test-Path -LiteralPath $VcVarsPath)) {
    throw 'Windows host tests require Visual Studio C++ Build Tools; supply -VcVarsPath.'
}
$boundaryVcVars = [IO.Path]::GetFullPath($VcVarsPath)
$boundarySslDlls = @('libcrypto-3-x64.dll', 'libssl-3-x64.dll')
if (-not $OpenSslHostBin) {
    $boundaryGitExec = (& git --exec-path 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -eq 0 -and $boundaryGitExec) { $OpenSslHostBin = Join-Path $boundaryGitExec '../../bin' }
}
if (-not $OpenSslHostBin -or @($boundarySslDlls | Where-Object { -not (Test-Path -LiteralPath (Join-Path $OpenSslHostBin $_) -PathType Leaf) }).Count -ne 0) {
    throw 'The remote-cert host test needs 64-bit OpenSSL 3 DLLs (libcrypto-3-x64.dll, libssl-3-x64.dll), as shipped in Git for Windows mingw64/bin; supply -OpenSslHostBin.'
}
$boundarySslBin = [IO.Path]::GetFullPath($OpenSslHostBin)
foreach ($boundaryPath in @($boundaryRoot, $boundaryNdk, $boundaryOutput, $boundaryVcVars, $boundarySslBin)) {
    if ($boundaryPath.Contains('"') -or $boundaryPath.Contains("`r") -or $boundaryPath.Contains("`n") -or $boundaryPath.Contains('%')) {
        throw 'Test toolchain/output paths must not contain shell metacharacters.'
    }
}
# Copy this one interface header only. Putting Android's entire sysroot on a
# Windows host include path would replace the host C runtime headers.
$boundaryJniInclude = Join-Path $boundaryOutput 'jni-include'
New-Item -ItemType Directory -Force -Path $boundaryJniInclude | Out-Null
Copy-Item -LiteralPath (Join-Path $boundaryNdk 'toolchains/llvm/prebuilt/windows-x86_64/sysroot/usr/include/jni.h') -Destination (Join-Path $boundaryJniInclude 'jni.h')
$boundaryHost = Join-Path $boundaryRoot 'android/app/src/test/cpp/host'
$boundaryCore = Join-Path $boundaryRoot 'android/app/src/main/cpp/third_party/openvpn3-core'
$boundaryProfile = Join-Path $boundaryRoot 'android/app/src/main/cpp/openvpn_profile.cpp'
$boundaryAdapterTest = Join-Path $boundaryRoot 'android/app/src/test/cpp/openvpn_adapter_host_test.cpp'
$boundaryJniTest = Join-Path $boundaryRoot 'android/app/src/test/cpp/openvpn_jni_host_test.cpp'
# A12-openvpn-native-01: the original validator against the pinned Core
# OptionList parser and KUParse (header-only; asio and fmt from the audited deps).
$boundaryProfileTest = Join-Path $boundaryRoot 'android/app/src/test/cpp/openvpn_profile_host_test.cpp'
$boundaryDeps = Join-Path $boundaryRoot 'android/app/src/main/cpp/third_party/deps/include'
$boundaryRunner = Join-Path $boundaryOutput 'run-host.cmd'
# Every step must exit with exactly 0. "if errorlevel 1" holds only for codes of
# 1 or more, while a crash or abort() ends a Windows program with a negative
# code (0xC0000005, 0xC0000409): compare with 0 instead. The test programs
# report a failed check with exit code 1.
$boundaryStepPassed = 'if not "%errorlevel%"=="0" exit /b 1'

# CVE-2026-106017: the Core's OpenSSL certificate checks, and TLS handshakes
# configured by SSLConfigAPI::load(), on the fixture certificates of the
# upstream series. The Android OpenSSL archives cannot run on Windows: the
# program links the host OpenSSL 3 DLLs through import libraries made here
# from their export tables, with the pinned 3.5.9 headers configured for
# 64-bit Windows (LLP64: SIXTY_FOUR_BIT instead of SIXTY_FOUR_BIT_LONG).
$boundaryRemoteCertTest = Join-Path $boundaryRoot 'android/app/src/test/cpp/openvpn_remote_cert_host_test.cpp'
$boundaryFixtures = (Join-Path $boundaryCore 'test/ssl') + '/'
$boundarySslInclude = Join-Path $boundaryOutput 'openssl-host-include'
$boundarySslHeaders = Join-Path $boundarySslInclude 'openssl'
if (Test-Path -LiteralPath $boundarySslHeaders) { Remove-Item -LiteralPath $boundarySslHeaders -Recurse -Force }
New-Item -ItemType Directory -Force -Path $boundarySslInclude | Out-Null
Copy-Item -LiteralPath (Join-Path $boundaryRoot 'android/app/src/main/cpp/third_party/openssl/include/x86_64/openssl') -Destination $boundarySslHeaders -Recurse
$boundarySslConfiguration = Join-Path $boundarySslHeaders 'configuration.h'
$boundaryConfigurationText = [IO.File]::ReadAllText($boundarySslConfiguration)
$boundaryHostConfiguration = $boundaryConfigurationText.Replace("#  define SIXTY_FOUR_BIT_LONG`n", "#  undef SIXTY_FOUR_BIT_LONG`n").Replace("#  undef SIXTY_FOUR_BIT`n", "#  define SIXTY_FOUR_BIT`n")
if (([regex]::Matches($boundaryHostConfiguration, '(?m)^#  define SIXTY_FOUR_BIT$')).Count -ne 1 -or $boundaryHostConfiguration.Contains('#  define SIXTY_FOUR_BIT_LONG')) {
    throw 'Unexpected OpenSSL configuration.h: cannot select the LLP64 bignum layout for the host build.'
}
[IO.File]::WriteAllText($boundarySslConfiguration, $boundaryHostConfiguration, [Text.UTF8Encoding]::new($false))
foreach ($boundaryDll in $boundarySslDlls) {
    Copy-Item -LiteralPath (Join-Path $boundarySslBin $boundaryDll) -Destination (Join-Path $boundaryOutput $boundaryDll) -Force
}
$boundaryExportsRunner = Join-Path $boundaryOutput 'openssl-exports.cmd'
$boundaryExportCommands = @('@echo off', "call `"$boundaryVcVars`" >nul", $boundaryStepPassed)
foreach ($boundaryDll in $boundarySslDlls) {
    $boundaryExportCommands += "dumpbin /nologo /exports `"$boundaryOutput/$boundaryDll`" > `"$boundaryOutput/$boundaryDll.exports.txt`""
    $boundaryExportCommands += $boundaryStepPassed
}
$boundaryExportCommands += 'exit /b 0'
[IO.File]::WriteAllLines($boundaryExportsRunner, $boundaryExportCommands, [Text.Encoding]::ASCII)
& $boundaryExportsRunner
if ($LASTEXITCODE -ne 0) { throw "Cannot read the host OpenSSL export tables ($LASTEXITCODE)." }
$boundaryImportLibraries = @()
foreach ($boundaryDll in $boundarySslDlls) {
    $boundaryNames = [Collections.Generic.List[string]]::new()
    $boundaryInTable = $false
    foreach ($boundaryLine in [IO.File]::ReadAllLines((Join-Path $boundaryOutput "$boundaryDll.exports.txt"))) {
        if ($boundaryLine -match '^\s+ordinal\s+hint\s+RVA\s+name') { $boundaryInTable = $true; continue }
        if (-not $boundaryInTable) { continue }
        if ($boundaryLine -match '^\s*Summary') { break }
        if ($boundaryLine -match '^\s+\d+\s+[0-9A-Fa-f]+\s+[0-9A-Fa-f]{8}\s+([A-Za-z_][A-Za-z0-9_]*)\s*$') { $boundaryNames.Add($Matches[1]) }
    }
    if ($boundaryNames.Count -lt 100) { throw "Unexpected export table for $boundaryDll ($($boundaryNames.Count) names)." }
    $boundaryBase = [IO.Path]::GetFileNameWithoutExtension($boundaryDll)
    [IO.File]::WriteAllLines((Join-Path $boundaryOutput "$boundaryBase.def"), @("LIBRARY $boundaryDll", 'EXPORTS') + @($boundaryNames | ForEach-Object { "    $_" }), [Text.Encoding]::ASCII)
    $boundaryImportLibraries += $boundaryBase
}
$boundaryCommands = @(
    '@echo off',
    "call `"$boundaryVcVars`" >nul",
    $boundaryStepPassed,
    "cl /nologo /std:c++20 /EHsc /W4 /WX /DWIN32_LEAN_AND_MEAN /I`"$boundaryHost`" /I`"$boundaryCore`" `"$boundaryAdapterTest`" `"$boundaryProfile`" /Fe:`"$boundaryOutput/adapter-host.exe`" /Fo:`"$boundaryOutput/`" /link ws2_32.lib",
    $boundaryStepPassed,
    "`"$boundaryOutput/adapter-host.exe`"",
    $boundaryStepPassed,
    "cl /nologo /std:c++20 /EHsc /W4 /WX /DWIN32_LEAN_AND_MEAN /I`"$boundaryHost`" /I`"$boundaryJniInclude`" `"$boundaryJniTest`" `"$boundaryProfile`" /Fe:`"$boundaryOutput/jni-host.exe`" /Fo:`"$boundaryOutput/`" /link ws2_32.lib",
    $boundaryStepPassed,
    "`"$boundaryOutput/jni-host.exe`"",
    $boundaryStepPassed,
    "cl /nologo /std:c++20 /EHsc /W4 /WX /utf-8 /DWIN32_LEAN_AND_MEAN /DNOMINMAX /D_WIN32_WINNT=0x0A00 /DUSE_ASIO /DASIO_STANDALONE /DFMT_HEADER_ONLY /D_CRT_SECURE_NO_WARNINGS /external:anglebrackets /external:W0 /I`"$boundaryHost`" /I`"$boundaryCore`" /I`"$boundaryDeps`" `"$boundaryProfileTest`" `"$boundaryProfile`" /Fe:`"$boundaryOutput/profile-host.exe`" /Fo:`"$boundaryOutput/`" /link ws2_32.lib",
    $boundaryStepPassed,
    "`"$boundaryOutput/profile-host.exe`"",
    $boundaryStepPassed
)
foreach ($boundaryBase in $boundaryImportLibraries) {
    $boundaryCommands += "lib /nologo /machine:x64 /def:`"$boundaryOutput/$boundaryBase.def`" /out:`"$boundaryOutput/$boundaryBase.lib`" >nul"
    $boundaryCommands += $boundaryStepPassed
}
$boundaryCommands += @(
    "cl /nologo /std:c++20 /EHsc /W4 /WX /utf-8 /DWIN32_LEAN_AND_MEAN /DNOMINMAX /D_WIN32_WINNT=0x0A00 /DUSE_ASIO /DASIO_STANDALONE /DFMT_HEADER_ONLY /D_CRT_SECURE_NO_WARNINGS /DUSE_OPENSSL /DUNIT_TEST /external:anglebrackets /external:W0 /I`"$boundaryCore`" /I`"$boundaryDeps`" /I`"$boundarySslInclude`" `"$boundaryRemoteCertTest`" /Fe:`"$boundaryOutput/remote-cert-host.exe`" /Fo:`"$boundaryOutput/`" /link ws2_32.lib `"$boundaryOutput/libssl-3-x64.lib`" `"$boundaryOutput/libcrypto-3-x64.lib`"",
    $boundaryStepPassed,
    "`"$boundaryOutput/remote-cert-host.exe`" `"$boundaryFixtures`"",
    $boundaryStepPassed,
    'exit /b 0'
)
[IO.File]::WriteAllLines($boundaryRunner, $boundaryCommands, [Text.Encoding]::ASCII)
& $boundaryRunner
if ($LASTEXITCODE -ne 0) { throw "Native host boundary tests failed ($LASTEXITCODE)." }

# The NDK's <target>-clang++.cmd wrappers test "if ERRORLEVEL 1" and return 0
# after a negative exit code (a compiler crash). Run clang++.exe itself with
# the same --target, so that every failure reaches $LASTEXITCODE.
$boundaryBin = Join-Path $boundaryNdk 'toolchains/llvm/prebuilt/windows-x86_64/bin'
$boundaryCompiler = Join-Path $boundaryBin 'clang++.exe'
$boundaryTargets = @{
    'arm64-v8a' = 'aarch64-linux-android26'
    'armeabi-v7a' = 'armv7a-linux-androideabi26'
    'x86_64' = 'x86_64-linux-android26'
}
foreach ($boundaryAbi in $boundaryTargets.Keys | Sort-Object) {
    $boundaryTarget = '--target=' + $boundaryTargets[$boundaryAbi]
    foreach ($boundarySource in @('openvpn_jni.cpp', 'openvpn_profile.cpp')) {
        & $boundaryCompiler $boundaryTarget -std=c++20 -Wall -Wextra -Werror -c (Join-Path $boundaryRoot ('android/app/src/main/cpp/' + $boundarySource)) -o (Join-Path $boundaryOutput ($boundaryAbi + '-' + $boundarySource + '.o'))
        if ($LASTEXITCODE -ne 0) { throw "Native boundary compilation failed for $boundaryAbi / $boundarySource" }
    }
    $boundaryFlags = @(
        $boundaryTarget, '-std=c++20', '-fsyntax-only', '-Wall', '-Wextra', '-Wno-unused-parameter',
        '-DOPENVPN_CORE_API_VISIBILITY_HIDDEN', '-DOPENVPN_PLATFORM_ANDROID=',
        '-DASIO_STANDALONE', '-DUSE_ASIO', '-DHAVE_LZ4', '-DUSE_OPENSSL',
        '-DUSE_TUN_BUILDER=', '-DENABLE_EXTERNAL_PKI', '-DASIO_DISABLE_LOCAL_SOCKETS',
        ('-I' + $boundaryCore),
        ('-I' + (Join-Path $boundaryRoot 'android/app/src/main/cpp/third_party/deps/include')),
        ('-I' + (Join-Path $boundaryRoot ('android/app/src/main/cpp/third_party/openssl/include/' + $boundaryAbi)))
    )
    & $boundaryCompiler @boundaryFlags (Join-Path $boundaryRoot 'android/app/src/main/cpp/openvpn_core_adapter.cpp')
    if ($LASTEXITCODE -ne 0) { throw "Real pinned Core adapter compilation failed for $boundaryAbi" }
    Write-Output "$boundaryAbi : JNI/profile objects + adapter against actual pinned Core headers; PASS"
}
