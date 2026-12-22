[CmdletBinding()]
param(
    [string]$SignerSubject = 'CN=CpuGraphics Local Test Signing',
    [switch]$SkipSign
)

$ErrorActionPreference = 'Stop'
$driverDir = $PSScriptRoot
$root = Split-Path $driverDir -Parent
$vendor = Join-Path $root 'vendor'

function Find-One([string]$Path, [string]$Pattern) {
    $item = Get-ChildItem -Path $Path -Recurse -Filter $Pattern -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $item) { throw "Required build dependency not found: $Pattern under $Path" }
    return $item.FullName
}

$vcRoot = Join-Path $vendor 'msvc\VC\Tools\MSVC'
$vc = Get-ChildItem $vcRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1
if (-not $vc) { throw "Portable MSVC is missing under $vcRoot" }
$vc = $vc.FullName

$sdkCpp = Join-Path $vendor 'microsoft.windows.sdk.cpp\c'
$sdkLib = Join-Path $vendor 'microsoft.windows.sdk.cpp.x64\c'
$wdk = Join-Path $vendor 'wdk\c'
$sdkInc = Join-Path $sdkCpp 'Include\10.0.26100.0'
$sdkBin = Join-Path $sdkCpp 'bin\10.0.26100.0\x64'
$wdkInc = Join-Path $wdk 'Include'
$wdkLib = Join-Path $wdk 'Lib'
if (-not (Test-Path $sdkInc)) { throw "Windows SDK C++ headers are missing: $sdkInc" }
if (-not (Test-Path $wdkInc)) { throw "WDK is missing: $wdkInc" }

