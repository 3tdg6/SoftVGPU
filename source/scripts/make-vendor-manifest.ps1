$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
function Get-Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Get-DownloadEntry([string]$Name, [string]$Url, [string]$Local, [string]$ExtractTo) {
    [ordered]@{
        name = $Name
        url = $Url
        sha256 = Get-Hash $Local
        size = (Get-Item -LiteralPath $Local).Length
        extractTo = $ExtractTo
    }
}
$manifest = [ordered]@{
    schemaVersion = 1
    generatedAt = (Get-Date).ToString('o')
    platform = 'Windows 11 x64'
    toolchain = [ordered]@{
        MSVC = '14.44.35207'
        cl = '19.44.35230'
        WindowsSDK_CPP = '10.0.26100.9457'
        WDK = '10.0.26100.6584'
        VulkanHeaders = 'vulkan-sdk-1.4.370.0'
        glslang = '16.7.0'
    }
    downloads = @(
        (Get-DownloadEntry 'mesa3d-26.3.2-release-msvc.7z' 'https://github.com/pal1000/mesa-dist-win/releases/download/26.3.2/mesa3d-26.3.2-release-msvc.7z' (Join-Path $root 'downloads\mesa3d-26.3.2-release-msvc.7z') 'vendor\mesa'),
        (Get-DownloadEntry 'Microsoft.Windows.WDK.x64.10.0.26100.6584.nupkg' 'https://api.nuget.org/v3-flatcontainer/microsoft.windows.wdk.x64/10.0.26100.6584/microsoft.windows.wdk.x64.10.0.26100.6584.nupkg' (Join-Path $root 'downloads\Microsoft.Windows.WDK.x64.10.0.26100.6584.nupkg') 'vendor\wdk'),
        (Get-DownloadEntry 'microsoft.windows.sdk.cpp.10.0.26100.9457.nupkg' 'https://api.nuget.org/v3-flatcontainer/microsoft.windows.sdk.cpp/10.0.26100.9457/microsoft.windows.sdk.cpp.10.0.26100.9457.nupkg' (Join-Path $root 'downloads\microsoft.windows.sdk.cpp.10.0.26100.9457.nupkg') 'vendor\microsoft.windows.sdk.cpp'),
        (Get-DownloadEntry 'microsoft.windows.sdk.cpp.x64.10.0.26100.9457.nupkg' 'https://api.nuget.org/v3-flatcontainer/microsoft.windows.sdk.cpp.x64/10.0.26100.9457/microsoft.windows.sdk.cpp.x64.10.0.26100.9457.nupkg' (Join-Path $root 'downloads\microsoft.windows.sdk.cpp.x64.10.0.26100.9457.nupkg') 'vendor\microsoft.windows.sdk.cpp.x64'),
        (Get-DownloadEntry 'Vulkan-Headers.zip' 'https://codeload.github.com/KhronosGroup/Vulkan-Headers/zip/refs/tags/vulkan-sdk-1.4.370.0' (Join-Path $root 'downloads\Vulkan-Headers.zip') 'vendor\vulkan-headers\Vulkan-Headers-vulkan-sdk-1.4.370.0'),
        (Get-DownloadEntry 'glslang-16.7.0-windows-x86_64-release.zip' 'https://github.com/KhronosGroup/glslang/releases/download/16.7.0/glslang-16.7.0-windows-x86_64-release.zip' (Join-Path $root 'downloads\glslang.zip') 'vendor\glslang'),
        (Get-DownloadEntry 'PortableBuildTools.exe' 'https://github.com/Data-Oriented-House/PortableBuildTools/releases/download/v2.10.2/PortableBuildTools.exe' (Join-Path $root 'tools\PortableBuildTools.exe') 'vendor\msvc via CLI'),
        (Get-DownloadEntry '7zr.exe' 'https://www.7-zip.org/a/7zr.exe' (Join-Path $root 'tools\7zr.exe') 'tools\7zr.exe (not redistributed)')
    )
    outputs = [ordered]@{
        runtime = @(
            'vulkan_lvp.dll', 'lvp_icd.x86_64.json', 'libgallium_wgl.dll', 'opengl32.dll',
            'libEGL.dll', 'libGLESv2.dll', 'libGLESv1_CM.dll'
        ) | ForEach-Object {
            [ordered]@{
                file = $_
                version = 'Mesa 26.3.2 (pal1000 MSVC release)'
                sha256 = Get-Hash (Join-Path $root "vendor\mesa\x64\$_")
            }
        }
        driver = Get-ChildItem (Join-Path $root 'driver\build\package') -File | ForEach-Object {
            [ordered]@{ file = $_.Name; sha256 = Get-Hash $_.FullName; size = $_.Length }
        }
    }
}
$manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $root 'vendor-manifest.json') -Encoding UTF8
Write-Host 'Wrote vendor-manifest.json'
