# Third-party notices / 第三方组件声明

CpuGraphics 1.0.0 bundles or derives from the following third-party work.
License texts are in the `licenses/` directory. Nothing here changes the
license of any upstream component.

| Component | Version / source | Use in this project | License / notice |
| --- | --- | --- | --- |
| Microsoft Windows-driver-samples, IddSampleDriver | https://github.com/microsoft/Windows-driver-samples/tree/main/video/IndirectDisplay | Base of the UMDF/IddCx driver (CpuGraphicsVirtualDisplay) and INF | Microsoft Public License (MS-PL); see `licenses/MS-PL.txt`. CpuGraphics modifications remain under MS-PL where they are derivative of the sample. |
| Mesa 3D Graphics Library | 26.3.2, Windows MSVC build from https://github.com/pal1000/mesa-dist-win/releases/tag/26.3.2 | `vulkan_lvp.dll` (Lavapipe), `libgallium_wgl.dll` (llvmpipe / WGL megadriver), `opengl32.dll` (per-app WGL frontend), `libEGL.dll`, `libGLESv2.dll`, `libGLESv1_CM.dll` | Mesa core is MIT; individual components carry other licenses (LLVM is Apache-2.0 with LLVM exceptions, etc.). See `licenses/Mesa-MIT.txt`, `licenses/Mesa-license.html`, and https://docs.mesa3d.org/license.html. Mesa source: https://gitlab.freedesktop.org/mesa/mesa. |
| pal1000/mesa-dist-win | Build scripts/releases | Provider of the Windows Mesa binaries | MIT; see `licenses/mesa-dist-win-MIT.txt`. |
| ge9/IddSampleDriver | https://github.com/ge9/IddSampleDriver | Reference for a single 1080p virtual EDID; the EDID was re-identified with a new PNP ID, serial and checksum | MIT/CC0 for ge9's changes; Microsoft sample portions remain MS-PL. |
| Khronos Vulkan-Headers | 1.4.370 (tag `vulkan-sdk-1.4.370.0`) | Vulkan API declarations compiled into the probe (headers themselves are not bundled in the binary distribution) | Apache-2.0 / MIT; see `licenses/Khronos-Vulkan-Headers-LICENSE.md`. |
| glslang | 16.7.0 | Build-time compiler that generated the embedded SPIR-V vertex/fragment shaders in the probe; glslang binaries are not redistributed | BSD-2/3-Clause, MIT and Apache-2.0 portions; see `licenses/glslang-LICENSE.txt`. |
| Microsoft Windows Driver Kit / `devcon.exe` | WDK 10.0.26100.6584 | `tools/devcon.exe` (unmodified Microsoft tool) installs the root-enumerated display device | Governed by the Microsoft Windows Driver Kit license terms, not an open-source license. See https://learn.microsoft.com/windows-hardware/drivers/download-the-wdk |
| Microsoft Windows SDK / WDK / MSVC headers and libraries | SDK 10.0.26100.9457, WDK 10.0.26100.6584, MSVC 14.44.35207 | Used at build time only; not redistributed as SDK files | Microsoft license terms. |

## Not bundled

* **SwiftShader** was evaluated as a reference. Its most common CPU Vulkan
  path is well suited to Chromium/ANGLE, but for this use case Mesa's Windows
  release already provides both a Vulkan ICD (`vulkan_lvp.dll`) and desktop
  OpenGL (`libgallium_wgl.dll`/`opengl32.dll`), so SwiftShader is not shipped.
* **Zink** is already inside Mesa's `libgallium_wgl.dll`. Setting
  `GALLIUM_DRIVER=zink` and forcing a software Vulkan device is an alternative
  OpenGL-on-Vulkan path, but the default here is LLVMpipe direct CPU OpenGL.
* Microsoft's `vulkan-1.dll` and `opengl32.dll` loaders remain the stock
  Windows files and are not modified or redistributed.

## Registry reference

The idea of selecting an OpenGL ICD through
`HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\OpenGLDrivers\MSOGL` and
temporarily replacing the per-adapter `OpenGLDriverName` value is documented
by Microsoft and used by Mesa's `systemwidedeploy.cmd`. The community script
`nethe-GitHub/select_default_GPU` and the Microsoft article "Loading an OpenGL
Installable Client Driver" were useful references. CpuGraphics records the
original registry values and restores them on uninstall.