$buildDir = Join-Path $driverDir 'build'
$objDir = Join-Path $buildDir 'obj'
$pkgDir = Join-Path $buildDir 'package'
New-Item -ItemType Directory -Force -Path $objDir | Out-Null
if (Test-Path $pkgDir) { Remove-Item -LiteralPath $pkgDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $pkgDir | Out-Null

# Keep the compiler completely isolated from any system-installed SDK.
$env:INCLUDE = @(
    (Join-Path $vc 'include'),
    (Join-Path $sdkInc 'ucrt'), (Join-Path $sdkInc 'um'), (Join-Path $sdkInc 'shared'),
    (Join-Path $sdkInc 'winrt'), (Join-Path $sdkInc 'cppwinrt'),
    (Join-Path $wdkInc '10.0.26100.0\um'), (Join-Path $wdkInc '10.0.26100.0\shared'),
    (Join-Path $wdkInc 'wdf\umdf\2.25'), (Join-Path $wdkInc '10.0.26100.0\um\iddcx\1.6')
) -join ';'
$env:LIB = @(
    (Join-Path $vc 'lib\x64'),
    (Join-Path $sdkLib 'ucrt\x64'), (Join-Path $sdkLib 'um\x64'),
    (Join-Path $wdkLib 'wdf\umdf\x64\2.25'), (Join-Path $wdkLib '10.0.26100.0\um\x64\iddcx\1.6')
) -join ';'
$env:PATH = "$(Join-Path $vc 'bin\Hostx64\x64');$sdkBin;$env:WINDIR\System32;$env:WINDIR"

$obj = Join-Path $objDir 'Driver.obj'
$res = Join-Path $objDir 'Version.res'
$dll = Join-Path $pkgDir 'CpuGraphicsVirtualDisplay.dll'
$inf = Join-Path $pkgDir 'CpuGraphicsVirtualDisplay.inf'
$cat = Join-Path $pkgDir 'CpuGraphicsVirtualDisplay.cat'

Write-Host '[1/6] Compiling UMDF driver'
& cl.exe /nologo /c /O2 /MT /EHsc /std:c++17 /W3 /wd4005 /Fo"$obj" `
    /DUNICODE /D_UNICODE /D_WINDOWS /D_USRDLL `
    /DUMDF_VERSION_MAJOR=2 /DUMDF_VERSION_MINOR=25 /DUMDF_MINIMUM_VERSION_REQUIRED=25 `
    /DIDDCX_VERSION_MAJOR=1 /DIDDCX_VERSION_MINOR=6 /DIDDCX_MINIMUM_VERSION_REQUIRED=4 `
    (Join-Path $driverDir 'src\Driver.cpp')
if ($LASTEXITCODE -ne 0) { throw 'cl.exe failed' }

Write-Host '[2/6] Compiling version resource'
& rc.exe /nologo /fo"$res" (Join-Path $driverDir 'CpuGraphicsVirtualDisplay.rc')
if ($LASTEXITCODE -ne 0) { throw 'rc.exe failed' }

Write-Host '[3/6] Linking DLL with static CRT'
& link.exe /nologo /DLL /OUT:"$dll" /DEBUG:NONE `
    /MAP:"$(Join-Path $buildDir 'Driver.map')" `
    "$obj" "$res" WdfDriverStubUm.lib IddCxStub.lib OneCoreUAP.lib avrt.lib `
    d3d11.lib dxgi.lib ntdll.lib libcmt.lib libcpmt.lib libvcruntime.lib libucrt.lib
if ($LASTEXITCODE -ne 0) { throw 'link.exe failed' }
Remove-Item -LiteralPath (Join-Path $pkgDir 'CpuGraphicsVirtualDisplay.lib'),
    (Join-Path $pkgDir 'CpuGraphicsVirtualDisplay.exp') -ErrorAction SilentlyContinue

Write-Host '[4/6] Stamping INF'
Copy-Item (Join-Path $driverDir 'CpuGraphicsVirtualDisplay.inf') $inf
$stamp = Join-Path $wdk 'bin\10.0.26100.0\x64\stampinf.exe'
& "$stamp" -f "$inf" -a amd64 -d '*' -v 1.0.0.0 -u 2.25.0 -k 1.15
if ($LASTEXITCODE -ne 0) { throw 'stampinf failed' }
$stamped = Get-Content -LiteralPath $inf -Raw
if ($stamped -notmatch 'UmdfLibraryVersion\s*=\s*2\.25' -or $stamped -notmatch 'DriverVer\s*=\s*\d') {
    throw 'stampinf did not produce the expected UMDF version and DriverVer'
}

if ($SkipSign) {
    Write-Host '[5/6] Signing skipped (-SkipSign)'
    Write-Host '[6/6] Package built (unsigned)'
    Write-Host $pkgDir
    return
}

Write-Host '[5/6] Signing DLL; generating and signing catalog'
$signer = Get-ChildItem Cert:\CurrentUser\My |
    Where-Object { $_.Subject -eq $SignerSubject -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date) } |
    Sort-Object NotAfter -Descending | Select-Object -First 1
if (-not $signer) {
    $signer = New-SelfSignedCertificate -Subject $SignerSubject -Type CodeSigningCert `
        -CertStoreLocation Cert:\CurrentUser\My -KeyExportPolicy NonExportable `
        -KeyUsage DigitalSignature -KeyAlgorithm RSA -KeyLength 3072 `
        -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears(5)
}
$signtool = Join-Path $sdkBin 'signtool.exe'
$inf2cat = Join-Path $wdk 'bin\10.0.26100.0\x86\Inf2Cat.exe'
& "$signtool" sign /q /fd sha256 /sha1 $signer.Thumbprint /s My "$dll"
if ($LASTEXITCODE -ne 0) { throw 'signtool sign DLL failed' }
& "$inf2cat" "/driver:$pkgDir" /os:10_X64 /uselocaltime
if ($LASTEXITCODE -ne 0) { throw 'Inf2Cat failed' }
& "$signtool" sign /q /fd sha256 /sha1 $signer.Thumbprint /s My "$cat"
if ($LASTEXITCODE -ne 0) { throw 'signtool sign catalog failed' }
Export-Certificate -Cert $signer -FilePath (Join-Path $pkgDir 'CpuGraphicsVirtualDisplay.cer') |
    Out-Null

Write-Host '[6/6] Package built and signed'
Write-Host "Signer thumbprint: $($signer.Thumbprint)"
Get-ChildItem -LiteralPath $pkgDir | Select-Object Name, Length
Write-Host $pkgDir
